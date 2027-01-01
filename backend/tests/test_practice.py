import asyncio
import json as jsonlib
from types import SimpleNamespace

import pytest
from fastapi import Request
from fastapi.testclient import TestClient

from app.api import dependencies
from app.api.routes import turn
from app.main import app
from app.schemas.grammar_coach import GrammarCoachResult
from app.schemas.practice import GuidedStart
from app.schemas.turn import WordTiming
from app.services import partner_agent, session_summary
from app.services.disfluency import fillers, patterns
from app.services.errors import TurnProcessingError
from app.services.fluency import compute_fluency_score
from tests.test_turn import _wav_audio


def test_context_and_restarts():
    assert fillers("I think, how to say, I think we can.") == {"how to say": 1}
    assert not fillers("Do you know what I actually like? I like music.")
    assert fillers("I think, like, I think we should actually improve.") == {"like": 1}
    assert fillers("Ermmm, ummm...") == {"ermmm": 1, "ummm": 1}
    repeats, openings = patterns([
        "I think, like, I think we should go. I think we can.",
        "We should we should try. The the trip was very very good.",
        "Try this, if possible, try this again.",
    ])
    assert repeats == {"I think": 1, "We should": 1, "The": 1, "Try this": 1}
    assert openings["i think"] == 2
    assert compute_fluency_score(120, 2, 1, 50, 2) == 90
    assert compute_fluency_score(120, 4, 2, 100, 4) == 90


@pytest.fixture
def client(monkeypatch):
    async def user():
        return {"uid": "owner"}

    async def quota(uid):
        assert uid == "owner"

    async def speech(text):
        return "YXVkaW8="

    monkeypatch.setitem(app.dependency_overrides, dependencies.get_current_user, user)
    monkeypatch.setattr(turn, "consume_turn_quota", quota)
    monkeypatch.setattr(turn, "synthesize_speech", speech)
    return TestClient(app)


def test_word_audio_has_no_accuracy(client):
    for invalid in ("", "two words", "1", "a" * 65):
        assert client.post("/api/v1/pronunciation", json={"word": invalid}).status_code == 422
    response = client.post("/api/v1/pronunciation", json={"word": "don't"})
    assert response.json() == {"audio_base64": "YXVkaW8="}


def test_guided_opening_and_followup(monkeypatch, client):
    saved, prompts, saved_sessions = [], [], []

    class History:
        async def update_many(self, query, changes):
            assert query["user_id"] == "owner"
            saved[1].update(changes["$set"])

        def aggregate(self, pipeline):
            assert pipeline[0]["$match"] == {"user_id":"owner", "session_id":"s", "role":"user"}
            class Summary:
                async def to_list(self, length):
                    return [{"latest": "row", "total_words": 1, "average_wpm": 120,
                             "turn_count": 1, "transcripts": [saved[1]["content"]],
                             "analysis": [saved[1]["patterns"]]}]
            return Summary()

        async def update_one(self, query, changes):
            assert query["user_id"] == "owner"
            saved[1].update(changes["$set"])

        def find(self, query):
            assert query == {"user_id": "owner", "session_id": "s"}
            return self

        def sort(self, *_):
            return self

        def limit(self, *_):
            return self

        async def to_list(self, length):
            return saved[::-1]

        async def insert_many(self, rows):
            saved.extend(rows)

    class Chat:
        def __init__(self, timeout):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            pass

        async def post(self, url, headers, json):
            if "response_format" in json:
                review = jsonlib.dumps({"verdict": "neutral", "evidence": []})
                return SimpleNamespace(raise_for_status=lambda: None, json=lambda: {
                    "choices": [{"message": {"content": review}}]
                })
            prompts.append(json["messages"])
            question = "What are you studying?" if not saved else "Why did you choose art?"
            return SimpleNamespace(raise_for_status=lambda: None, json=lambda: {
                "choices": [{"message": {"content": question}}]
            })

    class Sessions:
        async def update_one(self, query, changes, *, upsert):
            saved_sessions.append({**query, **changes["$setOnInsert"], **changes["$set"]})
            assert upsert is True

    monkeypatch.setattr(partner_agent.db, "mongo_database", {
        "conversation_messages": History(),
        "conversation_sessions": Sessions(),
    })
    monkeypatch.setattr(partner_agent, "get_settings", lambda: SimpleNamespace(
        groq_api_key="fixture", groq_chat_model="fixture"))
    monkeypatch.setattr(partner_agent.httpx, "AsyncClient", Chat)
    plan = GuidedStart(session_id="s", scenario="college_viva", focus="fillers", level="foundation")
    for _ in range(2):
        response = client.post("/api/v1/conversations/start", json=plan.model_dump())
        assert response.json()["ai_reply_text"] == "What are you studying?"
    assert [r["role"] for r in saved] == ["assistant"]
    assert len(saved_sessions) == 1
    assert all(row["user_id"] == "owner" and row["session_id"] == "s" for row in saved_sessions)
    async def transcribe(*args):
        return "Art", [WordTiming(word="Art", start=0, end=0.5)]

    async def feedback(transcripts):
        assert transcripts == ["Art"]
        return GrammarCoachResult(grammar_upgrades=[], coaching_tips=["One", "Two"])

    monkeypatch.setattr(turn, "transcribe_audio", transcribe)
    monkeypatch.setattr(session_summary, "coach_session_transcripts", feedback)
    response = client.post("/api/v1/turn", data={"session_id": "s", "scenario": "college_viva"},
                           files={"audio": ("answer.wav", _wav_audio(1), "audio/wav")})
    assert response.status_code == 200
    assert response.json()["ai_reply_text"] == "Why did you choose art?"
    assert "Art" in prompts[1][-1]["content"]
    result = client.get("/api/v1/sessions/s/summary")
    assert result.status_code == 200
    assert result.json()["turn_count"] == 1
    assert [r["role"] for r in saved] == ["assistant", "user", "assistant"]
    assert "uninterrupted" in prompts[1][0]["content"]
    assert "foundation" in prompts[1][0]["content"]
    assert [m["role"] for m in prompts[1]] == ["system", "user"]
    assert saved[0]["content"] not in prompts[1][1]["content"]
    assert jsonlib.loads(prompts[1][1]["content"])["latest_speech"] == "Art"


