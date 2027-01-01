from datetime import date, datetime

from pydantic import BaseModel, Field


class DashboardSummary(BaseModel):
    current_streak: int = Field(ge=0)
    total_practice_minutes: float = Field(ge=0)
    total_sessions: int = Field(ge=0)
    average_wpm: float = Field(ge=0)
    average_score: float = Field(ge=0, le=100)


class ModeBreakdown(BaseModel):
    mode: str
    sessions: int = Field(ge=0)
    minutes: float = Field(ge=0)


class DailyTrend(BaseModel):
    day: date
    average_wpm: float = Field(ge=0)
    filler_words: int = Field(ge=0)
    reading_accuracy: float = Field(ge=0, le=100)


class DailyGoalProgress(BaseModel):
    completed_minutes: float = Field(ge=0)
    target_minutes: int = Field(ge=5)


class RecentActivity(BaseModel):
    mode: str
    title: str
    score: int = Field(ge=0, le=100)
    wpm: float = Field(ge=0)
    created_at: datetime


class DashboardStatsResponse(BaseModel):
    summary: DashboardSummary
    mode_breakdown: list[ModeBreakdown]
    trends: list[DailyTrend]
    daily_goal: DailyGoalProgress
    recent_activity: list[RecentActivity]
