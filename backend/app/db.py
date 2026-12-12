import logging

from motor.motor_asyncio import AsyncIOMotorClient, AsyncIOMotorDatabase

from app.config import get_settings

logger = logging.getLogger(__name__)

mongo_client: AsyncIOMotorClient | None = None
mongo_database: AsyncIOMotorDatabase | None = None


async def connect_mongodb() -> bool:
    """Create the Motor client and verify the MongoDB connection."""
    global mongo_client, mongo_database

    settings = get_settings()
    mongo_client = AsyncIOMotorClient(
        settings.mongo_uri,
        serverSelectionTimeoutMS=5000,
    )
    mongo_database = mongo_client[settings.mongo_db_name]

    try:
        await mongo_client.admin.command("ping")
        logger.info("MongoDB connection established")
        return True
    except Exception as exc:
        logger.warning("MongoDB connection unavailable: %s", exc)
        return False


async def check_mongodb() -> bool:
    """Return whether MongoDB responds to a ping."""
    if mongo_client is None:
        return await connect_mongodb()

    try:
        await mongo_client.admin.command("ping")
        return True
    except Exception as exc:
        logger.warning("MongoDB ping failed: %s", exc)
        return False


async def close_mongodb() -> None:
    """Close the Motor client."""
    global mongo_client, mongo_database

    if mongo_client is not None:
        mongo_client.close()
    mongo_client = None
    mongo_database = None
