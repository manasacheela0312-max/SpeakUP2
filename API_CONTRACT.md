# SpeakUp API Contract

Base URL defaults to `http://10.0.2.2:8000` on the Android emulator and
`http://localhost:8000` on web and desktop. Override it in Flutter with
`--dart-define=SPEAKUP_API_URL=https://your-api-host`.

All endpoints return JSON except the multipart audio upload. In production,
send `Authorization: Bearer <Firebase ID token>`. Local development can omit
the header only when the backend's development auth bypass is enabled.

## `POST /api/v1/turn`

Submit one recorded audio turn as `multipart/form-data`.

| Field | Type | Required | Default |
| --- | --- | --- | --- |
| `audio` | audio file | Yes | — |
| `session_id` | string | Yes | — |
| `scenario` | string | No | `casual_chat` |

Audio must be a supported format and no longer than 90 seconds.

Successful response (`200`):

```json
{
  "session_id": "session-123",
  "user_transcript": "Um, I built a college project.",
  "ai_reply_text": "That sounds exciting. What did your project help people do?",
  "audio_base64": "<base64-encoded MP3>",
  "latency_ms": 1250,
  "fluency": {
    "wpm": 128.57,
    "pace_label": "natural",
    "filler_count": 1,
    "filler_words": {
      "um": 1
    },
    "long_pauses": [
      {
        "start": 2.3,
        "end": 4.1,
        "duration": 1.8
      }
    ]
  }
}
```

Each long-pause entry reports the previous word's end, the next word's start,
and the gap duration, in seconds.

## `GET /api/v1/sessions/{session_id}/summary`

Return aggregate fluency measurements and coaching feedback for the authenticated
user's session.

Successful response (`200`):

```json
{
  "session_id": "session-123",
  "average_wpm": 128.57,
  "fluency_score": 86,
  "total_filler_words": 2,
  "total_long_pauses": 1,
  "turn_count": 3,
  "grammar_upgrades": [
    {
      "original": "I finished project.",
      "improved": "I finished the project.",
      "reason": "Add an article before this singular countable noun."
    }
  ],
  "coaching_tips": [
    "Keep your main point clear and direct.",
    "Pause briefly between ideas to make your answer easier to follow."
  ]
}
```

`grammar_upgrades` contains up to three `{ "original", "improved", "reason" }`
objects and is empty when no useful phrasing change is needed. `coaching_tips`
contains two concise suggestions.

## `GET /api/v1/sessions`

Return up to 20 sessions for the authenticated user, newest activity first.

Successful response (`200`):

```json
[
  {
    "session_id": "session-123",
    "scenario": "hr_screening",
    "turn_count": 3,
    "average_wpm": 128.57,
    "fluency_score": 86,
    "last_active_at": "2026-12-12T10:30:00Z"
  }
]
```

## Error responses

Errors use FastAPI's JSON detail format, for example:

```json
{
  "detail": "Audio must be 90 seconds or shorter"
}
```

Common statuses include `400` for invalid audio, `401` for missing or invalid
authentication, `413` for audio longer than 90 seconds, `415` for unsupported
audio MIME types, `429` for daily quota exhaustion, and `502`/`503` for
unavailable upstream services.
