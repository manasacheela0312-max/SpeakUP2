import asyncio
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import AsyncMock, MagicMock

import certifi
from pymongo.errors import ConfigurationError, OperationFailure

from app import db
from app.config import Settings


def test_backend_env_path_is_independent_of_working_directory(monkeypatch, tmp_path):
    monkeypatch.chdir(tmp_path)
    assert Settings.model_config["env_file"] == Path(__file__).resolve().parents[1] / ".env"
    monkeypatch.setenv("MONGO_URI", "mongodb://localhost:27018")
    assert Settings().mongo_uri == "mongodb://localhost:27018"


def test_tls_defaults_and_overrides():
    assert db._tls_options("mongodb://localhost:27017") == {}
    assert db._tls_options("mongodb+srv://example.org/") == {"tlsCAFile": certifi.where()}
    assert db._tls_options("mongodb+srv://example.org/?tlsCAFile=custom.pem") == {}
    assert db._tls_options("mongodb://example.org/?tls=true") == {"tlsCAFile": certifi.where()}


def test_startup_reuses_motor_and_retries_ping(monkeypatch, caplog):
    factory = MagicMock()
    client = factory.return_value
    client.admin.command = AsyncMock(side_effect=[OperationFailure("sensitive", 18), {"ok": 1}])
    monkeypatch.setattr(db, "AsyncIOMotorClient", factory)
    monkeypatch.setattr(db, "get_settings", lambda: SimpleNamespace(
        mongo_uri="mongodb+srv://example.org/", mongo_db_name="test_db"))
    monkeypatch.setattr(db, "mongo_client", None)
    monkeypatch.setattr(db, "mongo_database", None)

    async def run():
        assert not await db.connect_mongodb()
        assert await db.check_mongodb()
        assert db.mongo_database is client["test_db"]
        assert factory.call_count == 1
        await db.close_mongodb()
        client.close.assert_called_once()
        assert db.mongo_client is db.mongo_database is None

    asyncio.run(run())
    assert "authentication failed" in caplog.text
    assert "sensitive" not in caplog.text


def test_invalid_uri_does_not_expose_credentials_or_crash_startup(monkeypatch, caplog):
    settings = SimpleNamespace(mongo_uri="mongodb+srv://<db_username>:sensitive@example.org/")
    factory = MagicMock(side_effect=ConfigurationError("sensitive"))
    monkeypatch.setattr(db, "get_settings", lambda: settings)
    monkeypatch.setattr(db, "AsyncIOMotorClient", factory)
    monkeypatch.setattr(db, "mongo_client", None)
    assert not asyncio.run(db.connect_mongodb())
    factory.assert_not_called()
    settings.mongo_uri = "invalid"
    assert not asyncio.run(db.connect_mongodb())
    assert "sensitive" not in caplog.text
