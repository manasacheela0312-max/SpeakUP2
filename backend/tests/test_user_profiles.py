import asyncio
from datetime import datetime

from app import db
from app.schemas.user_profile import UserProfileResponse
from app.services.user_profiles import sync_user_profile


def test_profile_is_keyed_by_verified_uid_and_created_only_once(monkeypatch):
    records = {}
    calls = []

    class Collection:
        async def find_one_and_update(self, query, update, *, upsert, return_document):
            calls.append((query, update, upsert, return_document))
            uid = query["_id"]
            if uid not in records:
                records[uid] = {"_id": uid, **update["$setOnInsert"]}
            records[uid].update(update["$set"])
            return records[uid]

    class Database:
        def __getitem__(self, name):
            assert name == "users"
            return Collection()

    monkeypatch.setattr(db, "mongo_database", Database())
    claims = {"uid": "firebase-user-123", "email": "asha@example.org", "name": "Asha"}
    first = asyncio.run(sync_user_profile(claims))
    second = asyncio.run(sync_user_profile({**claims, "name": "Different Name"}))

    assert isinstance(first, UserProfileResponse)
    assert first.uid == "firebase-user-123"
    assert second.name == "Asha"
    assert len(calls) == 2
    assert all(call[0] == {"_id": claims["uid"]} and call[2] for call in calls)
    assert isinstance(records[claims["uid"]]["created_at"], datetime)


def test_profile_requires_verified_email(monkeypatch):
    class Database:
        def __getitem__(self, name):
            raise AssertionError("MongoDB should not be called")

    monkeypatch.setattr(db, "mongo_database", Database())
    from app.services.errors import TurnProcessingError

    try:
        asyncio.run(sync_user_profile({"uid": "verified-uid"}))
    except TurnProcessingError as error:
        assert error.status_code == 400
    else:
        raise AssertionError("Expected missing verified email to be rejected")
