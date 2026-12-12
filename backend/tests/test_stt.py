import asyncio
from types import SimpleNamespace

import app.services.stt as stt


class FakeResponse:
    def __init__(self, payload):
        self.payload = payload

    def raise_for_status(self):
        return None

    def json(self):
        return self.payload


def test_groq_transcription_requests_word_timestamps(monkeypatch) -> None:
    captured_request = {}

    class FakeHttpClient:
        def __init__(self, timeout):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return None

        async def post(self, url, *, headers, data, files):
            captured_request["data"] = data
            return FakeResponse(
                {
                    "text": "Um, hello.",
                    "words": [
                        {"word": "Um,", "start": 0.0, "end": 0.3},
                        {"word": "hello.", "start": 0.4, "end": 0.8},
                    ],
                }
            )

    monkeypatch.setattr(
        stt,
        "get_settings",
        lambda: SimpleNamespace(groq_api_key="key", deepgram_api_key=None),
    )
    monkeypatch.setattr(stt.httpx, "AsyncClient", FakeHttpClient)

    transcript, timings = asyncio.run(stt.transcribe_audio(b"audio", "clip.mp3", "audio/mpeg"))

    assert transcript == "Um, hello."
    assert [timing.model_dump() for timing in timings] == [
        {"word": "Um,", "start": 0.0, "end": 0.3},
        {"word": "hello.", "start": 0.4, "end": 0.8},
    ]
    assert captured_request["data"]["response_format"] == "verbose_json"
    assert captured_request["data"]["timestamp_granularities[]"] == "word"


def test_deepgram_fallback_maps_word_timestamps(monkeypatch) -> None:
    calls = []

    class FakeHttpClient:
        def __init__(self, timeout):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return None

        async def post(self, url, **kwargs):
            calls.append(url)
            if url == stt.GROQ_TRANSCRIPT_URL:
                raise stt.httpx.ConnectError("Groq unavailable")
            return FakeResponse(
                {
                    "results": {
                        "channels": [
                            {
                                "alternatives": [
                                    {
                                        "transcript": "Uh, hello.",
                                        "words": [
                                            {
                                                "word": "Uh,",
                                                "start": 0.1,
                                                "end": 0.4,
                                            },
                                            {
                                                "word": "hello.",
                                                "start": 0.5,
                                                "end": 0.9,
                                            },
                                        ],
                                    }
                                ]
                            }
                        ]
                    }
                }
            )

    monkeypatch.setattr(
        stt,
        "get_settings",
        lambda: SimpleNamespace(
            groq_api_key="key",
            deepgram_api_key="deepgram-key",
        ),
    )
    monkeypatch.setattr(stt.httpx, "AsyncClient", FakeHttpClient)

    transcript, timings = asyncio.run(stt.transcribe_audio(b"audio", "clip.mp3", "audio/mpeg"))

    assert transcript == "Uh, hello."
    assert [timing.word for timing in timings] == ["Uh,", "hello."]
    assert [timing.start for timing in timings] == [0.1, 0.5]
    assert calls == [stt.GROQ_TRANSCRIPT_URL, stt.DEEPGRAM_TRANSCRIPT_URL]
