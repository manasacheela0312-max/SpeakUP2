import logging
from urllib.parse import parse_qsl

import certifi
from motor.motor_asyncio import AsyncIOMotorClient, AsyncIOMotorDatabase
from pymongo.errors import ConfigurationError, OperationFailure, PyMongoError

from app.config import get_settings

logger = logging.getLogger(__name__)

mongo_client: AsyncIOMotorClient | None = None
mongo_database: AsyncIOMotorDatabase | None = None


def _tls_options(uri: str) -> dict[str, str]:
    options = {k.lower(): v.lower() for k, v in parse_qsl(uri.partition("?")[2])}
    # Atlas uses TLS by default. Do not change plain local MongoDB or a custom CA.
    tls = options.get("tls", options.get("ssl"))
    if "tlscafile" in options or tls == "false":
        return {}
    if uri.startswith("mongodb+srv://") or tls == "true":
        return {"tlsCAFile": certifi.where()}
    return {}


def _log_failure(exc: Exception) -> None:
    # Driver messages can include connection details. Log only the diagnosis.
    if "CERTIFICATE_VERIFY_FAILED" in str(exc):
        reason = "TLS certificate verification failed"
    elif isinstance(exc, OperationFailure) and exc.code in (18, 8000):
        reason = "authentication failed; verify Atlas database credentials and authSource"
    elif isinstance(exc, ConfigurationError):
        reason = "check MongoDB URI and DNS configuration"
    else:
        reason = "check server reachability and Atlas network access"
    logger.warning("MongoDB unavailable (%s): %s", type(exc).__name__, reason)


async def connect_mongodb() -> bool:
    """Use one Motor connection pool for the FastAPI lifespan."""
    global mongo_client, mongo_database
    if mongo_client is not None:
        return await check_mongodb()
    settings = get_settings()
    if "<" in settings.mongo_uri and ">" in settings.mongo_uri:
        logger.error("Replace the Atlas placeholders in MONGO_URI with URL-encoded database credentials")
        return False
    client = None
    try:
        client = AsyncIOMotorClient(
            settings.mongo_uri,
            serverSelectionTimeoutMS=5000,
            **_tls_options(settings.mongo_uri),
        )
        database = client[settings.mongo_db_name]
    except (PyMongoError, ValueError, TypeError, OSError) as exc:
        if client is not None:
            client.close()
        _log_failure(exc)
        return False
    # Motor reconnects after transient errors using the same client.
    mongo_client, mongo_database = client, database
    connected = await check_mongodb()
    if connected:
        logger.info("MongoDB connection established")
    return connected


async def check_mongodb() -> bool:
    """Return whether MongoDB responds to a ping."""
    if mongo_client is None:
        return await connect_mongodb()

    try:
        await mongo_client.admin.command("ping")
        return True
    except (PyMongoError, OSError) as exc:
        _log_failure(exc)
        return False


async def close_mongodb() -> None:
    """Close the Motor client."""
    global mongo_client, mongo_database

    if mongo_client is not None:
        mongo_client.close()
    mongo_client = None
    mongo_database = None
