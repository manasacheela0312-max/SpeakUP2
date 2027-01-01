from typing import Annotated, Any

from fastapi import APIRouter, Depends, HTTPException

from app.api.dependencies import get_current_user
from app.schemas.user_profile import UserProfileInput, UserProfileResponse
from app.services.errors import TurnProcessingError
from app.services.progress import ProgressSync, sync_progress
from app.services.user_profiles import sync_user_profile

router = APIRouter()


@router.post("/api/v1/users/me", response_model=UserProfileResponse)
async def get_or_create_current_profile(
    payload: UserProfileInput,
    current_user: Annotated[dict[str, Any], Depends(get_current_user)],
) -> UserProfileResponse:
    try:
        return await sync_user_profile(current_user, payload.name)
    except TurnProcessingError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.detail) from exc


@router.post("/api/v1/users/me/progress")
async def merge_progress(
    payload: ProgressSync,
    current_user: Annotated[dict[str, Any], Depends(get_current_user)],
) -> dict:
    try:
        return await sync_progress(current_user["uid"], payload)
    except TurnProcessingError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.detail) from exc
