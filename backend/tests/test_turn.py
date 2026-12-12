import base64
import asyncio
from datetime import datetime, timezone
from io import BytesIO
import wave
from types import SimpleNamespace

import pytest
from fastapi import HTTPException, Request
from fastapi.testclient import TestClient
from redis.exceptions import ConnectionError as RedisConnectionError

import app.api.dependencies as dependencies_module
import app.api.routes.turn as turn_module
import app.main as main_module
import app.services.quota as quota_module
from app.main import app
from app.services.audio_validation import validate_audio_upload
from app.services.errors import TurnProcessingError
from app.schemas.turn import WordTiming


def _wav_audio(duration_seconds: int) -> bytes:
    buffer = BytesIO()
    with wave.open(buffer, "wb") as audio_file:
        audio_file.setnchannels(1)
        audio_file.setsampwidth(2)
        audio_file.setframerate(8000)
        audio_file.writeframes(b"\x00\x00" * 8000 * duration_seconds)
    return buffer.getvalue()


def test_turn_endpoint_returns_transcript_reply_and_audio(monkeypatch) -> None:
    audio_bytes = _wav_audio(1)
    call_order: list[str] = []

    async def transcribe_audio(audio_bytes, filename, content_type):
        assert audio_bytes
        assert filename == "answer.wav"
        assert content_type == "audio/wav"
        call_order.append("stt")
        return "Um, I built a college project.", [
            WordTiming(word="Um", start=0, end=0.3),
            WordTiming(word="I", start=0.4, end=0.5),
            WordTiming(word="built", start=0.6, end=0.9),
            WordTiming(word="a", start=1.0, end=1.1),
            WordTiming(word="college", start=1.2, end=1.6),
            WordTiming(word="project", start=1.7, end=2.2),
        ]

    async def generate_partner_reply(
        user_id,
        session_id,
        transcript,
        scenario,
        fluency,
    ) -> str:
        assert user_id == "user-456"
        assert session_id == "session-123"
        assert transcript == "Um, I built a college project."
        assert scenario == "casual_chat"
        assert fluency.filler_count == 1
        call_order.append("partner")
        return "That sounds exciting. What did your project help people do?"

    async def consume_turn_quota(user_id) -> None:
        assert user_id == "user-456"
        call_order.append("quota")

    async def synthesize_speech(text) -> str:
        assert text == "That sounds exciting. What did your project help people do?"
        call_order.append("tts")
        return base64.b64encode(b"mp3 audio").decode("ascii")

    monkeypatch.setattr(turn_module, "transcribe_audio", transcribe_audio)
    monkeypatch.setattr(turn_module, "generate_partner_reply", generate_partner_reply)
    monkeypatch.setattr(turn_module, "consume_turn_quota", consume_turn_quota)
    monkeypatch.setattr(turn_module, "synthesize_speech", synthesize_speech)

    async def get_current_user() -> dict[str, str]:
        return {"uid": "user-456"}

    async def mongo_connects() -> bool:
        return True

    async def mongo_closes() -> None:
        return None

    monkeypatch.setitem(
        app.dependency_overrides,
        dependencies_module.get_current_user,
        get_current_user,
    )
    monkeypatch.setattr(main_module, "connect_mongodb", mongo_connects)
    monkeypatch.setattr(main_module, "close_mongodb", mongo_closes)

    with TestClient(app) as client:
        response = client.post(
            "/api/v1/turn",
            data={"session_id": "session-123"},
            files={"audio": ("answer.wav", audio_bytes, "audio/wav")},
        )

    assert response.status_code == 200
    payload = response.json()
    assert payload["session_id"] == "session-123"
    assert payload["user_transcript"] == "Um, I built a college project."
    assert payload["ai_reply_text"] == (
        "That sounds exciting. What did your project help people do?"
    )
    assert payload["audio_base64"] == base64.b64encode(b"mp3 audio").decode("ascii")
    assert isinstance(payload["latency_ms"], int)
    assert payload["fluency"]["filler_words"] == {"um": 1}
    assert payload["fluency"]["pace_label"] == "fast"
    assert call_order == ["quota", "stt", "partner", "tts"]


def test_audio_validation_rejects_audio_longer_than_90_seconds() -> None:
    with pytest.raises(HTTPException) as error:
        validate_audio_upload(_wav_audio(91), "audio/wav")

    assert error.value.status_code == 413


