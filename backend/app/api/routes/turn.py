import time
from typing import Any

from fastapi import APIRouter, Depends, File, Form, HTTPException, UploadFile

from app.api.dependencies import get_current_user
from app.schemas.turn import TurnResponse
from app.services.audio_validation import validate_audio_upload
from app.services.errors import TurnProcessingError
from app.services.fluency import analyze_fluency
from app.services.partner_agent import generate_partner_reply
from app.services.quota import consume_turn_quota
from app.services.stt import transcribe_audio
from app.services.tts import synthesize_speech

router = APIRouter()


@router.post("/api/v1/turn", response_model=TurnResponse)
async def create_turn(
    audio: UploadFile = File(...),
    session_id: str = Form(...),
    scenario: str = Form("casual_chat"),
    current_user: dict[str, Any] = Depends(get_current_user),
) -> TurnResponse:
    started_at = time.perf_counter()
    audio_bytes = await audio.read()
    if not audio_bytes:
        raise HTTPException(status_code=400, detail="Audio upload is empty")
    content_type = audio.content_type or "application/octet-stream"
    validate_audio_upload(audio_bytes, content_type)

    user_id = current_user["uid"]
    await consume_turn_quota(user_id)
    try:
        transcript, word_timings = await transcribe_audio(
            audio_bytes,
            audio.filename or "audio",
            content_type,
        )
        fluency = analyze_fluency(transcript, word_timings)
        reply = await generate_partner_reply(
            user_id,
            session_id,
            transcript,
            scenario,
            fluency,
        )
        audio_base64 = await synthesize_speech(reply)
    except TurnProcessingError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.detail) from exc

    return TurnResponse(
        session_id=session_id,
        user_transcript=transcript,
        ai_reply_text=reply,
        audio_base64=audio_base64,
        latency_ms=round((time.perf_counter() - started_at) * 1000),
        fluency=fluency,
    )
