import logging
import re
from datetime import datetime, timezone

import httpx
from pymongo.errors import PyMongoError

from app import db
from app.config import get_settings
from app.prompts.partner import PARTNER_SYSTEM_PROMPT, guided_prompt
from app.schemas.practice import GuidedStart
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
    fluency: FluencyMetrics | None,
    opening: GuidedStart | None = None,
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

    if opening and history:
        if len(history) == 1 and history[0].get("plan") == opening.model_dump():
            return history[0]["content"]
        raise TurnProcessingError("Session already started.", 409)
    plan = opening.model_dump() if opening else next(
        (m["plan"] for m in reversed(history) if m.get("plan")), None
    )
    if plan and scenario != plan["scenario"]:
        raise TurnProcessingError("Start another session to change scenarios.", 409)
    prompt = PARTNER_SYSTEM_PROMPT + (guided_prompt(plan) if plan else "")
    messages = [
        {"role": "system", "content": prompt},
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
                + ("Start with a welcoming opening question." if opening
                   else f"Learner said: {user_transcript}")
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

    if plan:
        reply = _guided_question(reply)
    sentences = re.split(r"(?<=[.!?])\s+", reply)
    if len(sentences) > 2 or not reply.endswith("?") or reply.count("?") != 1:
        raise TurnProcessingError("Please retry for a shorter follow-up.", 502)
    if plan and any(
        m["role"] == "assistant" and m["content"].casefold().endswith(sentences[-1].casefold())
        for m in history
    ):
        raise TurnProcessingError("The coach repeated a question. Please retry.", 502)

    created_at = datetime.now(timezone.utc)
    try:
        common = {"user_id": user_id, "session_id": session_id, "created_at": created_at}
        rows = []
        if fluency is not None:
            rows.append({
                **common, "role": "user", "content": user_transcript,
                "scenario": scenario, "transcript_word_count": len(user_transcript.split()),
                "fluency": fluency.model_dump(),
            })
        rows.append({**common, "role": "assistant", "content": reply, "plan": plan})
        await db.mongo_database[MESSAGE_COLLECTION].insert_many(rows)
    except PyMongoError as exc:
        logger.exception("Unable to save conversation messages")
        raise TurnProcessingError(
            "Conversation storage is unavailable: check the MongoDB connection.",
            status_code=503,
        ) from exc
    return reply


def _guided_question(reply: str) -> str:
    """Keep one generated question and at most one introductory statement."""
    sentences = re.split(r"(?<=[.!?])\s+", reply)
    if len(sentences) <= 2 and reply.count("?") <= 1:
        return reply
    if not sentences[-1].endswith("?"):
        return reply  # the normal response validator rejects malformed endings
    intro = sentences[0] if sentences[0].endswith((".", "!")) else ""
    return " ".join(filter(None, [intro, sentences[-1]]))
