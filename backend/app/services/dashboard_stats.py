import logging
import asyncio
from collections import defaultdict
from datetime import date, datetime, timedelta, timezone
from zoneinfo import ZoneInfo

from pymongo.errors import PyMongoError

from app import db
from app.schemas.dashboard import (
    DashboardStatsResponse,
    DashboardSummary,
    DailyGoalProgress,
    DailyTrend,
    ModeBreakdown,
    RecentActivity,
)
from app.services.errors import TurnProcessingError
from app.services.fluency import compute_fluency_score
from app.services.profiles import get_profile

logger = logging.getLogger(__name__)

MESSAGE_COLLECTION = "conversation_messages"
SCENARIO_COLLECTION = "scenario_attempts"
READING_COLLECTION = "reading_attempts"
MAX_STATS_ROWS = 10000

_MODE_LABELS = {
    "casual_ai_chat": "Casual / AI Chat",
    "scenarios_pictures": "Scenarios / Pictures",
    "reading_practice": "Reading Practice",
}


async def _load_rows(collection: str, user_id: str) -> list[dict]:
    cursor = db.mongo_database[collection].find({"user_id": user_id})
    return await cursor.to_list(length=MAX_STATS_ROWS)


def _utc_datetime(value: object) -> datetime | None:
    if not isinstance(value, datetime):
        return None
    return value.replace(tzinfo=timezone.utc) if value.tzinfo is None else value


