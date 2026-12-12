from typing import Literal

from pydantic import BaseModel


class WordTiming(BaseModel):
    word: str
    start: float
    end: float


class LongPause(BaseModel):
    start: float
    end: float
    duration: float


class FluencyMetrics(BaseModel):
    wpm: float
    pace_label: Literal["slow", "natural", "fast"]
    filler_count: int
    filler_words: dict[str, int]
    long_pauses: list[LongPause]


class TurnResponse(BaseModel):
    session_id: str
    user_transcript: str
    ai_reply_text: str
    audio_base64: str
    latency_ms: int
    fluency: FluencyMetrics