def test_auth_bypass_is_enabled_only_in_development(monkeypatch) -> None:
    request_without_auth = Request({"type": "http", "headers": []})
    monkeypatch.setattr(
        dependencies_module,
        "get_settings",
        lambda: SimpleNamespace(app_env="development", dev_bypass_auth=True),
    )
    assert asyncio.run(
        dependencies_module.get_current_user(request_without_auth, None)
    ) == {
        "uid": "dev-local-user"
    }

    request_with_non_bearer_auth = Request(
        {"type": "http", "headers": [(b"authorization", b"Basic dGVzdA==")]}
    )
    with pytest.raises(HTTPException) as error:
        asyncio.run(
            dependencies_module.get_current_user(request_with_non_bearer_auth, None)
        )
    assert error.value.status_code == 401

    monkeypatch.setattr(
        dependencies_module,
        "get_settings",
        lambda: SimpleNamespace(app_env="production", dev_bypass_auth=True),
    )
    with pytest.raises(HTTPException) as error:
        asyncio.run(
            dependencies_module.get_current_user(request_without_auth, None)
        )

    assert error.value.status_code == 401


def test_blank_redis_url_uses_in_memory_daily_limit(monkeypatch) -> None:
    monkeypatch.setattr(
        quota_module,
        "get_settings",
        lambda: SimpleNamespace(app_env="development", redis_url="  "),
    )
    monkeypatch.setattr(quota_module, "_redis_client", None)
    monkeypatch.setattr(quota_module, "_in_memory_counters", {})

    async def consume_all_allowed_turns() -> None:
        for _ in range(quota_module.DAILY_TURN_LIMIT):
            await quota_module.consume_turn_quota("dev-user-local")
        with pytest.raises(HTTPException) as error:
            await quota_module.consume_turn_quota("dev-user-local")
        assert error.value.status_code == 429

    asyncio.run(consume_all_allowed_turns())

    monkeypatch.setattr(
        quota_module,
        "get_settings",
        lambda: SimpleNamespace(app_env="production", redis_url=""),
    )
    with pytest.raises(HTTPException) as error:
        quota_module._get_redis_client()
    assert error.value.status_code == 503


def test_unreachable_redis_uses_in_memory_quota_in_development(monkeypatch) -> None:
    monkeypatch.setattr(
        quota_module,
        "get_settings",
        lambda: SimpleNamespace(app_env="development", redis_url="redis://offline"),
    )
    monkeypatch.setattr(quota_module, "_in_memory_counters", {})

    class UnreachableRedis:
        async def eval(self, *args):
            raise RedisConnectionError("Redis is unreachable")

    monkeypatch.setattr(quota_module, "_redis_client", UnreachableRedis())

    asyncio.run(quota_module.consume_turn_quota("dev-local-user"))

    counter_key = ("dev-local-user", datetime.now(timezone.utc).date().isoformat())
    assert quota_module._in_memory_counters[counter_key] == 1

    monkeypatch.setattr(
        quota_module,
        "get_settings",
        lambda: SimpleNamespace(app_env="production", redis_url="redis://offline"),
    )
    with pytest.raises(HTTPException) as error:
        asyncio.run(quota_module.consume_turn_quota("prod-user"))
    assert error.value.status_code == 503


def test_turn_returns_actionable_error_when_transcription_provider_fails(
    monkeypatch,
) -> None:
    audio_bytes = _wav_audio(1)

    async def get_current_user() -> dict[str, str]:
        return {"uid": "dev-local-user"}

    async def consume_turn_quota(user_id: str) -> None:
        return None

    async def transcribe_audio(*args) -> str:
        raise TurnProcessingError(
            "Transcription failed: check provider availability.",
            status_code=502,
        )

    async def mongo_connects() -> bool:
        return True

    async def mongo_closes() -> None:
        return None

    monkeypatch.setitem(
        app.dependency_overrides,
        dependencies_module.get_current_user,
        get_current_user,
    )
    monkeypatch.setattr(turn_module, "consume_turn_quota", consume_turn_quota)
    monkeypatch.setattr(turn_module, "transcribe_audio", transcribe_audio)
    monkeypatch.setattr(main_module, "connect_mongodb", mongo_connects)
    monkeypatch.setattr(main_module, "close_mongodb", mongo_closes)

    with TestClient(app) as client:
        response = client.post(
            "/api/v1/turn",
            data={"session_id": "session-123"},
            files={"audio": ("answer.wav", audio_bytes, "audio/wav")},
        )

    assert response.status_code == 502
    assert response.json() == {
        "detail": "Transcription failed: check provider availability."
    }
