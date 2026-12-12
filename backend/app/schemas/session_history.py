from datetime import datetime

from pydantic import BaseModel


class SessionHistoryItem(BaseModel):
    session_id: str
    scenario: str
    turn_count: int
    average_wpm: float
    fluency_score: int
    last_active_at: datetime
