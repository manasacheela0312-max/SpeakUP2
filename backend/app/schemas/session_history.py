from datetime import datetime
from typing import Literal

from pydantic import BaseModel

from app.schemas.session_summary import SessionSummaryResponse


class SessionHistoryItem(BaseModel):
    session_id: str
    scenario: str
    turn_count: int
    average_wpm: float
    fluency_score: int
    last_active_at: datetime


class ConversationMessage(BaseModel):
    role: Literal["user", "assistant"]
    content: str
    created_at: datetime


class SessionDetailResponse(BaseModel):
    session_id: str
    scenario: str
    messages: list[ConversationMessage]
    summary: SessionSummaryResponse | None = None
