from typing import Literal

from pydantic import BaseModel, Field

from app.schemas.grammar_coach import GrammarCoachResult, GrammarUpgrade, LanguageFinding
from app.schemas.turn import LongPause


class Assessment(BaseModel):
    # Confidence in the supporting evidence, never a performance score.
    confidence: float = Field(ge=0, le=1)


class Fluency(Assessment):
    wpm: float
    pace: Literal["slow", "natural", "fast", "unknown"]
    pause_count: int
    pauses: list[LongPause]
    pauses_per_100_words: float


class Delivery(Assessment):
    fillers: dict[str, int]
    hesitations: dict[str, int]
    repetitions: dict[str, int]
    openings: dict[str, int]


class Grammar(Assessment):
    corrections: list[GrammarUpgrade] = Field(max_length=3)


class Vocabulary(Assessment):
    unique_words: int
    token_count: int
    repeated_words: dict[str, int]
    finding: LanguageFinding | None


class Clarity(Assessment):
    scenario: str | None
    finding: LanguageFinding | None


class Review(Assessment):
    flags: list[str]
    evidence: list[str]
    feedback: GrammarCoachResult
