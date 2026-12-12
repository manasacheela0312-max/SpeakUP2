import logging

import httpx
from pydantic import ValidationError

from app.config import get_settings
from app.schemas.turn import WordTiming
from app.services.errors import TurnProcessingError

logger = logging.getLogger(__name__)

GROQ_TRANSCRIPT_URL = "https://api.groq.com/openai/v1/audio/transcriptions"
DEEPGRAM_TRANSCRIPT_URL = "https://api.deepgram.com/v1/listen"
VERBATIM_PROMPT = (
    "Transcribe verbatim, keeping every filler word like um, uh, ah, "
    "actually, basically, and pauses."
)


def _parse_timed_words(raw_words: object) -> list[WordTiming]:
    if not isinstance(raw_words, list):
        raise ValueError("Transcription response has no word timestamps")
    return [WordTiming.model_validate(word) for word in raw_words]


def _parse_groq_response(payload: object) -> tuple[str, list[WordTiming]]:
    if not isinstance(payload, dict):
        raise ValueError("Groq returned an invalid response")
    transcript = payload.get("text")
    if not isinstance(transcript, str) or not transcript.strip():
        raise ValueError("Groq returned an empty transcript")
    word_timings = _parse_timed_words(payload.get("words"))
    if not word_timings:
        raise ValueError("Groq returned no word timestamps")
    return transcript.strip(), word_timings


def _parse_deepgram_response(payload: object) -> tuple[str, list[WordTiming]]:
    if not isinstance(payload, dict):
        raise ValueError("Deepgram returned an invalid response")
    try:
        results = payload["results"]
        alternative = results["channels"][0]["alternatives"][0]
        transcript = alternative["transcript"]
        word_timings = _parse_timed_words(alternative["words"])
    except (KeyError, IndexError, TypeError) as exc:
        raise ValueError("Deepgram returned an invalid response") from exc
    if not isinstance(transcript, str) or not transcript.strip():
        raise ValueError("Deepgram returned an empty transcript")
    if not word_timings:
        raise ValueError("Deepgram returned no word timestamps")
    return transcript.strip(), word_timings


async def transcribe_audio(
    audio_bytes: bytes,
    filename: str,
    content_type: str,
) -> tuple[str, list[WordTiming]]:
    settings = get_settings()
    groq_api_key = (settings.groq_api_key or "").strip()

    try:
        if not groq_api_key:
            raise ValueError("GROQ_API_KEY is not configured")

        headers = {"Authorization": f"Bearer {groq_api_key}"}
        data = {
            "model": "whisper-large-v3-turbo",
            "prompt": VERBATIM_PROMPT,
            "response_format": "verbose_json",
            "timestamp_granularities[]": "word",
        }
        files = {"file": (filename, audio_bytes, content_type)}
        async with httpx.AsyncClient(timeout=30.0) as client:
            response = await client.post(
                GROQ_TRANSCRIPT_URL,
                headers=headers,
                data=data,
                files=files,
            )
            response.raise_for_status()
        return _parse_groq_response(response.json())
    except (
        httpx.HTTPError,
        ValueError,
        AttributeError,
        TypeError,
        ValidationError,
    ) as exc:
        logger.warning(
            "Groq transcription failed; trying Deepgram (%s)",
            type(exc).__name__,
        )

    if not settings.deepgram_api_key:
        raise TurnProcessingError(
            "Transcription is unavailable: configure a valid Groq or Deepgram API key.",
            status_code=503,
        )

    headers = {
        "Authorization": f"Token {settings.deepgram_api_key}",
        "Content-Type": content_type,
    }
    params = {
        "model": "nova-2",
        "language": "en-IN",
        "filler_words": "true",
    }
    try:
        async with httpx.AsyncClient(timeout=30.0) as client:
            response = await client.post(
                DEEPGRAM_TRANSCRIPT_URL,
                headers=headers,
                params=params,
                content=audio_bytes,
            )
            response.raise_for_status()
        return _parse_deepgram_response(response.json())
    except (
        httpx.HTTPError,
        ValueError,
        TypeError,
        AttributeError,
        ValidationError,
    ) as exc:
        logger.exception("Deepgram transcription failed")
        raise TurnProcessingError(
            "Transcription failed: check the Deepgram API key and service availability.",
            status_code=502,
        ) from exc
