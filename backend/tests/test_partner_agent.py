import asyncio
from types import SimpleNamespace

import app.services.partner_agent as partner_agent
from app.schemas.turn import FluencyMetrics


def test_guided_reply_keeps_one_generated_topic_question():
    assert partner_agent._guided_question(
        "Hi there! How are you feeling?  \nWhich topic did you choose?"
    ) == "Hi there! Which topic did you choose?"
    assert partner_agent._guided_question("Ready? What did you build?") == "What did you build?"
    assert partner_agent._guided_question("Welcome. What did you build?") == "Welcome. What did you build?"


def test_partner_agent_uses_configured_model_and_strips_groq_key(monkeypatch) -> None:
    captured_request: dict[str, object] = {}
    saved_messages: list[dict[str, object]] = []

    class FakeCursor:
        def sort(self, sort_order):
            return self

        def limit(self, count):
            return self

        async def to_list(self, length):
            return []

    class FakeCollection:
        def find(self, query):
            return FakeCursor()

        async def insert_many(self, messages):
            saved_messages.extend(messages)

    class FakeDatabase:
        def __getitem__(self, collection_name):
            return FakeCollection()

    class FakeResponse:
        def raise_for_status(self):
            return None

        def json(self):
            return {
                "choices": [
                    {"message": {"content": "That is great. What did you learn?"}}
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

    monkeypatch.setattr(
        partner_agent,
        "get_settings",
        lambda: SimpleNamespace(
            groq_api_key=" test-key \n",
            groq_chat_model="openai/gpt-oss-120b",
        ),
    )
    monkeypatch.setattr(partner_agent.db, "mongo_database", FakeDatabase())
    monkeypatch.setattr(partner_agent.httpx, "AsyncClient", FakeHttpClient)
    fluency = FluencyMetrics(
        wpm=120,
        pace_label="natural",
        filler_count=0,
        filler_words={},
        long_pauses=[],
    )

    reply = asyncio.run(
        partner_agent.generate_partner_reply(
            "user-1",
            "session-1",
            "I finished my project.",
            "casual_chat",
            fluency,
        )
    )

    assert reply == "That is great. What did you learn?"
    assert captured_request["headers"] == {"Authorization": "Bearer test-key"}
    assert captured_request["json"]["model"] == "openai/gpt-oss-120b"
    assert len(saved_messages) == 2
    assert saved_messages[0]["fluency"]["wpm"] == 120
    assert saved_messages[0]["scenario"] == "casual_chat"
    assert saved_messages[0]["transcript_word_count"] == 4
