from fastapi.testclient import TestClient

import app.api.dependencies as dependencies_module
import app.main as main_module
import app.services.session_summary as session_summary
from app.schemas.grammar_coach import GrammarCoachResult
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
                    "latest": "row",
                    "scorecard": captured_request.get("cached"),
                    "average_wpm": 123.45,
                    "total_filler_words": 4,
                    "total_long_pauses": 2,
                    "total_words": 20,
                    "turn_count": 3,
                    "transcripts": ["I finished project.", "I am happy."],
                }
            ]

    class FakeCollection:
        async def update_one(self, query, update):
            assert query == {"user_id": "user-123", "session_id": "session-123", "_id": "row"}
            assert "cached" not in captured_request
            captured_request["cached"] = update["$set"]["scorecard"]

        def aggregate(self, pipeline):
            captured_pipeline.extend(pipeline)
            return FakeCursor()

    class FakeDatabase:
        def __getitem__(self, collection_name):
            return FakeCollection()

    async def get_current_user() -> dict[str, str]:
        return {"uid": "user-123"}

    async def coach_session_transcripts(transcripts):
        assert transcripts == ["I finished project.", "I am happy."]
        return GrammarCoachResult(
            grammar_upgrades=[
                {
                    "original": "I finished project.",
                    "improved": "I finished the project.",
                    "reason": "Use an article before a singular countable noun.",
                }
            ],
            coaching_tips=[
                "Keep practicing natural article use.",
                "Your clear ideas are a strong base.",
            ],
        )

    async def mongo_connects() -> bool:
        return True

    async def mongo_closes() -> None:
        return None

    monkeypatch.setattr(session_summary.db, "mongo_database", FakeDatabase())
    monkeypatch.setattr(
        session_summary,
        "coach_session_transcripts",
        coach_session_transcripts,
    )
    monkeypatch.setitem(
        app.dependency_overrides,
        dependencies_module.get_current_user,
        get_current_user,
    )
    monkeypatch.setattr(main_module, "connect_mongodb", mongo_connects)
    monkeypatch.setattr(main_module, "close_mongodb", mongo_closes)

    with TestClient(app) as client:
        response = client.get("/api/v1/sessions/session-123/summary")
        assert client.get("/api/v1/sessions/session-123/summary").json() == response.json()

    assert response.status_code == 200
    assert response.json() == {
        "session_id": "session-123",
        "average_wpm": 123.45,
        "fluency_score": 70,
        "total_words": 20,
        "filler_rate": 20,
        "filler_words": {},
        "repetitions": {},
        "openings": {"i finished": 1, "i am": 1},
        "total_filler_words": 4,
        "total_long_pauses": 2,
        "turn_count": 3,
        "grammar_upgrades": [
            {
                "original": "I finished project.",
                "improved": "I finished the project.",
                "reason": "Use an article before a singular countable noun.",
            }
        ],
        "coaching_tips": [
            "Keep practicing natural article use.",
            "Your clear ideas are a strong base.",
        ],
    }
    assert captured_pipeline[0]["$match"] == {
        "user_id": "user-123",
        "session_id": "session-123",
        "role": "user",
    }
