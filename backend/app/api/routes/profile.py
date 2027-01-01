from typing import Annotated, Any

from fastapi import APIRouter, Depends, HTTPException

from app.api.dependencies import get_current_user
from app.schemas.dashboard import DashboardStatsResponse
from app.schemas.profile import ProfileSettings
from app.services.dashboard_stats import get_dashboard_stats
from app.services.errors import TurnProcessingError
from app.services.profiles import get_profile, save_profile
from app.services.user_profiles import sync_user_profile

router = APIRouter()


@router.get("/api/v1/profile", response_model=ProfileSettings)
async def read_profile(
    current_user: Annotated[dict[str, Any], Depends(get_current_user)],
) -> ProfileSettings:
    try:
        return await get_profile(current_user["uid"])
    except TurnProcessingError as exc:
        raise HTTPException(exc.status_code, exc.detail) from exc


@router.put("/api/v1/profile", response_model=ProfileSettings)
async def update_profile(
    profile: ProfileSettings,
    current_user: Annotated[dict[str, Any], Depends(get_current_user)],
) -> ProfileSettings:
    try:
        if current_user.get("email"):
            await sync_user_profile(current_user, profile.display_name)
        return await save_profile(current_user["uid"], profile)
    except TurnProcessingError as exc:
        raise HTTPException(exc.status_code, exc.detail) from exc


@router.get("/api/v1/dashboard/stats", response_model=DashboardStatsResponse)
async def read_dashboard_stats(
    current_user: Annotated[dict[str, Any], Depends(get_current_user)],
) -> DashboardStatsResponse:
    try:
        return await get_dashboard_stats(current_user["uid"])
    except TurnProcessingError as exc:
        raise HTTPException(exc.status_code, exc.detail) from exc
