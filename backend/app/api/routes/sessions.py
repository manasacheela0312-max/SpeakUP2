from typing import Any

from fastapi import APIRouter, Depends, HTTPException

from app.api.dependencies import get_current_user
from app.schemas.session_summary import SessionSummaryResponse
from app.services.errors import TurnProcessingError
from app.services.session_summary import summarize_session

router = APIRouter()


@router.get(
    "/api/v1/sessions/{session_id}/summary",
    response_model=SessionSummaryResponse,
)
async def get_session_summary(
    session_id: str,
    current_user: dict[str, Any] = Depends(get_current_user),
) -> SessionSummaryResponse:
    try:
        return await summarize_session(current_user["uid"], session_id)
    except TurnProcessingError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.detail) from exc
