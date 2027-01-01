import asyncio
from datetime import UTC, datetime
from types import SimpleNamespace

import pytest
from pydantic import ValidationError

from app.services import progress
from app.services.progress import ProgressSync, sync_progress

NOW = datetime(2026, 12, 4, tzinfo=UTC)
OWNER = "test-owner"


class Rows(list):
    def sort(self, order):
        return self

    async def __aiter__(self):
        for row in self:
            yield row

    def find(self, query, projection):
        assert query["user_id"] == OWNER
        return self


class Users:
    def __init__(self):
        self.doc = {"_id": OWNER}
        self.conflict = False

    async def find_one(self, query):
        assert query == {"_id": OWNER}
        return dict(self.doc)

    async def update_one(self, query, changes):
        assert query["_id"] == OWNER
        assert query["revision"] == self.doc.get("revision")
        if self.conflict:
            self.conflict = False
            self.doc.update(
                revision=1,
                progress={
                    "words": [
                        {"word": "other", "date": NOW.isoformat(), "action": "Recorded"}
                    ]
                },
            )
            return SimpleNamespace(matched_count=0)
        self.doc.update(changes["$set"])
        self.doc["revision"] = self.doc.get("revision", 0) + 1
        return SimpleNamespace(matched_count=1)


@pytest.fixture
def database(monkeypatch):
    data = {
        "users": Users(),
        "conversation_messages": Rows(),
        "conversation_sessions": Rows(),
        "reading_attempts": Rows(),
        "scenario_attempts": Rows(),
    }
    monkeypatch.setattr(progress.db, "mongo_database", data)
    return data


def merge(**kwargs):
    return asyncio.run(sync_progress(OWNER, ProgressSync(**kwargs)))


def test_restores_server_scorecard_and_never_counts_twice(database):
    database["conversation_sessions"].append(
        {"session_id": "s", "plan": {"focus": "grammar"}}
    )
    row = {
        "session_id": "s",
        "created_at": NOW,
        "scorecard": {
            "turn_count": 2,
            "average_wpm": 102,
            "fluency_score": 82,
            "coaching_tips": ["a", "b"],
            "total_long_pauses": 0,
            "grammar_upgrades": [{"original": "I go yesterday"}],
            "total_words": 30,
        },
    }
    database["conversation_messages"].extend([row, row])
    assert merge()["xp"] == 15
    result = merge(
        sessions=[{"session_id": "s", "turn_count": 2, "milliseconds": 9000}]
    )
    assert merge() == result
    assert result["records"][0]["metrics"]["grammar"] == ["I go yesterday"]
    assert result["records"][0]["milliseconds"] == 9000
    assert len(result["records"]) == 1


def test_concurrent_sync_retries_merge_and_stale_cache_cannot_undo_delete(database):
    users = database["users"]
    users.conflict = True
    event = {"word": "sample", "date": NOW, "action": "Recorded"}
    assert merge(words=[event, event])["xp"] == 6
    assert merge(words=[event])["xp"] == 6
    users.doc.pop("progress")
    users.doc["generation"] = 1
    assert merge(words=[event])["xp"] == 0
    assert merge(generation=1, words=[event])["xp"] == 3


def test_rejects_caller_selected_uid_and_xp():
    with pytest.raises(ValidationError):
        ProgressSync(uid="another", xp=10)


def test_legacy_import_and_bonus(database):
    rows = [
        {
            "session_id": str(i),
            "milliseconds": 2000,
            "turn_count": 1,
            "scenario": "casual_chat",
            "fluency_score": 80,
            "last_active_at": NOW.replace(day=i),
            "average_wpm": 125,
            "metrics": {"words": 25, "rate": rate},
        }
        for i, rate in [(1, 10), (2, 3)]
    ]
    assert merge(legacy=rows)["xp"] == 25
    assert merge(legacy=rows)["xp"] == 25
    assert merge()["records"][0]["session_id"] == "2"


def test_generation_retry_is_bounded_and_respects_rate_limits():
    import httpx

    from app.services.errors import (
        TurnProcessingError,
        provider_error,
        retry_generation,
    )

    async def exercise(delay, expected):
        calls = []

        async def request():
            calls.append(1)
            response = httpx.Response(
                429,
                headers={"Retry-After": delay},
                request=httpx.Request("POST", "https://example.org"),
            )
            try:
                response.raise_for_status()
            except httpx.HTTPStatusError as exc:
                raise provider_error(exc, "failed") from exc

        with pytest.raises(TurnProcessingError) as caught:
            await retry_generation(request)
        assert caught.value.status_code == 429
        assert len(calls) == expected

    asyncio.run(exercise("0", 2))
    asyncio.run(exercise("60", 1))


def test_attempts_restore_across_devices_once_with_mode_specific_metrics(database):
    database["reading_attempts"].append(
        {
            "_id": "r",
            "accuracy_percent": 87.5,
            "missed_words": 1,
            "total_words": 8,
            "created_at": NOW,
            "duration_seconds": 7,
        }
    )
    database["scenario_attempts"].append(
        {
            "_id": "s",
            "prompt_id": "trip",
            "created_at": NOW.replace(hour=1),
            "score": 90,
            "total_words": 10,
            "filler_count": 1,
            "feedback": ["Describe the setting"],
            "relevance": 95,
        }
    )
    data = merge(
        sessions=[{"session_id": "scenario_s", "turn_count": 1, "milliseconds": 8000}]
    )
    assert data == merge()
    assert data["xp"] == 20
    scenario, reading = data["records"]
    assert scenario["mode"] == "scenario"
    assert scenario["tips"] == ["Describe the setting"]
    assert scenario["metrics"]["rate"] == 10
    assert scenario["milliseconds"] == 8000
    assert reading["mode"] == "reading"
    assert reading["fluency_score"] == 88
    assert reading["metrics"]["accuracy_percent"] == 87.5


def test_profile_settings_are_seeded_once_and_restored_on_fresh_login(database):
    class Profiles:
        saved = None

        async def find_one_and_update(self, query, update, **kwargs):
            assert query == {"user_id": OWNER}
            if "$set" in update:
                self.saved = update["$set"]
            elif not self.saved:
                self.saved = update["$setOnInsert"]
            return self.saved

    database["user_profiles"] = Profiles()
    database["users"].doc.update(
        name="Test", preferences={"scenario": "college_viva", "minutes": 15}
    )
    result = merge(profile_settings={"native_language": "Hindi"})
    assert result["profile_settings"]["daily_goal_minutes"] == 15
    changed = merge(
        profile_settings={
            "avatar_color": "navy",
            "reading_speed": 1.25,
            "streak_enabled": False,
            "audio_hints": False,
        },
        preferences={"scenario": "office_standup", "minutes": 20},
        edit_preferences=True,
    )
    fresh = merge(
        profile_settings={}, preferences={"scenario": "casual_chat", "minutes": 5}
    )
    assert fresh == changed
    assert fresh["profile_settings"]["reading_speed"] == 1.25
    assert fresh["profile_settings"]["avatar_color"] == "navy"
    assert fresh["preferences"]["minutes"] == 20
