import asyncio
from datetime import datetime, timezone

import pytest
from fastapi.testclient import TestClient

import app.api.dependencies as dependencies
from app.main import app
from app.schemas.profile import ProfileSettings
from app.services import dashboard_stats, profiles


class _Cursor:
    def __init__(self, rows):
        self.rows = rows

    async def to_list(self, length):
        return self.rows[:length]


class _Collection:
    def __init__(self, rows=None):
        self.rows = rows or []
        self.saved = None

    async def find_one(self, query):
        return next(
            (row for row in self.rows if row.get("user_id") == query["user_id"]),
            None,
        )

    async def update_one(self, query, update, upsert):
        assert query["user_id"] == "user-1"
        assert upsert is True
        self.saved = update["$set"]

    def find(self, query):
        return _Cursor(
            [row for row in self.rows if row.get("user_id") == query["user_id"]]
        )


class _Database:
    def __init__(self, collections):
        self.collections = collections

    def __getitem__(self, name):
        return self.collections.setdefault(name, _Collection())


def test_profile_round_trip_and_validation(monkeypatch):
    collection = _Collection()
    database = _Database({"user_profiles": collection})
    monkeypatch.setattr(profiles.db, "mongo_database", database)

    saved = asyncio.run(
        profiles.save_profile(
            "user-1",
            ProfileSettings(
                display_name="Asha",
                avatar_color="teal",
                daily_goal_minutes=15,
                preferred_scenario="hr_screening",
                native_language="Hindi",
                reading_speed=1.25,
                audio_hints=False,
            ),
        )
    )
    assert saved.display_name == "Asha"
    assert collection.saved["daily_goal_minutes"] == 15
    assert collection.saved["reading_speed"] == 1.25

    with pytest.raises(ValueError):
        ProfileSettings(daily_goal_minutes=7)


def test_dashboard_aggregates_modes_goal_and_recent_activity(monkeypatch):
    now = datetime(2026, 1, 3, 8, tzinfo=timezone.utc)
    at = datetime(2026, 1, 3, 7, tzinfo=timezone.utc)
    profile_collection = _Collection(
        [
            {
                "user_id": "user-1",
                **ProfileSettings(daily_goal_minutes=10).model_dump(),
            }
        ]
    )
    database = _Database(
        {
            "user_profiles": profile_collection,
            "conversation_messages": _Collection(
                [
                    {
                        "user_id": "user-1",
                        "session_id": "chat-1",
                        "role": "user",
                        "scenario": "casual_chat",
                        "created_at": at,
                        "transcript_word_count": 40,
                        "fluency": {
                            "wpm": 120,
                            "filler_count": 1,
                            "long_pauses": [],
                        },
                    }
                ]
            ),
            "scenario_attempts": _Collection(
                [
                    {
                        "user_id": "user-1",
                        "title": "A weekend trip",
                        "score": 80,
                        "wpm": 130,
                        "filler_count": 2,
                        "duration_seconds": 60,
                        "created_at": at.replace(minute=30),
                    }
                ]
            ),
            "reading_attempts": _Collection(
                [
                    {
                        "user_id": "user-1",
                        "title": "Reading practice",
                        "accuracy_percent": 90,
                        "wpm": 100,
                        "duration_seconds": 30,
                        "created_at": at.replace(minute=45),
                    }
                ]
            ),
        }
    )
    monkeypatch.setattr(dashboard_stats.db, "mongo_database", database)

    result = asyncio.run(dashboard_stats.get_dashboard_stats("user-1", now))

    assert result.summary.total_sessions == 3
    assert result.summary.current_streak == 1
    assert result.daily_goal.completed_minutes == 1.83
    assert result.daily_goal.target_minutes == 10
    assert [item.sessions for item in result.mode_breakdown] == [1, 1, 1]
    assert result.trends[-1].reading_accuracy == 90
    assert result.recent_activity[0].title == "Reading practice"


def test_profile_endpoint_is_user_scoped(monkeypatch):
    collection = _Collection()
    monkeypatch.setattr(
        profiles.db,
        "mongo_database",
        _Database({"user_profiles": collection}),
    )

    async def user():
        return {"uid": "user-1"}

    monkeypatch.setitem(app.dependency_overrides, dependencies.get_current_user, user)
    try:
        client = TestClient(app)
        assert client.get("/api/v1/profile").status_code == 200
        response = client.put(
            "/api/v1/profile",
            json={
                "display_name": "Asha",
                "avatar_color": "sky",
                "daily_goal_minutes": 5,
                "preferred_scenario": "casual_chat",
                "streak_enabled": True,
                "timezone": "Asia/Kolkata",
                "native_language": "English",
                "reading_speed": 1,
                "audio_hints": True,
            },
        )
    finally:
        app.dependency_overrides.pop(dependencies.get_current_user, None)

    assert response.status_code == 200
    assert response.json()["display_name"] == "Asha"
