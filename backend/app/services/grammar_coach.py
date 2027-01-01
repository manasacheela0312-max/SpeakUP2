import json
import logging

import httpx
from pydantic import ValidationError

from app.config import get_settings
from app.prompts.evaluation import SESSION_REVIEW
from app.schemas.grammar_coach import GrammarCoachResult
from app.services.errors import TurnProcessingError, provider_error, retry_generation

logger = logging.getLogger(__name__)

GROQ_CHAT_URL = "https://api.groq.com/openai/v1/chat/completions"


async def coach_session_transcripts(
    transcripts: list[str], *, scenario: str | None = None,
) -> GrammarCoachResult:
    settings = get_settings()
    groq_api_key = (settings.groq_api_key or "").strip()
    if not groq_api_key:
        raise TurnProcessingError(
            "Grammar coaching is unavailable: configure GROQ_API_KEY.",
            status_code=503,
        )

    prompt = json.dumps(
        {"scenario": scenario, "transcripts": transcripts}, ensure_ascii=False
    )
    return await retry_generation(lambda: _request_feedback(
        prompt, settings.groq_chat_model, groq_api_key
    ))


async def _request_feedback(prompt: str, model: str, groq_api_key: str) -> GrammarCoachResult:
    try:
        async with httpx.AsyncClient(timeout=30.0) as client:
            response = await client.post(
                GROQ_CHAT_URL,
                headers={"Authorization": f"Bearer {groq_api_key}"},
                json={
                    "model": model,
                    "messages": [
                        {
                            "role": "system",
                            "content": (
                                "You are a supportive Indian-English clarity coach. "
                                + SESSION_REVIEW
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
        logger.warning("Grammar coaching failed (%s)", type(exc).__name__)
        raise provider_error(exc, "Grammar coaching unavailable. Please retry.") from exc
