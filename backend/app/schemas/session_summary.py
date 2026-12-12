from pydantic import BaseModel, Field, field_validator


class CoachingTips(BaseModel):
    tips: list[str] = Field(min_length=2, max_length=2)

    @field_validator("tips")
    @classmethod
    def tips_must_be_nonempty(cls, tips: list[str]) -> list[str]:
        cleaned_tips = [tip.strip() for tip in tips]
        if any(not tip for tip in cleaned_tips):
            raise ValueError("Coaching tips must not be empty")
        return cleaned_tips


class SessionSummaryResponse(BaseModel):
    session_id: str
    average_wpm: float
    total_filler_words: int
    total_long_pauses: int
    turn_count: int
    coaching_tips: list[str] = Field(min_length=2, max_length=2)
