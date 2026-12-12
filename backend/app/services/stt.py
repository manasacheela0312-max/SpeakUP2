import logging

import httpx

from app.config import get_settings
from app.services.errors import TurnProcessingError

logger = logging.getLogger(__name__)

GROQ_TRANSCRIPT_URL = "https://api.groq.com/openai/v1/audio/transcriptions"
DEEPGRAM_TRANSCRIPT_URL = "https://api.deepgram.com/v1/listen"
VERBATIM_PROMPT = (
    "Transcribe verbatim, keeping every filler word like um, uh, ah, "
    "actually, basically, and pauses."
)


async def transcribe_audio(
    audio_bytes: bytes,
    filename: str,
    content_type: str,
) -> str:
    settings = get_settings()
    groq_api_key = (settings.groq_api_key or "").strip()

    try:
        if not groq_api_key:
            raise ValueError("GROQ_API_KEY is not configured")

        headers = {"Authorization": f"Bearer {groq_api_key}"}
        data = {
            "model": "whisper-large-v3-turbo",
            "prompt": VERBATIM_PROMPT,
            "response_format": "json",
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
        transcript = response.json().get("text", "").strip()
        if not transcript:
            raise ValueError("Groq returned an empty transcript")
        return transcript
    except (httpx.HTTPError, ValueError, AttributeError, TypeError) as exc:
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
        transcript = (
            response.json()["results"]["channels"][0]["alternatives"][0][
                "transcript"
            ].strip()
        )
    except (
        httpx.HTTPError,
        ValueError,
        KeyError,
        IndexError,
        TypeError,
        AttributeError,
    ) as exc:
        logger.exception("Deepgram transcription failed")
        raise TurnProcessingError(
            "Transcription failed: check the Deepgram API key and service availability.",
            status_code=502,
        ) from exc
    if not transcript:
        raise TurnProcessingError(
            "Transcription provider returned an empty transcript.",
            status_code=502,
        )
    return transcript
