import json
import logging

import httpx
from pydantic import ValidationError

from app.config import get_settings
from app.schemas.grammar_coach import GrammarCoachResult
from app.services.errors import TurnProcessingError

logger = logging.getLogger(__name__)

GROQ_CHAT_URL = "https://api.groq.com/openai/v1/chat/completions"


async def coach_session_transcripts(
    transcripts: list[str],
) -> GrammarCoachResult:
    settings = get_settings()
    groq_api_key = (settings.groq_api_key or "").strip()
    if not groq_api_key:
        raise TurnProcessingError(
            "Grammar coaching is unavailable: configure GROQ_API_KEY.",
            status_code=503,
        )

    prompt = (
        "Review every transcript below and return JSON with exactly these keys: "
        "'grammar_upgrades' and 'coaching_tips'. Include at most 3 high-value "
        "upgrades, each with 'original', 'improved', and a concise 'reason'. "
        "Focus on useful grammar and natural phrasing such as tense consistency, "
        "articles, and prepositions. Tailor explanations respectfully for Indian "
        "English speakers; do not mark valid Indian English as incorrect or "
        "overcorrect. If all sentences are already natural, return an empty "
        "grammar_upgrades array. Include exactly 2 concise, personalized, "
        "encouraging coaching tips. Do not invent examples that are not in the "
        "transcripts.\n"
        f"Transcripts: {json.dumps(transcripts, ensure_ascii=False)}"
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
                                "You are a supportive Indian-English clarity coach. "
                                "Return only valid JSON."
                            ),
                        },
                        {"role": "user", "content": prompt},
                    ],
                    "temperature": 0.2,
                    "response_format": {"type": "json_object"},
                },
            )
            response.raise_for_status()
        content = response.json()["choices"][0]["message"]["content"]
        return GrammarCoachResult.model_validate(json.loads(content))
    except (
        httpx.HTTPError,
        json.JSONDecodeError,
        KeyError,
        IndexError,
        TypeError,
        ValidationError,
    ) as exc:
        logger.exception("Groq grammar coaching failed")
        raise TurnProcessingError(
            "Grammar coaching failed: check Groq availability and model configuration.",
            status_code=502,
        ) from exc
