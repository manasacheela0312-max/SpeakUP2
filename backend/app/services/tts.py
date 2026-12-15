import asyncio
import base64

import aiohttp
import edge_tts

from app.services.errors import TurnProcessingError

VOICE = "en-IN-NeerjaNeural"


async def synthesize_speech(text: str) -> str:
    communication = edge_tts.Communicate(text, VOICE)
    audio_chunks: list[bytes] = []
    try:
        async with asyncio.timeout(20):
            async for chunk in communication.stream():
                if chunk["type"] == "audio":
                    audio_chunks.append(chunk["data"])
    except (edge_tts.exceptions.EdgeTTSException, aiohttp.ClientError, TimeoutError) as exc:
        raise TurnProcessingError(
            "Speech synthesis failed: check the network connection and retry.",
            status_code=502,
        ) from exc
    if not audio_chunks:
        raise TurnProcessingError(
            "Speech synthesis returned no audio.",
            status_code=502,
        )
    return base64.b64encode(b"".join(audio_chunks)).decode("ascii")
