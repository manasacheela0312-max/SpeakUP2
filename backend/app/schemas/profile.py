from typing import Literal
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from pydantic import BaseModel, ConfigDict, Field, field_validator


ScenarioName = Literal[
    "casual_chat",
    "college_viva",
    "hr_screening",
    "office_standup",
    "ordering_food",
]


class ProfileSettings(BaseModel):
    model_config = ConfigDict(extra="forbid")

    display_name: str = Field(default="Learner", min_length=1, max_length=60)
    avatar_color: Literal["navy", "teal", "sky", "beige"] = "sky"
    daily_goal_minutes: Literal[5, 10, 15, 20, 30] = 5
    preferred_scenario: ScenarioName = "casual_chat"
    streak_enabled: bool = True
    timezone: str = "Asia/Kolkata"
    native_language: str = Field(default="English", min_length=1, max_length=40)
    reading_speed: Literal[0.75, 1.0, 1.25, 1.5] = 1.0
    audio_hints: bool = True

    @field_validator("display_name", "native_language")
    @classmethod
    def strip_nonempty_values(cls, value: str) -> str:
        cleaned = value.strip()
        if not cleaned:
            raise ValueError("This field must not be empty")
        return cleaned

    @field_validator("timezone")
    @classmethod
    def timezone_must_exist(cls, value: str) -> str:
        try:
            ZoneInfo(value)
        except ZoneInfoNotFoundError as exc:
            raise ValueError("Timezone must be a valid IANA timezone") from exc
        return value
