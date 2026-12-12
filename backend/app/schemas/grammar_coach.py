from pydantic import BaseModel, Field, field_validator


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


class GrammarCoachResult(BaseModel):
    grammar_upgrades: list[GrammarUpgrade] = Field(max_length=3)
    coaching_tips: list[str] = Field(min_length=2, max_length=2)

    @field_validator("coaching_tips")
    @classmethod
    def tips_must_not_be_blank(cls, tips: list[str]) -> list[str]:
        cleaned_tips = [tip.strip() for tip in tips]
        if any(not tip for tip in cleaned_tips):
            raise ValueError("Coaching tips must not be blank")
        return cleaned_tips
