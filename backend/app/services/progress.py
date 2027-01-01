"""Merge owner-scoped practice events. Scores come from stored scorecards."""

from datetime import UTC, datetime, timedelta, timezone
from itertools import pairwise
from typing import Literal

from pydantic import AwareDatetime, BaseModel, ConfigDict, Field
from pymongo import ReturnDocument
from pymongo.errors import PyMongoError

from app import db
from app.schemas.profile import ProfileSettings
from app.services.errors import TurnProcessingError
from app.services.profiles import PROFILE_COLLECTION


class Preferences(BaseModel):
    scenario: Literal[
        "casual_chat", "college_viva", "hr_screening", "office_standup", "ordering_food"
    ]
    minutes: Literal[5, 10, 15, 20, 30]


class PracticeTime(BaseModel):
    session_id: str = Field(min_length=1, max_length=128)
    milliseconds: int = Field(ge=0)
    turn_count: int = Field(ge=1)


class Metrics(BaseModel):
    accuracy_percent: float | None = None
    missed_words: int = 0
    mispronounced_words: int = 0
    relevance: int | None = None
    words: int = 0
    pauses: int = 0
    rate: float = 0
    fillers: dict[str, int] = {}
    openings: dict[str, int] = {}
    repeats: dict[str, int] = {}
    grammar: list[str] = []


class CachedRecord(PracticeTime):
    mode: Literal["conversation", "scenario", "reading"] = "conversation"
    scenario: str
    average_wpm: float
    fluency_score: int = Field(ge=0, le=100)
    last_active_at: AwareDatetime
    focus: str | None = None
    tips: list[str] = []
    metrics: Metrics = Metrics()


class Word(BaseModel):
    word: str = Field(min_length=1, max_length=64)
    date: AwareDatetime
    action: Literal["Listened", "Recorded", "Review later", "Reviewed"]


class ProgressSync(BaseModel):
    model_config = ConfigDict(extra="forbid")
    generation: int = Field(default=0, ge=0)
    sessions: list[PracticeTime] = []
    words: list[Word] = []
    legacy: list[CachedRecord] = []
    preferences: Preferences | None = None
    profile_settings: ProfileSettings | None = None
    edit_preferences: bool = False
    offset_minutes: int = Field(default=0, ge=-840, le=840)


def _iso(date: datetime) -> str:
    if date.tzinfo is None:
        date = date.replace(tzinfo=UTC)  # Motor returns naive UTC
    return date.astimezone(UTC).isoformat()


def _record(message, focus, duration):
    score = message["scorecard"]
    return {
        "session_id": message["session_id"],
        "scenario": message.get("scenario") or "casual_chat",
        "turn_count": score["turn_count"],
        "average_wpm": score["average_wpm"],
        "fluency_score": score["fluency_score"],
        "last_active_at": _iso(message["created_at"]),
        "milliseconds": duration,
        "focus": focus,
        "tips": score["coaching_tips"],
        "metrics": {
            "words": score.get("total_words", 0),
            "pauses": score["total_long_pauses"],
            "rate": score.get("filler_rate", 0),
            "fillers": score.get("filler_words", {}),
            "openings": score.get("openings", {}),
            "repeats": score.get("repetitions", {}),
            "grammar": [g["original"] for g in score["grammar_upgrades"]],
        },
    }


def _attempt_record(mode, row, sid, duration):
    words = row.get("total_words", 0)
    metrics = {"words": words, "rate": 0}
    if mode == "reading":
        accuracy = row.get("accuracy_percent", 0)
        score = int(accuracy + 0.5)
        metrics.update(
            accuracy_percent=accuracy,
            missed_words=row.get("missed_words", 0),
            mispronounced_words=row.get("mispronounced_words", 0),
        )
    else:
        score = row.get("score", 0)
        fillers = row.get("filler_count", 0)
        metrics.update(
            rate=100 * fillers / words if words else 0,
            fillers={"spoken filler": fillers},
            relevance=row.get("relevance"),
        )
    return {
        "session_id": sid,
        "mode": mode,
        "turn_count": 1,
        "scenario": row.get("prompt_id")
        or ("reading_practice" if mode == "reading" else "scenario"),
        "average_wpm": row.get("wpm", 0),
        "fluency_score": score,
        "milliseconds": duration or round(1000 * row.get("duration_seconds", 0)),
        "last_active_at": _iso(row["created_at"]),
        "tips": row.get("feedback", []),
        "focus": None,
        "metrics": metrics,
    }


def _xp(records, words, offset):
    # Mirror Flutter Progress. Derive totals instead of incrementing on retry.
    zone = timezone(timedelta(minutes=offset))
    attempts = {
        (w["word"], datetime.fromisoformat(w["date"]).astimezone(zone).date())
        for w in words
        if w["action"] == "Recorded"
    }
    total = 3 * len(attempts) + sum(15 if r["focus"] else 10 for r in records)
    for current, previous in pairwise(records):
        a, b = previous["metrics"], current["metrics"]
        if (
            min(a["words"], b["words"]) >= 20
            and a["rate"] >= 5
            and b["rate"] <= a["rate"] / 2
        ):
            total += 5
    return total


