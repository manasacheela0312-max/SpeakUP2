import time
from typing import Annotated, Any

from fastapi import (
    APIRouter,
    BackgroundTasks,
    Depends,
    File,
    Form,
    HTTPException,
    UploadFile,
)

from app.api.dependencies import get_current_user
from app.schemas.practice import GuidedStart, Opening, Scenario, WordAudio, WordRequest
from app.schemas.turn import TurnResponse
from app.services.audio_validation import validate_audio_upload
from app.services.disfluency import cache_patterns
from app.services.errors import TurnProcessingError
from app.services.fluency import analyze_fluency
from app.services.partner_agent import generate_partner_reply
from app.services.quota import consume_turn_quota
from app.services.stt import transcribe_audio
from app.services.tts import synthesize_speech

router = APIRouter()


async def _conversation_audio(reply: str) -> str:
    # The assistant message has already been committed. Keep the text usable
    # during TTS outages instead of making a retry duplicate the learner turn.
    try:
        return await synthesize_speech(reply)
    except TurnProcessingError:
        return ""


@router.post("/api/v1/turn", response_model=TurnResponse)
async def create_turn(
    background_tasks: BackgroundTasks,
    audio: Annotated[UploadFile, File()],
    session_id: Annotated[str, Form()],
    current_user: Annotated[dict[str, Any], Depends(get_current_user)],
    scenario: Annotated[Scenario, Form()] = "casual_chat",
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
        audio_base64 = await _conversation_audio(reply)
    except TurnProcessingError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.detail) from exc

    background_tasks.add_task(cache_patterns, user_id, session_id, transcript)
    return TurnResponse(
        session_id=session_id,
        user_transcript=transcript,
        ai_reply_text=reply,
        audio_base64=audio_base64,
        latency_ms=round((time.perf_counter() - started_at) * 1000),
        fluency=fluency,
    )


@router.post("/api/v1/conversations/start")
async def start_conversation(
    plan: GuidedStart,
    current_user: Annotated[dict[str, Any], Depends(get_current_user)],
) -> Opening:
    uid = current_user["uid"]
    await consume_turn_quota(uid)
    try:
        reply = await generate_partner_reply(
            uid, plan.session_id, "", plan.scenario, None, plan
        )
        return Opening(
            ai_reply_text=reply, audio_base64=await _conversation_audio(reply)
        )
    except TurnProcessingError as exc:
        raise HTTPException(exc.status_code, exc.detail) from exc


@router.post("/api/v1/pronunciation")
async def pronounce(
    request: WordRequest,
    current_user: Annotated[dict[str, Any], Depends(get_current_user)],
) -> WordAudio:
    await consume_turn_quota(current_user["uid"])
    try:
        return WordAudio(audio_base64=await synthesize_speech(request.word))
    except TurnProcessingError as exc:
        raise HTTPException(exc.status_code, exc.detail) from exc
