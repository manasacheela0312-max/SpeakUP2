import asyncio
import json
from datetime import datetime, timezone
from types import SimpleNamespace

from fastapi.testclient import TestClient

import app.api.dependencies as dependencies_module
import app.main as main_module
import app.services.grammar_coach as grammar_coach
import app.services.session_history as session_history
from app.main import app
from app.schemas.grammar_coach import GrammarCoachResult
from app.services.fluency import compute_fluency_score


def test_compute_fluency_score_penalizes_pace_fillers_and_pauses() -> None:
    assert compute_fluency_score(125, 0, 0, 100) == 100
    assert compute_fluency_score(50, 20, 2, 100) == 48
    assert compute_fluency_score(50, 40, 4, 200) == 48
    assert compute_fluency_score(125, 0, 0, 0) == 0


def test_grammar_coach_parses_upgrades_and_coaching_tips(monkeypatch) -> None:
    captured_request = {}

    class FakeResponse:
        def raise_for_status(self):
            return None

        def json(self):
            return {
                "choices": [
                    {
                        "message": {
                            "content": json.dumps(
                                {
                                    "grammar_upgrades": [
                                        {
                                            "original": "I went to college yesterday.",
                                            "improved": "I went to the college yesterday.",
                                            "reason": (
                                                "Use an article when referring to a "
                                                "specific college."
                                            ),
                                        }
                                    ],
                                    "coaching_tips": [
                                        "Keep your past-tense verbs consistent.",
                                        "Your meaning is already clear.",
                                    ],
                                }
                            )
                        }
                    }
                ]
            }

    class FakeHttpClient:
        def __init__(self, timeout):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return None

        async def post(self, url, *, headers, json):
            captured_request["json"] = json
            return FakeResponse()

    monkeypatch.setattr(
        grammar_coach,
        "get_settings",
        lambda: SimpleNamespace(
            groq_api_key="test-key",
            groq_chat_model="openai/gpt-oss-20b",
        ),
    )
    monkeypatch.setattr(grammar_coach.httpx, "AsyncClient", FakeHttpClient)

    result = asyncio.run(
        grammar_coach.coach_session_transcripts(
            ["I went to college yesterday."]
        )
    )

    assert isinstance(result, GrammarCoachResult)
    assert result.grammar_upgrades[0].original == "I went to college yesterday."
    assert len(result.coaching_tips) == 2
    assert captured_request["json"]["response_format"] == {"type": "json_object"}
    assert captured_request["json"]["model"] == "openai/gpt-oss-20b"


def test_grammar_coach_allows_no_upgrades(monkeypatch) -> None:
    class FakeResponse:
        def raise_for_status(self):
            return None

        def json(self):
            return {
                "choices": [
                    {
                        "message": {
                            "content": json.dumps(
                                {
                                    "grammar_upgrades": [],
                                    "coaching_tips": [
                                        "Keep practicing regularly.",
                                        "Your phrasing sounds natural.",
                                    ],
                                }
                            )
                        }
                    }
                ]
            }

    class FakeHttpClient:
        def __init__(self, timeout):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return None

        async def post(self, *args, **kwargs):
            return FakeResponse()

    monkeypatch.setattr(
        grammar_coach,
        "get_settings",
        lambda: SimpleNamespace(groq_api_key="test-key", groq_chat_model="test"),
    )
    monkeypatch.setattr(grammar_coach.httpx, "AsyncClient", FakeHttpClient)

    result = asyncio.run(grammar_coach.coach_session_transcripts(["Sounds natural."]))

    assert result.grammar_upgrades == []


def test_get_sessions_returns_authenticated_users_recent_sessions(monkeypatch) -> None:
    captured_pipeline = []
    newest_activity = datetime(2026, 12, 12, tzinfo=timezone.utc)

    class FakeCursor:
        async def to_list(self, length):
            assert length == 20
            return [
                {
                    "_id": "session-new",
                    "scenario": "hr_screening",
                    "turn_count": 3,
                    "average_wpm": 130,
                    "total_filler_words": 2,
                    "total_long_pauses": 1,
                    "total_words": 20,
                    "last_active_at": newest_activity,
                },
                {
                    "_id": "session-old",
                    "scenario": "casual_chat",
                    "turn_count": 1,
                    "average_wpm": 0,
                    "total_filler_words": 0,
                    "total_long_pauses": 0,
                    "total_words": 0,
                    "last_active_at": datetime(2026, 12, 11, tzinfo=timezone.utc),
                },
            ]

    class EmptySessionCursor:
        def sort(self, field, direction):
            assert field == "last_active_at" and direction == -1
            return self

        def limit(self, count):
            assert count == 20
            return self

        async def to_list(self, length):
            assert length == 20
            return []

    class FakeCollection:
        def aggregate(self, pipeline):
            captured_pipeline.extend(pipeline)
            return FakeCursor()

        def find(self, query):
            assert query == {"user_id": "user-456"}
            return EmptySessionCursor()

    class FakeDatabase:
        def __getitem__(self, collection_name):
            return FakeCollection()

    async def get_current_user() -> dict[str, str]:
        return {"uid": "user-456"}

    async def mongo_connects() -> bool:
        return True

    async def mongo_closes() -> None:
        return None

    monkeypatch.setattr(session_history.db, "mongo_database", FakeDatabase())
    monkeypatch.setitem(
        app.dependency_overrides,
        dependencies_module.get_current_user,
        get_current_user,
    )
    monkeypatch.setattr(main_module, "connect_mongodb", mongo_connects)
    monkeypatch.setattr(main_module, "close_mongodb", mongo_closes)

    with TestClient(app) as client:
        response = client.get("/api/v1/sessions")

    assert response.status_code == 200
    sessions = response.json()
    assert [session["session_id"] for session in sessions] == [
        "session-new",
        "session-old",
    ]
    assert sessions[0]["scenario"] == "hr_screening"
    assert sessions[0]["turn_count"] == 3
    assert sessions[0]["average_wpm"] == 130
    assert sessions[0]["fluency_score"] == 85
    assert sessions[0]["last_active_at"] == "2026-12-12T00:00:00Z"
    assert captured_pipeline[0]["$match"] == {
        "user_id": "user-456",
        "role": "user",
    }
    assert captured_pipeline[-1] == {"$limit": 20}
