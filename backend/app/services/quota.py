import logging
from datetime import datetime, time, timedelta, timezone

from fastapi import HTTPException
from redis.asyncio import Redis
from redis.exceptions import (
    ConnectionError as RedisConnectionError,
    RedisError,
    TimeoutError as RedisTimeoutError,
)

from app.config import get_settings

logger = logging.getLogger(__name__)

DAILY_TURN_LIMIT = 50
_redis_client: Redis | None = None
_in_memory_counters: dict[tuple[str, str], int] = {}
_CONSUME_TURN_SCRIPT = """\
local current = redis.call('GET', KEYS[1])
if current and tonumber(current) >= tonumber(ARGV[1]) then
    return 0
end
local count = redis.call('INCR', KEYS[1])
if count == 1 then
    redis.call('EXPIREAT', KEYS[1], ARGV[2])
end
return count
"""


def _get_redis_client() -> Redis | None:
    global _redis_client

    if _redis_client is None:
        settings = get_settings()
        redis_url = (settings.redis_url or "").strip()
        if not redis_url:
            if settings.app_env.lower() == "development":
                return None
            raise HTTPException(
                status_code=503,
                detail="Daily turn quota service is not configured",
            )
        _redis_client = Redis.from_url(redis_url, decode_responses=True)
    return _redis_client


def _consume_in_memory_quota(user_id: str, date_key: str) -> None:
    for key in list(_in_memory_counters):
        if key[1] != date_key:
            del _in_memory_counters[key]
    counter_key = (user_id, date_key)
    count = _in_memory_counters.get(counter_key, 0)
    if count >= DAILY_TURN_LIMIT:
        raise HTTPException(
            status_code=429,
            detail="Daily turn limit reached",
        )
    _in_memory_counters[counter_key] = count + 1


async def consume_turn_quota(user_id: str) -> None:
    now = datetime.now(timezone.utc)
    date_key = now.date().isoformat()
    redis_client = _get_redis_client()
    if redis_client is None:
        _consume_in_memory_quota(user_id, date_key)
        return

    next_day = datetime.combine(
        now.date() + timedelta(days=1),
        time.min,
        tzinfo=timezone.utc,
    )
    key = f"speakup:daily-turns:{user_id}:{date_key}"
    try:
        count = await redis_client.eval(
            _CONSUME_TURN_SCRIPT,
            1,
            key,
            DAILY_TURN_LIMIT,
            int(next_day.timestamp()),
        )
    except HTTPException:
        raise
    except (RedisConnectionError, RedisTimeoutError) as exc:
        settings = get_settings()
        if settings.app_env.lower() == "development":
            logger.warning(
                "Redis daily turn quota is unavailable; using in-memory quota"
            )
            _consume_in_memory_quota(user_id, date_key)
            return
        logger.exception("Redis daily turn quota check failed")
        raise HTTPException(
            status_code=503,
            detail="Daily turn quota service is unavailable",
        ) from exc
    except (RedisError, ValueError) as exc:
        logger.exception("Redis daily turn quota check failed")
        raise HTTPException(
            status_code=503,
            detail="Daily turn quota service is unavailable",
        ) from exc

    if count == 0:
        raise HTTPException(
            status_code=429,
            detail="Daily turn limit reached",
        )


async def close_redis() -> None:
    global _redis_client

    if _redis_client is not None:
        await _redis_client.aclose()
    _redis_client = None
