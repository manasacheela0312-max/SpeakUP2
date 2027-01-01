from typing import Literal

from pydantic import BaseModel, Field


class ReadingPassage(BaseModel):
    id: str
    title: str
    difficulty: Literal["Easy", "Medium", "Hard"]
    text: str


class ReadingPassagesResponse(BaseModel):
    passages: list[ReadingPassage]


class ComparedWord(BaseModel):
    target_word: str
    status: Literal["correct", "incorrect", "missed"]
    heard_word: str | None = None


class ReadingEvaluationResponse(BaseModel):
    session_id: str
    passage_id: str | None
    transcript: str
    words: list[ComparedWord]
    extra_words: list[str]
    accuracy_percent: float = Field(ge=0, le=100)
    wpm: float = Field(ge=0)
    mispronounced_count: int = Field(ge=0)
    missed_word_count: int = Field(ge=0)
    total_issue_count: int = Field(ge=0)
