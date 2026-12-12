import logging
from datetime import datetime, timezone

import httpx
from pymongo.errors import PyMongoError

from app import db
from app.config import get_settings
from app.prompts.partner import PARTNER_SYSTEM_PROMPT
from app.schemas.turn import FluencyMetrics
from app.services.errors import TurnProcessingError

GROQ_CHAT_URL = "https://api.groq.com/openai/v1/chat/completions"
MESSAGE_COLLECTION = "conversation_messages"
HISTORY_MESSAGE_LIMIT = 12

logger = logging.getLogger(__name__)


async def generate_partner_reply(
    user_id: str,
    session_id: str,
    user_transcript: str,
    scenario: str,
    fluency: FluencyMetrics,
) -> str:
    settings = get_settings()
    groq_api_key = (settings.groq_api_key or "").strip()
    if not groq_api_key:
        raise TurnProcessingError(
            "Partner agent is unavailable: configure GROQ_API_KEY.",
            status_code=503,
        )
    if db.mongo_database is None:
        raise TurnProcessingError(
            "Conversation storage is unavailable: MongoDB is not connected.",
            status_code=503,
        )

    try:
        history = (
            await db.mongo_database[MESSAGE_COLLECTION]
            .find({"user_id": user_id, "session_id": session_id})
            .sort([("created_at", -1), ("_id", -1)])
            .limit(HISTORY_MESSAGE_LIMIT)
            .to_list(length=HISTORY_MESSAGE_LIMIT)
        )
    except PyMongoError as exc:
        logger.exception("Unable to load conversation history")
        raise TurnProcessingError(
            "Conversation storage is unavailable: check the MongoDB connection.",
            status_code=503,
        ) from exc
    history.reverse()

    messages = [
        {"role": "system", "content": PARTNER_SYSTEM_PROMPT},
        *[
            {"role": message["role"], "content": message["content"]}
            for message in history
            if message.get("role") in {"user", "assistant"}
            and isinstance(message.get("content"), str)
        ],
        {
            "role": "user",
            "content": (
                f"Practice scenario: {scenario}\n"
                f"Learner said: {user_transcript}"
            ),
        },
    ]
    headers = {"Authorization": f"Bearer {groq_api_key}"}
    payload = {
        "model": settings.groq_chat_model,
        "messages": messages,
        "temperature": 0.7,
    }
    try:
        async with httpx.AsyncClient(timeout=30.0) as client:
            response = await client.post(
                GROQ_CHAT_URL,
                headers=headers,
                json=payload,
            )
            response.raise_for_status()
        reply = response.json()["choices"][0]["message"]["content"].strip()
    except (
        httpx.HTTPError,
        ValueError,
        KeyError,
        IndexError,
        TypeError,
        AttributeError,
    ) as exc:
        logger.exception("Groq partner reply generation failed")
        raise TurnProcessingError(
            "Partner agent failed: check GROQ_API_KEY and Groq service availability.",
            status_code=502,
        ) from exc
    if not reply:
        raise TurnProcessingError(
            "Partner agent returned an empty reply.",
            status_code=502,
        )

    created_at = datetime.now(timezone.utc)
    try:
        await db.mongo_database[MESSAGE_COLLECTION].insert_many(
            [
                {
                    "user_id": user_id,
                    "session_id": session_id,
                    "role": "user",
                    "content": user_transcript,
                    "scenario": scenario,
                    "transcript_word_count": len(user_transcript.split()),
                    "fluency": fluency.model_dump(),
                    "created_at": created_at,
                },
                {
                    "user_id": user_id,
                    "session_id": session_id,
                    "role": "assistant",
                    "content": reply,
                    "created_at": created_at,
                },
            ]
        )
    except PyMongoError as exc:
        logger.exception("Unable to save conversation messages")
        raise TurnProcessingError(
            "Conversation storage is unavailable: check the MongoDB connection.",
            status_code=503,
        ) from exc
    return reply
