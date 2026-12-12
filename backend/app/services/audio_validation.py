from io import BytesIO
import math

from fastapi import HTTPException
from mutagen import File as MutagenFile
from mutagen import MutagenError

MAX_AUDIO_DURATION_SECONDS = 90
SUPPORTED_AUDIO_TYPES = {
    "audio/flac",
    "audio/mp3",
    "audio/mp4",
    "audio/mpeg",
    "audio/ogg",
    "audio/wav",
    "audio/x-m4a",
    "audio/x-wav",
}


def validate_audio_upload(audio_bytes: bytes, content_type: str) -> None:
    media_type = content_type.partition(";")[0].strip().lower()
    if media_type not in SUPPORTED_AUDIO_TYPES:
        raise HTTPException(
            status_code=415,
            detail="Unsupported audio MIME type",
        )

    try:
        audio_file = MutagenFile(BytesIO(audio_bytes))
    except (MutagenError, OSError, ValueError) as exc:
        raise HTTPException(status_code=400, detail="Invalid audio file") from exc

    if audio_file is None or not hasattr(audio_file.info, "length"):
        raise HTTPException(status_code=400, detail="Invalid audio file")
    duration = audio_file.info.length
    if (
        not isinstance(duration, (int, float))
        or not math.isfinite(duration)
        or duration <= 0
    ):
        raise HTTPException(status_code=400, detail="Audio duration is invalid")
    if duration > MAX_AUDIO_DURATION_SECONDS:
        raise HTTPException(
            status_code=413,
            detail="Audio must be 90 seconds or shorter",
        )
