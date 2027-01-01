from typing import Literal

from pydantic import BaseModel, Field, field_validator

from app.schemas.turn import FluencyMetrics


class ScenarioPrompt(BaseModel):
    id: str
    title: str
    kind: Literal["text", "picture"]
    prompt: str
    guiding_question: str
    image_url: str | None = None


class ScenarioPromptsResponse(BaseModel):
    prompts: list[ScenarioPrompt]


class ScenarioAssessment(BaseModel):
    relevance_score: int = Field(ge=0, le=100)
    feedback: list[str] = Field(min_length=1, max_length=3)

    @field_validator("feedback")
    @classmethod
    def feedback_must_be_nonempty(cls, feedback: list[str]) -> list[str]:
        cleaned = [item.strip() for item in feedback]
        if any(not item for item in cleaned):
            raise ValueError("Feedback must not be empty")
        return cleaned


class ScenarioEvaluationResponse(BaseModel):
    session_id: str
    prompt_id: str
    transcript: str
    fluency: FluencyMetrics
    fluency_score: int = Field(ge=0, le=100)
    relevance_score: int = Field(ge=0, le=100)
    overall_score: int = Field(ge=0, le=100)
    feedback: list[str] = Field(min_length=1, max_length=3)
