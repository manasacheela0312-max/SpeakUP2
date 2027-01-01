import asyncio
import time
from typing import Annotated, Any, Literal

from fastapi import APIRouter, Depends, HTTPException
from firebase_admin import auth
from firebase_admin.exceptions import FirebaseError
from pymongo.errors import PyMongoError

from app import db
from app.api.dependencies import get_current_user
from app.schemas.session_history import SessionDetailResponse, SessionHistoryItem
from app.schemas.session_summary import SessionSummaryResponse
from app.services.errors import TurnProcessingError
from app.services.session_history import get_user_session_detail, list_user_sessions
from app.services.session_summary import delete_practice_data, summarize_session

router = APIRouter()


@router.get(
    "/api/v1/sessions",
    response_model=list[SessionHistoryItem],
)
async def get_sessions(
    current_user: Annotated[dict[str, Any], Depends(get_current_user)],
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
    current_user: Annotated[dict[str, Any], Depends(get_current_user)],
) -> SessionSummaryResponse:
    try:
        return await summarize_session(current_user["uid"], session_id)
    except TurnProcessingError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.detail) from exc


@router.get(
    "/api/v1/sessions/{session_id}/detail",
    response_model=SessionDetailResponse,
)
async def get_session_detail(
    session_id: str,
    current_user: Annotated[dict[str, Any], Depends(get_current_user)],
) -> SessionDetailResponse:
    try:
        return await get_user_session_detail(current_user["uid"], session_id)
    except TurnProcessingError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.detail) from exc


@router.delete("/api/v1/user/data", status_code=204)
async def delete_user_data(
    current_user: Annotated[dict[str, Any], Depends(get_current_user)],
    scope: Literal["practice", "account"] = "practice",
) -> None:
    if current_user["uid"] == "dev-local-user":
        raise HTTPException(403, "Choose an individual development profile.")
    uid = current_user["uid"]
    if scope == "account" and (
        not current_user.get("firebase") or time.time() - current_user.get("auth_time", 0) > 300
    ):
        raise HTTPException(403, "Sign in again before deleting the account.")
    try:
        await delete_practice_data(uid)
        if scope == "account":
            await db.mongo_database["user_profiles"].delete_many({"user_id": uid})
            await db.mongo_database["users"].delete_one({"_id": uid})
            await asyncio.to_thread(auth.delete_user, uid)
    except (FirebaseError, PyMongoError) as exc:
        raise HTTPException(503, "Deletion incomplete. Please retry.") from exc
    except TurnProcessingError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.detail) from exc