def test_development_profiles_are_distinct(monkeypatch):
    monkeypatch.setattr(dependencies, "get_settings", lambda: SimpleNamespace(
        app_env="development", dev_bypass_auth=True))
    def identity(letter):
        request = Request({"type": "http", "headers": [
            (b"x-development-profile", letter * 22 + b"==")]})
        return asyncio.run(dependencies.get_current_user(request, None))["uid"]
    assert identity(b"a") != identity(b"b")



def test_delete_only_owner(client, monkeypatch):
    class Messages:
        async def delete_many(self, query):
            assert query == {"user_id": "owner"}

    class Users:
        async def update_one(self, query, update):
            assert query == {"_id": "owner"}

    monkeypatch.setattr(partner_agent.db, "mongo_database", {
        **{name: Messages() for name in session_summary.PRACTICE_COLLECTIONS}, "users": Users()
    })
    assert client.delete("/api/v1/user/data").status_code == 204


def test_background_patterns_are_scoped_and_match_legacy(monkeypatch):
    from app.services.disfluency import cache_patterns, session_patterns

    saved = []
    phrase = "I think I think we can."

    class Messages:
        async def update_many(self, query, changes):
            assert query == {"user_id": "owner", "session_id": "s",
                             "role": "user", "content": phrase}
            saved.append(changes["$set"]["patterns"])

    monkeypatch.setattr(partner_agent.db, "mongo_database", {"conversation_messages": Messages()})
    asyncio.run(cache_patterns("owner", "s", phrase))
    assert session_patterns([phrase, *saved]) == patterns([phrase, phrase])

def test_voice_outage_keeps_question_but_fails_word_request(client, monkeypatch):
    async def unavailable(text):
        raise TurnProcessingError("Speech unavailable", 502)

    async def opening(*args):
        return "What do you enjoy studying?"

    monkeypatch.setattr(turn, "synthesize_speech", unavailable)
    monkeypatch.setattr(turn, "generate_partner_reply", opening)
    result = client.post("/api/v1/conversations/start",
                         json={"session_id": "s", "scenario": "college_viva"})
    assert result.json() == {"ai_reply_text": "What do you enjoy studying?", "audio_base64": ""}
    assert client.post("/api/v1/pronunciation", json={"word": "hello"}).status_code == 502


def test_no_groq_key_is_actionable(client, monkeypatch):
    monkeypatch.setattr(partner_agent, "get_settings", lambda: SimpleNamespace(groq_api_key=None))
    response = client.post("/api/v1/conversations/start",
                           json={"session_id": "s", "scenario": "college_viva"})
    assert response.status_code == 503
    assert "GROQ_API_KEY" in response.json()["detail"]


def test_account_delete_requires_recent_firebase_login(client):
    assert client.delete("/api/v1/user/data?scope=account").status_code == 403
    assert client.delete("/api/v1/user/data?scope=invalid").status_code == 422


def test_partial_deletion_is_not_acknowledged_and_retry_clears_metadata(client, monkeypatch):
    from pymongo.errors import PyMongoError

    state = {"progress": {"xp": 10}}
    deleted = []

    class Users:
        async def update_one(self, query, update):
            assert query == {"_id": "owner"}
            state.update(update.get("$set", {}))
            for field in update.get("$unset", {}):
                state.pop(field, None)

    class Collection:
        def __init__(self, name):
            self.name = name

        async def delete_many(self, query):
            assert query == {"user_id": "owner"}
            if self.name == "sessions" and len(deleted) == 1:
                raise PyMongoError("temporary interruption")
            deleted.append(self.name)

    monkeypatch.setattr(partner_agent.db, "mongo_database", {
        "users": Users(), "conversation_messages": Collection("messages"),
        "conversation_sessions": Collection("sessions"),
        "reading_attempts": Collection("reading"),
        "scenario_attempts": Collection("scenario"),
    })
    assert client.delete("/api/v1/user/data").status_code == 503
    assert state == {"clearing": True}
    assert client.delete("/api/v1/user/data").status_code == 204
    assert state == {}
    assert deleted == ["messages", "messages", "sessions", "scenario", "reading"]


def test_unknown_scenario_is_rejected_before_ai_calls(client, monkeypatch):
    async def unexpected(*args):
        raise AssertionError("AI should not be contacted")

    monkeypatch.setattr(turn, "transcribe_audio", unexpected)
    monkeypatch.setattr(turn, "generate_partner_reply", unexpected)
    plan = {"session_id": "s", "scenario": "change_your_role"}
    assert client.post("/api/v1/conversations/start", json=plan).status_code == 422
    result = client.post("/api/v1/turn", data=plan,
                         files={"audio": ("answer.wav", _wav_audio(1), "audio/wav")})
    assert result.status_code == 422
