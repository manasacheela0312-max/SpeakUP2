import json
import logging

import httpx
from pydantic import ValidationError
from pymongo.errors import PyMongoError

from app import db
from app.config import get_settings
from app.schemas.session_summary import CoachingTips, SessionSummaryResponse
from app.services.errors import TurnProcessingError

logger = logging.getLogger(__name__)

GROQ_CHAT_URL = "https://api.groq.com/openai/v1/chat/completions"
MESSAGE_COLLECTION = "conversation_messages"


async def summarize_session(
    user_id: str,
    session_id: str,
) -> SessionSummaryResponse:
    if db.mongo_database is None:
        raise TurnProcessingError(
            "Conversation storage is unavailable: MongoDB is not connected.",
            status_code=503,
        )

    pipeline = [
        {
            "$match": {
                "user_id": user_id,
                "session_id": session_id,
                "role": "user",
                "fluency": {"$exists": True},
            }
        },
        {
            "$group": {
                "_id": None,
                "average_wpm": {"$avg": "$fluency.wpm"},
                "total_filler_words": {"$sum": "$fluency.filler_count"},
                "total_long_pauses": {
                    "$sum": {"$size": {"$ifNull": ["$fluency.long_pauses", []]}}
                },
                "turn_count": {"$sum": 1},
            }
        },
    ]
    try:
        aggregated = await db.mongo_database[MESSAGE_COLLECTION].aggregate(
            pipeline
        ).to_list(length=1)
    except PyMongoError as exc:
        logger.exception("Unable to aggregate session fluency")
        raise TurnProcessingError(
            "Session summary is unavailable: check the MongoDB connection.",
            status_code=503,
        ) from exc

    totals = aggregated[0] if aggregated else {}
    summary = {
        "average_wpm": round(float(totals.get("average_wpm") or 0), 2),
        "total_filler_words": int(totals.get("total_filler_words") or 0),
        "total_long_pauses": int(totals.get("total_long_pauses") or 0),
        "turn_count": int(totals.get("turn_count") or 0),
    }

    settings = get_settings()
    groq_api_key = (settings.groq_api_key or "").strip()
    if not groq_api_key:
        raise TurnProcessingError(
            "Session coaching tips are unavailable: configure GROQ_API_KEY.",
            status_code=503,
        )

    prompt = (
        "Give exactly two concise, encouraging, actionable spoken-English "
        "coaching tips based only on these session metrics. Do not invent "
        "observations. If turn_count is zero, give general practice tips. "
        "Return a JSON object with a 'tips' array containing exactly two strings.\n"
        f"Session metrics: {json.dumps(summary)}"
    )
    try:
        async with httpx.AsyncClient(timeout=30.0) as client:
            response = await client.post(
                GROQ_CHAT_URL,
                headers={"Authorization": f"Bearer {groq_api_key}"},
                json={
                    "model": settings.groq_chat_model,
                    "messages": [
                        {
                            "role": "system",
                            "content": (
                                "You are a kind spoken-English fluency coach. "
                                "Output only valid JSON."
                            ),
                        },
                        {"role": "user", "content": prompt},
                    ],
                    "temperature": 0.3,
                    "response_format": {"type": "json_object"},
                },
            )
            response.raise_for_status()
        content = response.json()["choices"][0]["message"]["content"]
        tips = CoachingTips.model_validate(json.loads(content)).tips
    except (
        httpx.HTTPError,
        json.JSONDecodeError,
        KeyError,
        IndexError,
        TypeError,
        ValidationError,
    ) as exc:
        logger.exception("Groq session coaching tips failed")
        raise TurnProcessingError(
            "Session coaching tips failed: check Groq availability and model configuration.",
            status_code=502,
        ) from exc

    return SessionSummaryResponse(
        session_id=session_id,
        **summary,
        coaching_tips=tips,
    )
