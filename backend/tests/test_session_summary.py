import json

from fastapi.testclient import TestClient

import app.api.dependencies as dependencies_module
import app.main as main_module
import app.services.session_summary as session_summary
from app.main import app


def test_session_summary_aggregates_user_turns_and_returns_two_tips(
    monkeypatch,
) -> None:
    captured_pipeline = []
    captured_request = {}

    class FakeCursor:
        async def to_list(self, length):
            return [
                {
                    "average_wpm": 123.45,
                    "total_filler_words": 4,
                    "total_long_pauses": 2,
                    "turn_count": 3,
                }
            ]

    class FakeCollection:
        def aggregate(self, pipeline):
            captured_pipeline.extend(pipeline)
            return FakeCursor()

    class FakeDatabase:
        def __getitem__(self, collection_name):
            return FakeCollection()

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
                                    "tips": [
                                        "Pause briefly between ideas.",
                                        "Keep practicing at your steady pace.",
                                    ]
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
            captured_request["headers"] = headers
            captured_request["json"] = json
            return FakeResponse()

    async def get_current_user() -> dict[str, str]:
        return {"uid": "user-123"}

    async def mongo_connects() -> bool:
        return True

    async def mongo_closes() -> None:
        return None

    monkeypatch.setattr(session_summary.db, "mongo_database", FakeDatabase())
    monkeypatch.setattr(
        session_summary,
        "get_settings",
        lambda: type(
            "Settings",
            (),
            {
                "groq_api_key": " key ",
                "groq_chat_model": "openai/gpt-oss-20b",
            },
        )(),
    )
    monkeypatch.setattr(session_summary.httpx, "AsyncClient", FakeHttpClient)
    monkeypatch.setitem(
        app.dependency_overrides,
        dependencies_module.get_current_user,
        get_current_user,
    )
    monkeypatch.setattr(main_module, "connect_mongodb", mongo_connects)
    monkeypatch.setattr(main_module, "close_mongodb", mongo_closes)

    with TestClient(app) as client:
        response = client.get("/api/v1/sessions/session-123/summary")

    assert response.status_code == 200
    assert response.json() == {
        "session_id": "session-123",
        "average_wpm": 123.45,
        "total_filler_words": 4,
        "total_long_pauses": 2,
        "turn_count": 3,
        "coaching_tips": [
            "Pause briefly between ideas.",
            "Keep practicing at your steady pace.",
        ],
    }
    assert captured_pipeline[0]["$match"] == {
        "user_id": "user-123",
        "session_id": "session-123",
        "role": "user",
        "fluency": {"$exists": True},
    }
    assert captured_request["headers"]["Authorization"] == "Bearer key"
    assert captured_request["json"]["model"] == "openai/gpt-oss-20b"
