from pydantic import BaseModel, Field, ValidationError, field_validator


class GrammarUpgrade(BaseModel):
    original: str = Field(min_length=1)
    improved: str = Field(min_length=1)
    reason: str = Field(min_length=1)

    @field_validator("original", "improved", "reason")
    @classmethod
    def values_must_not_be_blank(cls, value: str) -> str:
        value = value.strip()
        if not value:
            raise ValueError("Grammar upgrade fields must not be blank")
        return value


class LanguageFinding(BaseModel, str_strip_whitespace=True, extra="forbid"):
    evidence: str = Field(min_length=1)
    observation: str = Field(min_length=1)
    tip: str = Field(min_length=1)
    confidence: float = Field(ge=0, le=1, strict=True)


class GrammarCoachResult(BaseModel):
    vocabulary: LanguageFinding | None = None
    clarity: LanguageFinding | None = None
    grammar_upgrades: list[GrammarUpgrade] = Field(max_length=3)
    coaching_tips: list[str] = Field(min_length=2, max_length=2)

    @field_validator("vocabulary", "clarity", mode="wrap")
    @classmethod
    def discard_invalid_finding(cls, value, handler):
        # Optional observations must never invalidate an otherwise usable scorecard.
        try:
            return handler(value)
        except ValidationError:
            return None

    @field_validator("coaching_tips")
    @classmethod
    def tips_must_not_be_blank(cls, tips: list[str]) -> list[str]:
        cleaned_tips = [tip.strip() for tip in tips]
        if any(not tip for tip in cleaned_tips):
            raise ValueError("Coaching tips must not be blank")
        return cleaned_tips
