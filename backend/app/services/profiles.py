import logging

from pymongo.errors import PyMongoError

from app import db
from app.schemas.profile import ProfileSettings
from app.services.errors import TurnProcessingError

logger = logging.getLogger(__name__)

PROFILE_COLLECTION = "user_profiles"


async def get_profile(user_id: str) -> ProfileSettings:
    if db.mongo_database is None:
        raise TurnProcessingError(
            "Profile storage is unavailable: MongoDB is not connected.",
            status_code=503,
        )
    try:
        saved = await db.mongo_database[PROFILE_COLLECTION].find_one(
            {"user_id": user_id}
        )
    except PyMongoError as exc:
        logger.exception("Unable to load user profile")
        raise TurnProcessingError(
            "Profile storage is unavailable: check the MongoDB connection.",
            status_code=503,
        ) from exc
    if saved is None:
        return ProfileSettings()
    saved.pop("_id", None)
    saved.pop("user_id", None)
    return ProfileSettings.model_validate(saved)


async def save_profile(user_id: str, settings: ProfileSettings) -> ProfileSettings:
    if db.mongo_database is None:
        raise TurnProcessingError(
            "Profile storage is unavailable: MongoDB is not connected.",
            status_code=503,
        )
    try:
        await db.mongo_database[PROFILE_COLLECTION].update_one(
            {"user_id": user_id},
            {"$set": settings.model_dump()},
            upsert=True,
        )
    except PyMongoError as exc:
        logger.exception("Unable to save user profile")
        raise TurnProcessingError(
            "Profile storage is unavailable: check the MongoDB connection.",
            status_code=503,
        ) from exc
    return settings
