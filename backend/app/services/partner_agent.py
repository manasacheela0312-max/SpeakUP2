import json
import logging
import re
from datetime import UTC, datetime

import httpx
from pymongo.errors import BulkWriteError, DuplicateKeyError, PyMongoError

from app import db
from app.config import get_settings
from app.prompts.partner import PARTNER_SYSTEM_PROMPT, SCENARIOS, guided_prompt
from app.schemas.practice import GuidedStart
from app.schemas.turn import FluencyMetrics
from app.services.errors import TurnProcessingError, provider_error, retry_generation
from app.services.partner_guard import checked_reply, clarify, unclear, usable_speech

GROQ_CHAT_URL = "https://api.groq.com/openai/v1/chat/completions"
MESSAGE_COLLECTION = "conversation_messages"
SESSION_COLLECTION = "conversation_sessions"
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
    if scenario not in SCENARIOS:
        raise TurnProcessingError("Unknown practice scenario.", 422)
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

    if any(m.get("scenario") and m["scenario"] != scenario for m in history):
        raise TurnProcessingError("Start another session to change scenarios.", 409)
    stored = next(
        (
            m["plan"]
            for m in reversed(history)
            if m.get("role") == "assistant" and m.get("plan")
        ),
        None,
    )
    try:
        guided = opening or (GuidedStart.model_validate(stored) if stored else None)
    except ValueError as exc:
        raise TurnProcessingError(
            "Invalid practice plan. Start another session.", 409
        ) from exc
    if guided and (guided.scenario != scenario or guided.session_id != session_id):
        raise TurnProcessingError("Start another session to change scenarios.", 409)
    plan = guided.model_dump() if guided else None

    context = {
        "scenario": scenario,
        "previous_speech": [
            row["content"]
            for row in history
            if row.get("role") == "user"
            and usable_speech(row.get("content"))
            and not unclear(row["content"])
        ],
        "latest_speech": user_transcript,
    }
    headers = {"Authorization": f"Bearer {groq_api_key}"}

    async def guard(candidate: str, prior: list) -> str:
        return await checked_reply(
            candidate,
            context,
            prior,
            headers=headers,
            model=settings.groq_chat_model,
            url=GROQ_CHAT_URL,
        )

    if opening and history:
        if (
            len(history) == 1
            and history[0].get("role") == "assistant"
            and history[0].get("plan") == plan
        ):
            return await guard(history[0].get("content"), [])
        raise TurnProcessingError("Session already started.", 409)

    prompt = PARTNER_SYSTEM_PROMPT + " " + SCENARIOS[scenario]
    if plan:
        prompt += guided_prompt(plan)
    if opening:
        prompt += (
            " Open with a welcoming question. Nothing is known about this learner yet."
        )
    payload = {
        "model": settings.groq_chat_model,
        "messages": [
            {"role": "system", "content": prompt},
            {"role": "user", "content": json.dumps(context, ensure_ascii=False)},
        ],
        "temperature": 0.7,
    }

    async def request() -> str:
        return await _request_reply(headers, payload, plan)

    if not opening and (unclear(user_transcript) or not usable_speech(user_transcript)):
        reply = clarify(scenario, history)
    else:
        candidate = await retry_generation(request) if plan else await request()
        reply = await guard(candidate, history)

    created_at = datetime.now(UTC)
    try:
        await db.mongo_database[SESSION_COLLECTION].update_one(
            {"user_id": user_id, "session_id": session_id},
            {
                "$setOnInsert": {
                    "_id": {"uid": user_id, "session": session_id},
                    "user_id": user_id,
                    "session_id": session_id,
                    "scenario": scenario,
                    "plan": plan,
                    "created_at": created_at,
                },
                "$set": {"last_active_at": created_at},
            },
            upsert=True,
        )
        common = {
            "user_id": user_id,
            "session_id": session_id,
            "created_at": created_at,
        }
        rows = []
        if fluency is not None:
            rows.append(
                {
                    **common,
                    "role": "user",
                    "content": user_transcript,
                    "scenario": scenario,
                    "transcript_word_count": len(user_transcript.split()),
                    "fluency": fluency.model_dump(),
                }
            )
        rows.append(
            {
                **common,
                "role": "assistant",
                "content": reply,
                "plan": plan,
                "scenario": scenario,
            }
        )
        if opening:
            # Parallel start requests may both have read an empty history.
            rows[0]["_id"] = {"uid": user_id, "opening": session_id}
        await db.mongo_database[MESSAGE_COLLECTION].insert_many(rows)
    except (DuplicateKeyError, BulkWriteError) as exc:
        if opening:
            existing = await db.mongo_database[MESSAGE_COLLECTION].find_one(
                {
                    "user_id": user_id,
                    "session_id": session_id,
                    "role": "assistant",
                    "plan": plan,
                }
            )
            if existing:
                return await guard(existing.get("content"), [])
        raise TurnProcessingError(
            "Unable to confirm conversation save. Retry.", 503
        ) from exc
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


async def _request_reply(headers: dict, payload: dict, plan: dict | None) -> str:
    try:
        async with httpx.AsyncClient(timeout=16.0 if plan else 30.0) as client:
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
        logger.warning("Partner generation failed (%s)", type(exc).__name__)
        raise provider_error(exc, "Partner reply unavailable. Please retry.") from exc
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
    return reply
