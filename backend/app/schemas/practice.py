from typing import Literal

from pydantic import BaseModel, Field

Scenario = Literal["casual_chat", "college_viva", "office_standup", "ordering_food", "hr_screening"]


class GuidedStart(BaseModel):
    session_id: str = Field(pattern=r"^[A-Za-z0-9_-]{1,128}$")
    scenario: Scenario
    level: Literal["foundation", "intermediate", "advanced"] = "intermediate"
    focus: Literal["fillers", "repetition", "pace", "pauses", "grammar", "structure"] = "structure"
    variation: int = Field(default=0, ge=0)


class Opening(BaseModel):
    ai_reply_text: str
    audio_base64: str


class WordRequest(BaseModel):
    word: str = Field(max_length=64, pattern=r"^[A-Za-z]+(?:['-][A-Za-z]+)*$")


class WordAudio(BaseModel):
    audio_base64: str


class PronunciationAssessment(BaseModel):
    word: str = Field(min_length=1, max_length=64)
    provider: str = Field(min_length=1)
    accuracy: float = Field(ge=0, le=100)
    evidence: Literal["word", "phoneme"]
    feedback: str = Field(min_length=1)