async def get_dashboard_stats(
    user_id: str,
    now: datetime | None = None,
) -> DashboardStatsResponse:
    if db.mongo_database is None:
        raise TurnProcessingError(
            "Dashboard stats are unavailable: MongoDB is not connected.",
            status_code=503,
        )
    profile = await get_profile(user_id)
    zone = ZoneInfo(profile.timezone)
    current_time = (now or datetime.now(timezone.utc)).astimezone(zone)
    today = current_time.date()
    start_day = today - timedelta(days=6)

    try:
        conversations, scenarios, readings = await asyncio.gather(
            _load_rows(MESSAGE_COLLECTION, user_id),
            _load_rows(SCENARIO_COLLECTION, user_id),
            _load_rows(READING_COLLECTION, user_id),
        )
    except PyMongoError as exc:
        logger.exception("Unable to load dashboard activity")
        raise TurnProcessingError(
            "Dashboard stats are unavailable: check the MongoDB connection.",
            status_code=503,
        ) from exc

    grouped_turns: dict[str, list[dict]] = defaultdict(list)
    for row in conversations:
        if row.get("role") == "user" and isinstance(row.get("session_id"), str):
            grouped_turns[row["session_id"]].append(row)

    activity: list[RecentActivity] = []
    events: list[dict] = []
    for session_id, turns in grouped_turns.items():
        dated_turns = [
            (row, _utc_datetime(row.get("created_at")))
            for row in turns
        ]
        dated_turns = [(row, created) for row, created in dated_turns if created]
        if not dated_turns:
            continue
        wpm_values = [
            float(row.get("fluency", {}).get("wpm") or 0)
            for row, _ in dated_turns
        ]
        words = sum(int(row.get("transcript_word_count") or 0) for row, _ in dated_turns)
        filler_count = sum(
            int(row.get("fluency", {}).get("filler_count") or 0)
            for row, _ in dated_turns
        )
        pause_count = sum(
            len(row.get("fluency", {}).get("long_pauses") or [])
            for row, _ in dated_turns
        )
        average_wpm = (
            round(sum(wpm_values) / len(wpm_values), 2)
            if wpm_values
            else 0.0
        )
        duration_seconds = sum(
            int(row.get("transcript_word_count") or 0) * 60 / float(
                row.get("fluency", {}).get("wpm") or 0
            )
            for row, _ in dated_turns
            if float(row.get("fluency", {}).get("wpm") or 0) > 0
        )
        score = compute_fluency_score(
            average_wpm,
            filler_count,
            pause_count,
            words,
        )
        latest = max(created for _, created in dated_turns)
        event = {
            "mode": "casual_ai_chat",
            "title": f"{len(turns)}-turn conversation",
            "score": score,
            "wpm": average_wpm,
            "filler_count": filler_count,
            "duration_seconds": duration_seconds,
            "created_at": latest,
        }
        events.append(event)
        activity.append(
            RecentActivity(
                mode=event["mode"],
                title=event["title"],
                score=score,
                wpm=average_wpm,
                created_at=latest,
            )
        )

    for row in scenarios:
        created = _utc_datetime(row.get("created_at"))
        if created is None:
            continue
        event = {
            "mode": "scenarios_pictures",
            "title": str(row.get("title") or "Scenario practice"),
            "score": int(row.get("score") or 0),
            "wpm": float(row.get("wpm") or 0),
            "filler_count": int(row.get("filler_count") or 0),
            "duration_seconds": float(row.get("duration_seconds") or 0),
            "created_at": created,
        }
        events.append(event)
        activity.append(
            RecentActivity(
                mode=event["mode"],
                title=event["title"],
                score=event["score"],
                wpm=event["wpm"],
                created_at=created,
            )
        )

    for row in readings:
        created = _utc_datetime(row.get("created_at"))
        if created is None:
            continue
        event = {
            "mode": "reading_practice",
            "title": str(row.get("title") or "Reading practice"),
            "score": round(float(row.get("accuracy_percent") or 0)),
            "wpm": float(row.get("wpm") or 0),
            "filler_count": 0,
            "duration_seconds": float(row.get("duration_seconds") or 0),
            "accuracy": float(row.get("accuracy_percent") or 0),
            "created_at": created,
        }
        events.append(event)
        activity.append(
            RecentActivity(
                mode=event["mode"],
                title=event["title"],
                score=event["score"],
                wpm=event["wpm"],
                created_at=created,
            )
        )

    events.sort(key=lambda event: event["created_at"])
    wpm_values = [event["wpm"] for event in events if event["wpm"] > 0]
    score_values = [event["score"] for event in events]
    total_seconds = sum(event["duration_seconds"] for event in events)
    mode_counts: dict[str, int] = defaultdict(int)
    mode_seconds: dict[str, float] = defaultdict(float)
    days: dict[date, list[dict]] = defaultdict(list)
    for event in events:
        mode_counts[event["mode"]] += 1
        mode_seconds[event["mode"]] += event["duration_seconds"]
        event_day = event["created_at"].astimezone(zone).date()
        days[event_day].append(event)

    active_days = set(days)
    streak = 0
    if profile.streak_enabled:
        day = today if today in active_days else today - timedelta(days=1)
        while day in active_days:
            streak += 1
            day -= timedelta(days=1)

    trends = []
    for offset in range(7):
        trend_day = start_day + timedelta(days=offset)
        records = days.get(trend_day, [])
        daily_wpm = [record["wpm"] for record in records if record["wpm"] > 0]
        reading_scores = [
            record["accuracy"]
            for record in records
            if record["mode"] == "reading_practice"
        ]
        trends.append(
            DailyTrend(
                day=trend_day,
                average_wpm=(
                    round(sum(daily_wpm) / len(daily_wpm), 2)
                    if daily_wpm
                    else 0.0
                ),
                filler_words=sum(record["filler_count"] for record in records),
                reading_accuracy=(
                    round(sum(reading_scores) / len(reading_scores), 2)
                    if reading_scores
                    else 0.0
                ),
            )
        )

    today_records = days.get(today, [])
    goal_minutes = round(
        sum(record["duration_seconds"] for record in today_records) / 60,
        2,
    )
    breakdown = [
        ModeBreakdown(
            mode=mode,
            sessions=mode_counts[mode],
            minutes=round(mode_seconds[mode] / 60, 2),
        )
        for mode in _MODE_LABELS
    ]
    activity.sort(key=lambda item: item.created_at, reverse=True)

    return DashboardStatsResponse(
        summary=DashboardSummary(
            current_streak=streak,
            total_practice_minutes=round(total_seconds / 60, 2),
            total_sessions=len(events),
            average_wpm=(
                round(sum(wpm_values) / len(wpm_values), 2)
                if wpm_values
                else 0.0
            ),
            average_score=(
                round(sum(score_values) / len(score_values), 2)
                if score_values
                else 0.0
            ),
        ),
        mode_breakdown=breakdown,
        trends=trends,
        daily_goal=DailyGoalProgress(
            completed_minutes=goal_minutes,
            target_minutes=profile.daily_goal_minutes,
        ),
        recent_activity=activity[:10],
    )
