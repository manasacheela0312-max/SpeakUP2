import logging
from datetime import UTC, datetime

from pymongo import ReturnDocument
from pymongo.errors import PyMongoError

from app import db
from app.schemas.user_profile import UserProfileResponse
from app.services.errors import TurnProcessingError

logger = logging.getLogger(__name__)


async def sync_user_profile(
    claims: dict, requested_name: str | None = None
) -> UserProfileResponse:
    """Create a profile once, then return the profile belonging to token UID."""
    if db.mongo_database is None:
        raise TurnProcessingError("User profile storage is unavailable.", 503)
    uid = claims["uid"]
    email = claims.get("email")
    if not isinstance(email, str) or not email.strip():
        raise TurnProcessingError("A verified account email is required.", 400)
    token_name = claims.get("name")
    name = (requested_name or token_name or email.split("@", 1)[0]).strip()
    if not name:
        name = email.split("@", 1)[0]
    now = datetime.now(UTC)
    initial = {"uid": uid, "created_at": now}
    changes = {"updated_at": now, "email": email.strip().lower()}
    # An explicit registration/profile edit wins over a concurrent auth listener.
    if requested_name and requested_name.strip():
        changes["name"] = name[:120]
        changes["name_explicit"] = True
    else:
        initial["name"] = name[:120]
    try:
        profile = await db.mongo_database["users"].find_one_and_update(
            {"_id": uid},
            {
                "$setOnInsert": initial,
                "$set": changes,
            },
            upsert=True,
            return_document=ReturnDocument.AFTER,
        )
        # Repair legacy fallback names only when Firebase has a real display name.
        if (
            not requested_name
            and token_name
            and not profile.get("name_explicit")
            and profile["name"] == email.split("@", 1)[0]
            and profile["name"] != name
        ):
            profile = await db.mongo_database["users"].find_one_and_update(
                {"_id": uid, "name": profile["name"], "name_explicit": {"$ne": True}},
                {"$set": {"name": name[:120]}},
                return_document=ReturnDocument.AFTER,
            ) or await db.mongo_database["users"].find_one({"_id": uid})
    except PyMongoError as exc:
        logger.exception("MongoDB user profile upsert failed")
        raise TurnProcessingError("Could not load your user profile.", 503) from exc
    return UserProfileResponse(
        uid=profile["uid"], name=profile["name"], email=profile["email"]
    )
