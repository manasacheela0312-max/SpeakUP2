from typing import Any

from fastapi import APIRouter, Depends, File, Form, HTTPException, UploadFile

from app.api.dependencies import get_current_user
from app.schemas.scenario_practice import (
    ScenarioEvaluationResponse,
    ScenarioPromptsResponse,
)
from app.services.audio_validation import validate_audio_upload
from app.services.errors import TurnProcessingError
from app.services.scenario_practice import (
    evaluate_scenario,
    list_scenario_prompts,
)

router = APIRouter()


@router.get("/api/v1/scenarios", response_model=ScenarioPromptsResponse)
async def get_scenarios() -> ScenarioPromptsResponse:
    return ScenarioPromptsResponse(prompts=list_scenario_prompts())


@router.post(
    "/api/v1/scenarios/evaluate",
    response_model=ScenarioEvaluationResponse,
)
async def evaluate_scenario_response(
    prompt_id: str = Form(...),
    audio: UploadFile = File(...),
    current_user: dict[str, Any] = Depends(get_current_user),
) -> ScenarioEvaluationResponse:
    audio_bytes = await audio.read()
    if not audio_bytes:
        raise HTTPException(status_code=400, detail="Audio upload is empty")
    content_type = audio.content_type or "application/octet-stream"
    validate_audio_upload(audio_bytes, content_type)
    try:
        return await evaluate_scenario(
            current_user["uid"],
            prompt_id,
            audio_bytes,
            audio.filename or "scenario.wav",
            content_type,
        )
    except TurnProcessingError as exc:
        raise HTTPException(exc.status_code, exc.detail) from exc
