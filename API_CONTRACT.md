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

## Scenario and picture speaking

### `GET /api/v1/scenarios`

Returns text and picture prompts. Picture prompts provide an `image_url`;
`guiding_question` is a short optional scaffold shown with either prompt type.

```json
{
  "prompts": [
    {
      "id": "ordering_food",
      "title": "Ordering food",
      "kind": "text",
      "prompt": "You are ordering a meal at a busy restaurant.",
      "guiding_question": "What would you like to order, and how would you ask about an ingredient?",
      "image_url": null
    },
    {
      "id": "picture_market",
      "title": "A lively market",
      "kind": "picture",
      "prompt": "Describe what you see and what might happen next.",
      "guiding_question": "Mention the people, activity, and one detail that catches your attention.",
      "image_url": "https://images.unsplash.com/..."
    }
  ]
}
```

### `POST /api/v1/scenarios/evaluate`

Submit `multipart/form-data` containing `prompt_id` and `audio`. Audio must
pass the existing supported-format and 90-second validation. Requires
authentication and consumes one daily practice turn.

```json
{
  "prompt_id": "ordering_food",
  "transcript": "Um, I would order soup.",
  "fluency": {
    "wpm": 166.67,
    "pace_label": "fast",
    "filler_count": 1,
    "filler_words": {"um": 1},
    "long_pauses": []
  },
  "fluency_score": 94,
  "relevance_score": 90,
  "overall_score": 92,
  "feedback": ["Mention one more detail about your order."]
}
```

The score combines fluency and prompt relevance equally. The backend stores
only prompt and score metrics for dashboard trends; uploaded audio and the
scenario transcript are not stored.

## Reading practice

### `GET /api/v1/reading/passages`

Returns sample passages with `difficulty` set to `Easy`, `Medium`, or `Hard`.

### `POST /api/v1/reading/evaluate`

Submit `multipart/form-data` with either `passage_id` or `target_text`, and
either `audio` or `transcribed_text`. `duration_seconds` is optional and is
used to calculate WPM when a transcript is supplied without audio timings.
Audio must pass the existing format and 90-second validation. Requires
authentication and consumes one daily practice turn.

```json
{
  "passage_id": "easy-garden",
  "transcript": "Maya waters garden.",
  "words": [
    {"target_word": "Maya", "status": "correct", "heard_word": "Maya"},
    {"target_word": "waters", "status": "correct", "heard_word": "waters"},
    {"target_word": "the", "status": "missed", "heard_word": null},
    {"target_word": "garden", "status": "correct", "heard_word": "garden"}
  ],
  "extra_words": [],
  "accuracy_percent": 75,
  "wpm": 60,
  "mispronounced_count": 0,
  "missed_word_count": 1,
  "total_issue_count": 1
}
```

Word statuses are `correct`, `incorrect` (with `heard_word`), or `missed`.
Accuracy is the percentage of target words matched correctly; additional
spoken words are returned separately in `extra_words` and included in
`total_issue_count`. WPM is zero when no audio timing or duration is available.
Only evaluation metrics are stored for dashboard trends.

## Profile and dashboard

### `GET /api/v1/profile` and `PUT /api/v1/profile`

Both require authentication. `GET` returns the saved profile or defaults for a
new user. `PUT` accepts the same profile object and stores it for that user.
Daily goal choices match the app's existing 5/10/15/20/30 minute options.

```json
{
  "display_name": "Asha",
  "avatar_color": "sky",
  "daily_goal_minutes": 10,
  "preferred_scenario": "hr_screening",
  "streak_enabled": true,
  "timezone": "Asia/Kolkata",
  "native_language": "Hindi",
  "reading_speed": 1.25,
  "audio_hints": true
}
```

`avatar_color` is one of `navy`, `teal`, `sky`, or `beige` for the initials
avatar. `reading_speed` is one of `0.75`, `1`, `1.25`, or `1.5`.

### `GET /api/v1/dashboard/stats`

Requires authentication. Returns summary cards, per-mode sessions and minutes,
seven local-day trends, today's goal progress, and up to ten recent activities.
Conversation duration is estimated from transcript word count and speaking
pace; scenario and reading durations use their recorded speech timings.

```json
{
  "summary": {
    "current_streak": 3,
    "total_practice_minutes": 42.5,
    "total_sessions": 8,
    "average_wpm": 128.4,
    "average_score": 86.2
  },
  "mode_breakdown": [
    {"mode": "casual_ai_chat", "sessions": 3, "minutes": 20.0},
    {"mode": "scenarios_pictures", "sessions": 2, "minutes": 12.5},
    {"mode": "reading_practice", "sessions": 3, "minutes": 10.0}
  ],
  "trends": [
    {
      "day": "2026-12-17",
      "average_wpm": 128.4,
      "filler_words": 4,
      "reading_accuracy": 92.5
    }
  ],
  "daily_goal": {"completed_minutes": 5.2, "target_minutes": 10},
  "recent_activity": [
    {
      "mode": "reading_practice",
      "title": "A small garden",
      "score": 93,
      "wpm": 122.0,
      "created_at": "2026-12-17T10:30:00Z"
    }
  ]
}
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
