from typing import Any

from fastapi import APIRouter, Depends, File, Form, HTTPException, UploadFile

from app.api.dependencies import get_current_user
from app.schemas.reading_practice import (
    ReadingEvaluationResponse,
    ReadingPassagesResponse,
)
from app.services.audio_validation import validate_audio_upload
from app.services.errors import TurnProcessingError
from app.services.reading_practice import (
    evaluate_reading,
    list_reading_passages,
)

router = APIRouter()


@router.get("/api/v1/reading/passages", response_model=ReadingPassagesResponse)
async def get_reading_passages() -> ReadingPassagesResponse:
    return ReadingPassagesResponse(passages=list_reading_passages())


@router.post(
    "/api/v1/reading/evaluate",
    response_model=ReadingEvaluationResponse,
)
async def evaluate_reading_response(
    passage_id: str | None = Form(None),
    target_text: str | None = Form(None),
    transcribed_text: str | None = Form(None),
    duration_seconds: float | None = Form(None, gt=0, le=90),
    audio: UploadFile | None = File(None),
    current_user: dict[str, Any] = Depends(get_current_user),
) -> ReadingEvaluationResponse:
    audio_bytes = await audio.read() if audio is not None else None
    if audio_bytes is not None:
        if not audio_bytes:
            raise HTTPException(status_code=400, detail="Audio upload is empty")
        content_type = audio.content_type or "application/octet-stream"
        validate_audio_upload(audio_bytes, content_type)
        filename = audio.filename or "reading.wav"
    else:
        content_type = "text/plain"
        filename = "transcript.txt"
    try:
        return await evaluate_reading(
            current_user["uid"],
            passage_id,
            target_text,
            audio_bytes,
            filename,
            content_type,
            transcribed_text,
            duration_seconds,
        )
    except TurnProcessingError as exc:
        raise HTTPException(exc.status_code, exc.detail) from exc