async def _merge(database, uid, user, incoming):
    generation = user.get("generation", 0)
    state = user.get("progress", {})
    times = {r["session_id"]: r["milliseconds"] for r in state.get("records", [])}
    words = {(w["date"], w["word"], w["action"]): w for w in state.get("words", [])}
    # Ignore a stale device's cache after practice deletion.
    durations = {}
    if incoming.generation == generation:
        for item in incoming.sessions:
            key = item.session_id, item.turn_count
            durations[key] = max(durations.get(key, 0), item.milliseconds)
        for event in incoming.words:
            date = _iso(event.date)
            words[date, event.word, event.action] = dict(event.model_dump(), date=date)

    plans = {
        s["session_id"]: (s.get("plan") or {}).get("focus")
        async for s in database["conversation_sessions"].find(
            {"user_id": uid}, {"session_id": 1, "plan.focus": 1}
        )
    }
    # Preserve guided credit on older installations without session metadata.
    for saved in state.get("records", []):
        if saved.get("focus"):
            plans.setdefault(saved["session_id"], saved["focus"])
    if generation == incoming.generation == 0:
        for cached in incoming.legacy:
            if cached.focus:
                plans.setdefault(cached.session_id, cached.focus)
    records = {}
    # Recover completed legacy sessions and interrupted client saves, even beyond
    # the dashboard history limit. Never trigger AI evaluation during login.
    cursor = (
        database["conversation_messages"]
        .find(
            {"user_id": uid, "role": "user", "scorecard": {"$type": "object"}},
            {"session_id": 1, "scorecard": 1, "created_at": 1, "scenario": 1},
        )
        .sort([("created_at", -1), ("_id", -1)])
    )
    async for row in cursor:
        sid = row["session_id"]
        if sid in records:
            continue
        turns = row["scorecard"]["turn_count"]
        duration = max(times.get(sid, 0), durations.get((sid, turns), 0))
        records[sid] = _record(row, plans.get(sid), duration)
    # Share the attempt ID returned by evaluation with Flutter. This also
    # restores a completed recording when the app closed before its local save.
    for mode in ("reading", "scenario"):
        async for row in database[f"{mode}_attempts"].find({"user_id": uid}, {}):
            sid = f"{mode}_{row['_id']}"
            duration = max(times.get(sid, 0), durations.get((sid, 1), 0))
            records[sid] = _attempt_record(mode, row, sid, duration)
    # Some older clients only have a local scorecard. Import it once, never
    # replacing a server scorecard or allowing a deleted generation to return.
    for saved in state.get("records", []):
        records.setdefault(saved["session_id"], saved)
    if generation == incoming.generation == 0:
        for cached in incoming.legacy:
            records.setdefault(
                cached.session_id,
                dict(cached.model_dump(), last_active_at=_iso(cached.last_active_at)),
            )
    history = sorted(records.values(), key=lambda r: r["last_active_at"], reverse=True)
    events = sorted(words.values(), key=lambda w: w["date"], reverse=True)
    return {
        "records": history,
        "words": events,
        "xp": _xp(history, events, incoming.offset_minutes),
    }


async def sync_progress(uid: str, incoming: ProgressSync) -> dict:
    database = db.mongo_database
    if database is None:
        raise TurnProcessingError("Progress storage unavailable.", 503)
    try:
        users = database["users"]
        for _ in range(5):
            user = await users.find_one({"_id": uid})
            if user and user.get("clearing"):
                # Resume an interrupted, previously requested practice deletion.
                from app.services.session_summary import delete_practice_data

                await delete_practice_data(uid)
                continue
            if not user:
                raise TurnProcessingError("Profile unavailable. Retry sign-in.", 409)
            progress = await _merge(database, uid, user, incoming)
            prefs = user.get("preferences")
            if incoming.preferences and (incoming.edit_preferences or not prefs):
                prefs = incoming.preferences.model_dump()
            settings = None
            if incoming.profile_settings:
                # The profile API owns extended settings. Seed it once from a
                # legacy profile and never overwrite another device on login.
                seed = incoming.profile_settings.model_dump()
                seed["display_name"] = user["name"]
                if prefs:
                    seed.update(
                        preferred_scenario=prefs["scenario"],
                        daily_goal_minutes=prefs["minutes"],
                    )
                update = "$set" if incoming.edit_preferences else "$setOnInsert"
                saved = await database[PROFILE_COLLECTION].find_one_and_update(
                    {"user_id": uid},
                    {update: seed},
                    upsert=True,
                    return_document=ReturnDocument.AFTER,
                )
                settings = ProfileSettings.model_validate(
                    {
                        key: saved[key]
                        for key in ProfileSettings.model_fields
                        if key in saved
                    }
                )
                prefs = {
                    "scenario": settings.preferred_scenario,
                    "minutes": settings.daily_goal_minutes,
                }
            changes = {"progress": progress}
            if prefs:
                changes["preferences"] = prefs
            # A concurrent device may have saved a new event since our read.
            result = await users.update_one(
                {
                    "_id": uid,
                    "revision": user.get("revision"),
                    "clearing": {"$ne": True},
                },
                {"$set": changes, "$inc": {"revision": 1}},
            )
            if result.matched_count:
                return {
                    "uid": uid,
                    "generation": user.get("generation", 0),
                    "preferences": prefs,
                    "profile_settings": settings.model_dump() if settings else None,
                    **progress,
                }
        raise TurnProcessingError("Progress changed concurrently. Retry.", 409)
    except PyMongoError as exc:
        raise TurnProcessingError("Progress storage unavailable. Retry.", 503) from exc
