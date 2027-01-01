import asyncio
from datetime import datetime, timezone

import pytest

from app import db
import app.services.session_summary as session_summary
from app.schemas.session_summary import SessionSummaryResponse
from app.services.errors import TurnProcessingError
from app.services.session_history import get_user_session_detail
from app.services.session_history import list_user_sessions


def test_detail_reads_only_owner_messages_and_returns_cached_feedback(monkeypatch):
    now = datetime.now(timezone.utc)
    queries = {}
    stored = [
        {"role": "user", "content": "I built a small app.", "created_at": now,
         "scenario": "hr_screening"},
        {"role": "assistant", "content": "What did the app do?", "created_at": now},
    ]

    class Cursor:
        def sort(self, order):
            assert order == [("created_at", 1), ("_id", 1)]
            return self

        async def to_list(self, length):
            assert length is None
            return stored

    class Messages:
        def find(self, query):
            queries["messages"] = query
            return Cursor()

    class Sessions:
        async def find_one(self, query):
            queries["session"] = query
            return {"scenario": "hr_screening"}

    class Database:
        def __getitem__(self, collection):
            return {"conversation_sessions": Sessions(),
                    "conversation_messages": Messages()}[collection]

    async def summary(uid, session_id):
        assert uid == "owner-uid"
        assert session_id == "session-abc"
        return SessionSummaryResponse(
            session_id=session_id, average_wpm=120, fluency_score=90,
            total_filler_words=1, total_long_pauses=0, turn_count=1,
            grammar_upgrades=[], coaching_tips=["Keep going.", "Add detail."],
            filler_rate=5, filler_words={"um": 1}, repetitions={}, openings={},
            total_words=20,
        )

    monkeypatch.setattr(db, "mongo_database", Database())
    monkeypatch.setattr(session_summary, "summarize_session", summary)
    result = asyncio.run(get_user_session_detail("owner-uid", "session-abc"))

    assert queries["session"] == {"user_id": "owner-uid", "session_id": "session-abc"}
    assert queries["messages"] == {"user_id": "owner-uid", "session_id": "session-abc"}
    assert [message.role for message in result.messages] == ["user", "assistant"]
    assert result.summary.fluency_score == 90
    assert result.summary.coaching_tips == ["Keep going.", "Add detail."]


def test_detail_returns_404_when_session_belongs_to_another_user(monkeypatch):
    class Cursor:
        def sort(self, order):
            return self

        async def to_list(self, length):
            return []

    class Messages:
        def find(self, query):
            assert query["user_id"] == "requesting-user"
            return Cursor()

    class Sessions:
        async def find_one(self, query):
            assert query["user_id"] == "requesting-user"
            return None

    class Database:
        def __getitem__(self, collection):
            return {"conversation_sessions": Sessions(),
                    "conversation_messages": Messages()}[collection]

    monkeypatch.setattr(db, "mongo_database", Database())
    with pytest.raises(TurnProcessingError) as error:
        asyncio.run(get_user_session_detail("requesting-user", "other-users-session"))
    assert error.value.status_code == 404


def test_session_list_includes_saved_session_before_first_user_turn(monkeypatch):
    created = datetime.now(timezone.utc)

    class MessageCursor:
        async def to_list(self, length):
            return []

    class SessionCursor:
        def sort(self, field, direction):
            assert field == "last_active_at" and direction == -1
            return self

        def limit(self, count):
            return self

        async def to_list(self, length):
            return [{"session_id": "opened-session", "scenario": "college_viva",
                     "created_at": created, "last_active_at": created}]

    class Messages:
        def aggregate(self, pipeline):
            return MessageCursor()

    class Sessions:
        def find(self, query):
            assert query == {"user_id": "uid-1"}
            return SessionCursor()

    class Database:
        def __getitem__(self, collection):
            return {"conversation_messages": Messages(),
                    "conversation_sessions": Sessions()}[collection]

    monkeypatch.setattr(db, "mongo_database", Database())
    result = asyncio.run(list_user_sessions("uid-1"))
    assert len(result) == 1
    assert result[0].session_id == "opened-session"
    assert result[0].scenario == "college_viva"
    assert result[0].turn_count == 0
