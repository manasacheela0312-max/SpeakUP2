from typing import Any

from fastapi import APIRouter, Depends, HTTPException

from app.api.dependencies import get_current_user
from app.schemas.session_history import SessionHistoryItem
from app.schemas.session_summary import SessionSummaryResponse
from app.services.errors import TurnProcessingError
from app.services.session_history import list_user_sessions
from app.services.session_summary import delete_practice_data, summarize_session

router = APIRouter()


@router.get(
    "/api/v1/sessions",
    response_model=list[SessionHistoryItem],
)
async def get_sessions(
    current_user: dict[str, Any] = Depends(get_current_user),
) -> list[SessionHistoryItem]:
    try:
        return await list_user_sessions(current_user["uid"])
    except TurnProcessingError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.detail) from exc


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


@router.delete("/api/v1/user/data", status_code=204)
async def delete_user_data(
    current_user: dict[str, Any] = Depends(get_current_user),
) -> None:
    if current_user["uid"] == "dev-local-user":
        raise HTTPException(403, "Choose an individual development profile.")
    try:
        await delete_practice_data(current_user["uid"])
    except TurnProcessingError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.detail) from exc
