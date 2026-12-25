# SpeakUp implementation guide

**Source baseline** `d74995b` · Reviewed 17 December 2026 · FastAPI app version 0.1.0 · Flutter package 1.0.0+1

SpeakUp helps Indian college students and job-seekers rehearse spoken English. Learners can start a conversation, answer a coach's opening question or compare their pronunciation with a spoken example. During conversation the partner keeps asking questions. At the end, a separate coach reviews the learner's transcripts. The device uses completed scorecards to choose the next exercise.

**Release blocker.** The shipped Flutter account implementation signs in locally. The production API verifies Firebase ID tokens. The dashboard cannot obtain those tokens today. Use the private development setup below for the integrated demo. Keep the bypass disabled on hosted systems.

[Architecture](#architecture) · [Module map](#module-map) · [Data flows](#data-flows) · [Storage](#storage) · [Identity and quota](#identity-and-quota) · [HTTP API](#http-api) · [Algorithms](#algorithms) · [Installation](#installation) · [Verification](#verification) · [Deployment](#deployment) · [Troubleshooting](#troubleshooting) · [Roadmap](#roadmap)

## Scope and design history

This guide describes the checked-in application. [AGENTS.md](../AGENTS.md) records wider product goals. The [original API contract](../API_CONTRACT.md) illustrates the first three practice endpoints. [COACHING.md](COACHING.md) describes the coaching additions. For integration, use the running server's `/openapi.json` and check it against the route files below.

The December 15 project conversations explain several decisions that affect maintenance.

| Request or incident | Result in this checkout |
|---|---|
| Separate accounts and dashboards without a new account API | An injectable local account service and owner-specific preferences. Registration does not create a cloud account. |
| Add guided practice, pronunciation and adaptive coaching | One conversation pipeline handles both modes. Word listening and recording use a separate screen. A deterministic local model chooses focus and difficulty. |
| Resolve two “Not Found” screens | The earlier Render instance exposed health and turns but lacked the two newer POST routes. The client now identifies the failing URL and a script checks deployed routes. |
| Diagnose Atlas storage failures | A trusted CA bundle addressed certificate verification. The subsequent database authentication error was a separate issue. Prior work reported guided backend success with local MongoDB, leaving Atlas authentication unconfirmed. |
| Make Home accessible across the app | The brand uses a shared navigation action. Returning Home preserves the local login and can scroll the landing page back to the top. |

These historical observations do not establish the current state of a hosted service. Android and web runners are present. iOS, resume-based mock interviews, multilingual feedback, cloud audio storage and offline lesson packs remain product goals.

## Architecture

The client owns navigation, microphone capture, playback and local learning history. One asynchronous FastAPI process coordinates remote speech and language services. MongoDB holds conversation evidence. Redis enforces a shared daily allowance across workers.

```mermaid
flowchart LR
    U[Learner] <-->|Speech and playback| F[Flutter Android or web]
    F <-->|Profile and completed practice| L[(SharedPreferences)]
    F <-->|JSON or multipart over HTTP| A[FastAPI]
    A -->|Verify bearer token when supplied| I[Firebase Admin]
    A <-->|Daily counter| R[(Redis)]
    A <-->|Messages and scorecards| M[(MongoDB)]
    A -->|Recorded turn| S[Groq Whisper]
    A -->|Fallback audio| D[Deepgram]
    A <-->|History and feedback| G[Groq chat]
    A <-->|Reply text or word and MP3| T[Edge TTS]
```

### Technology stack

| Layer | Implementation and purpose |
|---|---|
| UI | Flutter, Dart SDK constraint `^3.14.0`, Material 3 and `material_ui`. Stateful widgets, futures and Navigator manage screen state. |
| Device services | `record`, `audioplayers`, `path_provider`, `http`, `http_parser`, `cryptography` and `shared_preferences`. See [pubspec.yaml](../frontend/pubspec.yaml) and [lockfile](../frontend/pubspec.lock). |
| Server | Python 3.11+ for `asyncio.timeout`, Uvicorn, FastAPI, Pydantic v2 and pydantic-settings. HTTPX handles async provider calls. python-multipart and Mutagen handle uploads. |
| Infrastructure | Motor with PyMongo, certifi for TLS, redis.asyncio with Lua, Firebase Admin with application default credentials. |
| AI | Groq Whisper and chat, optional Deepgram transcription, edge-tts speech synthesis. No model training or local inference pipeline. |
| Verification | pytest, FastAPI TestClient, flutter_test, Flutter analysis and optional live probes. Python version ranges are in [requirements.txt](../backend/requirements.txt). |

[main.py](../backend/app/main.py) creates the app, installs CORS middleware, mounts two routers and starts MongoDB during lifespan startup. A failed ping permits degraded operation. Shutdown closes Redis and MongoDB. [config.py](../backend/app/config.py) resolves the backend environment file independently of the working directory and caches settings. Restart the process after changes.

## Module map

```text
Speak_Up/
├── AGENTS.md                     Product goals and engineering constraints
├── API_CONTRACT.md               Original request and response examples
├── backend/
│   ├── .env.example              Configuration template
│   ├── requirements.txt
│   ├── app/
│   │   ├── main.py, config.py, db.py
│   │   ├── api/                  Identity dependency and routes/
│   │   ├── prompts/              Partner instructions and guided exercises
│   │   ├── schemas/              Validated API and coaching models
│   │   └── services/             Speech, dialogue, analytics, storage and quota
│   ├── scripts/                  Route checks and speech evaluation
│   └── tests/                    Python unit and HTTP tests
├── frontend/
│   ├── lib/
│   │   ├── main.dart             App shell, restore and navigation
│   │   ├── models/               Account, progress and learning rules
│   │   ├── screens/              Home, account, dashboard and practice screens
│   │   ├── services/             Auth, preferences, HTTP and recording
│   │   └── widgets/              Branding and landing sections
│   ├── android/, web/            Platform runners
│   ├── test/                     Model, widget and live Chrome tests
│   └── pubspec.yaml, pubspec.lock
└── docs/                         Coaching notes and this guide
```

### Flutter

| Entry point | Responsibility |
|---|---|
| [SpeakUpApp](../frontend/lib/main.dart) | Restores a profile through `AuthService`, exposes retry/logout on restore errors and resumes the requested destination after sign-in. A profile ID key rebuilds the dashboard when owners change. |
| [HomeScreen](../frontend/lib/screens/home_screen.dart), [home sections](../frontend/lib/widgets/home_sections.dart), [brand](../frontend/lib/widgets/brand.dart) | Tracks Home, Features and How It Works anchors. The hero conversation is an animated preview. `HomeNavigation` sits above Navigator so sheets and pushed screens can call `goHome`. |
| [AccountScreen](../frontend/lib/screens/account_screen.dart) and [ProfileScreen](../frontend/lib/screens/profile_screen.dart) | Validate forms, register or sign in, edit preferences, show account statistics, confirm practice deletion and sign out. |
| [DashboardScreen](../frontend/lib/screens/dashboard_screen.dart) | Loads profile, completed sessions and word events. Switches between rail and compact navigation at 820 logical pixels. Rebuilds progress and practice recommendations from local data. |
| [PracticeScreen](../frontend/lib/screens/practice_screen.dart) | Creates a timestamp-based session ID. `_open` requests a guided opener. `_stopAndSendRecording` updates chat and elapsed speaking time on success. `_endSession` fetches the scorecard and saves a local record. |
| [PronunciationScreen](../frontend/lib/screens/pronunciation_screen.dart) and [WordRecorder](../frontend/lib/services/word_recorder.dart) | Fetch a reference, replay audio, record and compare, maintain review events. No accuracy estimate is displayed from text. |
| [SpeakUpApi](../frontend/lib/services/speakup_api.dart) | Normalizes the host, builds headers, uploads browser blob bytes or native files and decodes typed results. The turn UI consumes transcript, reply, audio and fluency. The server also returns session ID and latency. |
| [AccountStore](../frontend/lib/services/account_store.dart), [account models](../frontend/lib/models/account.dart), [Learning](../frontend/lib/models/learning.dart) | Persist owner-scoped records and derive progress, review dates and the next plan. |

### FastAPI

| Entry point | Responsibility |
|---|---|
| [turn.py](../backend/app/api/routes/turn.py) | `create_turn`, `start_conversation` and `pronounce` coordinate validation, quota and provider services. |
| [sessions.py](../backend/app/api/routes/sessions.py) | Lists recent sessions, summarizes one session and deletes practice data. Maps [TurnProcessingError](../backend/app/services/errors.py) to an HTTP status and detail. |
| [dependencies.py](../backend/app/api/dependencies.py), [quota.py](../backend/app/services/quota.py) | Resolve the owner and reserve quota before paid work. |
| [audio_validation.py](../backend/app/services/audio_validation.py), [stt.py](../backend/app/services/stt.py), [tts.py](../backend/app/services/tts.py) | Inspect audio duration, normalize provider timestamps and encode synthesized speech. |
| [partner_agent.py](../backend/app/services/partner_agent.py), [partner.py](../backend/app/prompts/partner.py) | Load scoped history, construct the scenario prompt, validate the reply and write messages. |
| [fluency.py](../backend/app/services/fluency.py), [disfluency.py](../backend/app/services/disfluency.py) | Measure pace, fillers, pauses and restarts. Store reusable pattern counts. |
| [session_history.py](../backend/app/services/session_history.py), [session_summary.py](../backend/app/services/session_summary.py), [grammar_coach.py](../backend/app/services/grammar_coach.py) | Aggregate user speech, compute scores, request structured feedback, cache results and delete messages. |

## Data flows

### A conversation turn

```mermaid
sequenceDiagram
    participant F as Flutter
    participant A as FastAPI
    participant Q as Quota
    participant S as Speech to text
    participant M as MongoDB
    participant G as Groq chat
    participant T as Edge TTS
    opt Guided mode
        F->>A: POST conversations/start with plan
        A->>Q: Check allowance after authentication
        A->>M: Check existing session
        A->>G: Generate question for new session
        A->>M: Save assistant opening and plan
        A->>T: Synthesize opening
        A-->>F: Opening text and audio
    end
    F->>A: POST turn with WAV, session ID and scenario
    A->>A: Resolve identity and validate upload
    A->>Q: Consume one unit
    A->>S: Transcribe with word times
    S-->>A: Text and timed words
    A->>A: Compute immediate fluency
    A->>M: Fetch latest 12 messages
    A->>G: Request contextual follow-up
    A->>M: Insert learner and assistant messages
    A->>T: Synthesize reply
    A-->>F: JSON with text, metrics and audio or empty string
    A->>M: Background task caches speech patterns
```

In user-led mode a local greeting replaces the opening request. Flutter requests microphone permission and stops recording at 89 seconds to leave room below the server limit. Native capture uses a temporary WAV path. Web capture reads a blob URL. The client stops existing playback before recording.

**Latency boundary.** The API awaits transcription, basic metrics, dialogue, MongoDB writes and synthesis. Edge TTS streams chunks internally, which the server joins into one base64 MP3. The client receives a complete JSON response. Only pattern caching runs in FastAPI BackgroundTasks. Grammar runs when a summary is requested. There is no WebSocket, incremental client playback or R2 upload path. `latency_ms` starts inside the turn handler and excludes client recording, network round trip, playback and background work.

### Session completion and adaptive practice

```mermaid
flowchart TD
    A[Finish session] --> B[GET summary for owner and session]
    B --> C[(Aggregate learner messages)]
    C --> D{Any counted words?}
    D -->|No| E[404]
    D -->|Yes| F{Latest scorecard matches turn count?}
    F -->|Yes| G[Validate cached scorecard]
    F -->|No| H[Merge patterns or recompute from text]
    H --> I[Consume quota and request grammar JSON]
    I --> J[Validate coaching and compute fluency score]
    J --> K[Cache on latest learner message]
    K --> L[Return scorecard]
    G --> L
    L --> M[(Local practice history)]
    M --> N[Rebuild progress and learning priorities]
    N --> O[Next guided focus, level and scenario]
```

A user who leaves before finishing can have server messages without a completed dashboard record. The account-backed history view reads local records. `_showSessionHistory` calls the server list only when no AccountStore is supplied. Reinstalling the app or clearing browser storage can therefore change visible history.

### Word practice

```mermaid
flowchart LR
    W[Typed word] --> A[Authenticated pronunciation POST]
    A --> T[Edge TTS]
    T --> P[Reference MP3 in screen memory]
    P --> C[Listen and compare]
    R[Microphone] --> V[Local length and volume checks]
    V --> B[WAV in memory]
    B --> C
    C --> L[(Word and action history)]
    L --> D[Review list and XP]
```

The recorder requests mono 16 kHz signed 16-bit PCM, stops automatically after 10 seconds and wraps samples in a WAV header. It requires at least 6,400 bytes and 160 samples with absolute amplitude above 150. These are recording quality checks. Only the typed word goes to the API. [PronunciationAssessor](../backend/app/services/pronunciation.py) defines a future interface requiring word or phoneme evidence. No provider implements it here.

## Storage

### MongoDB document design

[db.py](../backend/app/db.py) maintains one Motor client per process with a 5-second server selection timeout. It selects `MONGO_DB_NAME` explicitly, defaulting to `speakup`. All implemented conversation storage uses **conversation_messages**. A session is a logical grouping by `(user_id, session_id)`. There are no independent account, session or scorecard collections in the application.

| Field | Type and semantics |
|---|---|
| `_id`, `created_at` | MongoDB-generated identifier and UTC timestamp. A user/reply pair shares a timestamp. History for the prompt uses the ID to break ties. |
| `user_id`, `session_id` | Server-resolved owner and client-generated session key. The same session ID may occur under different owners. |
| `role`, `content` | `user` with transcript or `assistant` with generated text. |
| `scenario`, `transcript_word_count` | User messages store the submitted scenario and whitespace-split transcript count. |
| `fluency` | User subdocument with WPM, pace label, filler count, filler map and pause intervals. Individual word timing arrays are transient. |
| `patterns` | Optional user subdocument with `repetitions` and `openings` maps. The background update matches owner, session, user role and transcript text. Identical transcripts can update together. |
| `scorecard` | Optional complete validated summary cached on the latest user row. Earlier rows may retain old scorecards. |
| `plan` | Assistant field containing the validated guided request or null. Copying the plan onto later replies keeps it in the moving context window. |

Example learner document immediately after insertion, shown as JSON with an illustrative UTC timestamp and omitted MongoDB ID.

```json
{
  "user_id": "example-owner",
  "session_id": "demo_01",
  "created_at": "2026-12-15T10:00:00Z",
  "role": "user",
  "scenario": "college_viva",
  "content": "Um, we built a scheduler.",
  "transcript_word_count": 5,
  "fluency": {
    "wpm": 120.0,
    "pace_label": "natural",
    "filler_count": 1,
    "filler_words": {"um": 1},
    "long_pauses": []
  }
}
```

**Read paths.** The partner fetches the latest 12 messages in descending time and ID order, then reverses them for the model. History matches user-role documents for one owner, groups by session, takes the most recent scenario, sorts by latest learner activity and returns at most 20 groups. Summary matches one owner/session and user role, sorts ascending and aggregates all learner turns. It validates a cached result when the last row's scorecard has the same turn count. A new user message usually has no scorecard, triggering regeneration. Cache writes target the original ID without upsert.

**Operational considerations.** The repository contains no application-created indexes, migration runner or retention job. For larger datasets, evaluate compound indexes on `{user_id:1, session_id:1, created_at:-1, _id:-1}` and `{user_id:1, role:1, created_at:-1}` using representative query plans. These are suggestions. The 20-session limit applies after grouping. Full transcript arrays can grow large even though partner context is bounded.

### Local preferences

[LocalAuth](../frontend/lib/services/auth_service.dart) and [AccountStore](../frontend/lib/services/account_store.dart) use SharedPreferencesAsync. The values are device- or browser-origin-specific and unencrypted.

| Key | Contents |
|---|---|
| `speakup.v1.active` | Active local profile ID. Logout removes this pointer. |
| `speakup.v1.login.<normalized-email>` | UID, random salt and base64 password verifier. |
| `speakup.v1.user.<id>.profile` | Name, email, preferred scenario and daily minutes. Defaults are casual chat and five minutes. |
| `…<id>.history` | Newest-first completed sessions, duration in milliseconds, timestamps, tips, focus, counts and original grammar examples. |
| `…<id>.words` | Word, UTC timestamp and action such as Listened, Recorded, Review later or Reviewed. |
| `…<id>.progress` | Derived XP, badges, streak, snapshot date, plan, weaknesses, openings and review queue. |

`AccountStore.record` replaces an existing session by ID. If the stored turn count and score match, it only refreshes the snapshot. The dashboard can rebuild time-sensitive results from events. There is no SQLite/Drift database, synchronization protocol or automatic migration from shared development history.

### Privacy and deletion

Conversation audio goes to the transcription provider and may also reach the fallback provider. Groq chat receives dialogue context and later the session's learner transcripts. Edge TTS receives generated text or a typed word. MongoDB stores text and analysis. No raw audio object is saved by the server. The native temporary recording path has no explicit post-upload removal in PracticeScreen.

[ProfileScreen.clearPractice](../frontend/lib/screens/profile_screen.dart#L34) waits for a server 204 before removing local history, words and progress. A failed server request leaves the local records intact. Local removal can still fail after server success. The server deletes all matching MongoDB documents including embedded caches. This operation preserves account credentials, profile settings and daily counters. It cannot erase another device's records, provider logs or temporary device files. No R2 bucket or Firebase account deletion is involved.

## Identity and quota

### Local sign-in

Registration trims and lowercases email, checks for duplicates and generates separate 16-byte random values for the ID and salt. PBKDF2-HMAC-SHA256 derives a 256-bit verifier in 600,000 iterations. Login derives the candidate and compares it with the saved verifier. Restore follows the active UID to its profile. Local preference access can bypass the UI, so this mechanism only separates profiles on a device.

### API identity

[get_current_user](../backend/app/api/dependencies.py#L32) protects every `/api/v1` route. The health endpoint is public.

| Request | Outcome |
|---|---|
| Bearer token supplied | Firebase Admin initializes lazily under a lock. Verification runs in a worker thread with `check_revoked=True`. A nonempty string `uid` determines ownership. |
| Missing authorization in development with `DEV_BYPASS_AUTH=true` | Accept a profile matching `[a-zA-Z0-9_-]{22}==` as `dev-profile:<id>`. A malformed profile returns 400. Without a profile the UID is `dev-local-user`. |
| Missing authorization elsewhere, invalid token or wrong authorization scheme | 401. A bad authorization header cannot fall through into the bypass. |
| Firebase verification infrastructure failure | 503. |

Flutter's `_headers` prefers a supplied ID token, otherwise it sends the local profile ID when available. The profile header can be copied by any caller. Restrict bypass mode to an isolated development machine and trusted browser origins. Shared development identity deletion is blocked with 403.

### Daily cost control

[consume_turn_quota](../backend/app/services/quota.py) shares **50 units per UID per UTC day** across guided starts, voice turns, word synthesis and uncached grammar requests. A Redis Lua script checks the limit, increments `speakup:daily-turns:<uid>:<YYYY-MM-DD>` and sets expiry at the next UTC midnight on first use. There is no refund for a later provider failure or duplicate opening. One turn can make several provider calls for one unit.

Cached scorecards, history reads, deletion and local playback use no units. A missing Redis URL or connection/timeout failure in development permits process-local counters. Restarting clears them and workers do not share them. Outside development, missing Redis configuration or connectivity prevents charged operations with 503. Reaching the limit returns 429.

## HTTP API

Use the server origin plus the exact paths below. The POST body is JSON except for the multipart turn. Successful responses are JSON except for deletion. Interactive docs are at `/docs`.

| Method and path | Input | Success |
|---|---|---|
| GET `/api/health` | None | 200 with `status` healthy/degraded and `mongodb` connected/disconnected. HTTP 200 alone is insufficient. |
| POST `/api/v1/conversations/start` | [GuidedStart](../backend/app/schemas/practice.py) | 200 with `ai_reply_text` and `audio_base64`. Saves only an assistant row. |
| POST `/api/v1/turn` | Multipart `audio` file, required `session_id` and optional `scenario` defaulting to `casual_chat` | 200 [TurnResponse](../backend/app/schemas/turn.py) with `session_id`, `user_transcript`, `ai_reply_text`, `audio_base64`, `latency_ms` and `fluency`. |
| POST `/api/v1/pronunciation` | `{"word":"opportunity"}` | 200 with `audio_base64` only. One ASCII English word, at most 64 characters, internal apostrophes or hyphens allowed. |
| GET `/api/v1/sessions` | None | 200 array of [SessionHistoryItem](../backend/app/schemas/session_history.py) with session ID, scenario, turn count, average WPM, score and `last_active_at`. Opening-only sessions are absent. |
| GET `/api/v1/sessions/{session_id}/summary` | URL-encoded session ID | 200 [SessionSummaryResponse](../backend/app/schemas/session_summary.py). May charge quota and write a scorecard on a cache miss. |
| DELETE `/api/v1/user/data` | No body or caller-selected UID | 204 empty response after deleting the caller's messages. |

### Contract details

- Guided IDs use 1–128 ASCII letters, digits, underscores or hyphens. Scenario names use 1–50 lowercase letters or underscores. Flutter offers `casual_chat`, `college_viva`, `hr_screening`, `office_standup` and `ordering_food`. Ordinary turn form fields have less restrictive string validation. Reuse the opening ID and scenario.
- Guided `level` is foundation, intermediate (default) or advanced. `focus` is fillers, repetition, pace, pauses, grammar or structure (default). `variation` is a nonnegative integer, default 0. A retry with the same plan and only the existing opening can reuse its text. Conflicting starts or a scenario change under an existing plan return 409.
- Accepted audio subtypes under `audio/` are `flac`, `mp3`, `mp4`, `mpeg`, `ogg`, `wav`, `x-m4a` and `x-wav`. MIME parameters are stripped. Mutagen must read a finite duration greater than zero and at most 90 seconds. The route reads the full file before validation. There is no explicit application byte limit.
- Each long pause has `start`, `end` and `duration` in seconds. A conversation TTS error yields an empty audio string alongside committed text. A pronunciation TTS failure returns 502.
- FastAPI errors generally contain a string `detail`, for example `{"detail":"Audio upload is empty"}`. Request validation can return an array of field errors under `detail` with 422.

Illustrative summary for 100 words at 165 WPM, four fillers, two long pauses and one restart.

```json
{
  "session_id": "demo_01",
  "average_wpm": 165.0,
  "fluency_score": 87,
  "total_filler_words": 4,
  "total_long_pauses": 2,
  "turn_count": 3,
  "total_words": 100,
  "filler_rate": 4.0,
  "filler_words": {"um": 3, "uh": 1},
  "repetitions": {"I built": 1},
  "openings": {"i built": 2},
  "grammar_upgrades": [
    {"original": "I built app.", "improved": "I built an app.", "reason": "Use an article before this singular noun."}
  ],
  "coaching_tips": [
    "Slow down when you introduce your project.",
    "Take a short breath before giving your example."
  ]
}
```

## Algorithms

### Speech recognition and conversational guardrails

1. [transcribe_audio](../backend/app/services/stt.py) asks Groq `whisper-large-v3-turbo` for verbose JSON, word timestamps and verbatim fillers. It requires nonblank text and a nonempty list of validated `WordTiming` objects. On provider or parse failure it can send the same audio to Deepgram `nova-2` with `en-IN` and filler detection. Each HTTP client uses a 30-second timeout. Deepgram covers transcription only.
2. [generate_partner_reply](../backend/app/services/partner_agent.py) sends the prompt, recent history and current scenario/input to Groq at temperature 0.7. The prompt requests two encouraging sentences with no live grammar lecture. Guided prompts select an exercise by focus and one of five angles by variation modulo five.
3. Guided output can be shortened to an introduction and a final question. Validation permits one or two sentences and requires exactly one question mark at the end. A guided question matching the end of a recent assistant message is rejected. These checks enforce shape. Tone and relevance still depend on the model.
4. After persistence, [synthesize_speech](../backend/app/services/tts.py) requests `en-IN-NeerjaNeural` with a 20-second timeout. A missing audio payload is treated as synthesis failure.
5. At summary time [coach_session_transcripts](../backend/app/services/grammar_coach.py) requests JSON at temperature 0.2. The prompt asks for evidence from the learner and respect for valid Indian English. [GrammarCoachResult](../backend/app/schemas/grammar_coach.py) requires zero to three upgrades with nonblank original, improved and reason fields plus exactly two nonblank tips. Invalid output fails with 502. The cap applies to the session. Schema checks cannot verify factual accuracy.

### Fluency

[analyze_fluency](../backend/app/services/fluency.py#L31) divides the number of timed words times 60 by the interval from the first start to the last end. A nonpositive span yields zero. WPM is rounded to two decimals. Below 100 is slow, 100 through 155 is natural and above 155 is fast. Gaps strictly greater than 1.5 seconds between consecutive words count as long pauses. Leading and trailing silence are excluded.

[fillers and patterns](../backend/app/services/disfluency.py) count hesitation sounds directly. Expressions such as “like” and “you know” need punctuation suggesting an aside. A short insertion between repeated two-word anchors can also count. Restart matching tries the longest span first, up to six tokens with up to three intervening words under interruption rules. It excludes common emphasis and ambiguous repetitions. The first two words of sentences containing at least three words form the opening map. Transcription errors and missing punctuation affect these estimates.

Session WPM is the arithmetic mean of turn WPM. Filler rate is events per 100 whitespace-split transcript words. In [compute_fluency_score](../backend/app/services/fluency.py#L7), let N be total words, W average WPM, F filler events, P long pauses and R restarts.

```text
if N <= 0, return 0
pace    = min(30, 0.6 × max(0, 100 − W, W − 155))
fillers = min(40, 100 × F / N)
pauses  = min(20, 100 × P / N)
repeats = min(10, 100 × R / N)
score   = clamp(round(100 − pace − fillers − pauses − repeats), 0, 100)
```

The example above loses 6 points for pace, 4 for fillers, 2 for pauses and 1 for repetition. Repeated openings and grammar upgrades affect recommendations without reducing the fluency score. A summary with zero words returns 404 before scoring.

### Adaptive practice

[Learning](../frontend/lib/models/learning.dart) processes completed records oldest first. Records without word counts do not change weakness observations. Each category stores frequency, severity, status, examples, first and last occurrence and next due date.

| Signal | Severity before clamping to 0–1 |
|---|---|
| Pace | Distance outside 100–155 divided by 50, for positive WPM |
| Fillers | Zero below 3 per 100 words, otherwise filler rate divided by 12 |
| Pauses | 20 × long pauses / words |
| Grammar | Upgrade count / 3 |
| Repetition | 20 × (restarts + recurring opening types) / words. An opening qualifies at three occurrences this session or presence in three sessions. |

A positive observation increments frequency. New or persistent issues reset the interval to one day. Lower or zero severity advances the review step through 1, 2, 4, 7 and 14 days. Ranking adds 3 when due, current severity and 0.15 per affected session up to five, then subtracts 1 for improving issues. A due issue is eligible immediately. Otherwise the engine skips improving issues and the last guided focus. Structure is the fallback.

The mean of up to five recent scores selects foundation below 65, intermediate from 65 to below 88 and advanced from 88. A new learner starts at intermediate. Completed session count supplies variation and rotates focus-specific scenarios. This is a rule-based review schedule, with no scheduled notification or background lesson generator.

### Progress and rewards

[Progress](../frontend/lib/models/account.dart) rounds the mean saved session score and sums successful conversation recording time over seven local dates. Streaks count consecutive active dates from today or yesterday, including word recordings. Word listening alone earns no XP.

- Completed user-led and guided sessions earn 10 and 15 XP respectively.
- Each distinct recorded word per local day earns 3 XP.
- Consecutive sessions with at least 20 words each earn 5 extra XP when a previous filler rate of at least 5 falls by half or more.
- Badges cover the first, fifth and twentieth conversations, guided practice, word exploration and clearer speech. Review later adds a word to the local queue and Reviewed removes it.

## Installation

Use Python 3.11 or newer, a Flutter SDK with Dart compatible with `^3.14.0`, Chrome or an Android emulator, and a running MongoDB instance. The Android build targets Java 17. Use a disposable development database. For live conversation, configure Groq and allow outbound speech-service connections.

### Backend

Run from the repository root.

```sh
cd backend
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
test -f .env || cp .env.example .env
```

Edit the private `backend/.env` before starting. The [template](../backend/.env.example) enables development bypass while the Settings class defaults it to false. Use separate credentials for each environment. Never include provider keys or database credentials in Flutter build definitions.

| Setting | Purpose |
|---|---|
| `APP_NAME`, `APP_ENV` | API title and runtime environment. Set `development` locally and `production` on the server. |
| `DEV_BYPASS_AUTH` | Enable only for private development without Firebase. |
| `API_HOST`, `API_PORT` | Settings fields. The Uvicorn commands below choose the bind address and port explicitly. |
| `MONGO_URI`, `MONGO_DB_NAME` | For local use, `mongodb://127.0.0.1:27017` and a database such as `speakup_dev`. Use an authorized database user for Atlas. |
| `CORS_ORIGINS` | Comma-separated browser origins, including ports. Set `http://localhost:5173` for the web command below. The wildcard setting enables a broad HTTP(S) regex with credentials. |
| `GROQ_API_KEY`, `GROQ_CHAT_MODEL` | Partner, grammar and primary STT key. Default chat model is `openai/gpt-oss-20b`. |
| `DEEPGRAM_API_KEY` | Optional transcription fallback. Leave empty if unused. |
| `REDIS_URL` | Shared quota store. May be blank in development. Required for production quota operations. |
| Firebase application default credentials | Provide through the server runtime, for example a secure file referenced by `GOOGLE_APPLICATION_CREDENTIALS` in the process environment. |

Start the server in the activated environment. These commands assume local MongoDB is already listening.

```sh
APP_ENV=development DEV_BYPASS_AUTH=true CORS_ORIGINS=http://localhost:5173 \
  python -m uvicorn app.main:app --reload --host 127.0.0.1 --port 8000
```

### Flutter

In a second terminal from the repository root, run the following commands.

```sh
cd frontend
flutter doctor
flutter pub get
flutter run -d chrome --web-hostname localhost --web-port 5173 \
  --dart-define=SPEAKUP_API_URL=http://127.0.0.1:8000
```

Allow microphone access. Use localhost or HTTPS for browser recording. Android emulator debug builds default to `http://10.0.2.2:8000`. Local debug web and other non-Android debug targets use `http://127.0.0.1:8000`. Release and non-local web builds default to `https://speakup-t4hy.onrender.com`. A physical device needs a reachable HTTPS host. [defaultBaseUrl](../frontend/lib/services/speakup_api.dart#L184) accepts a build-time override and strips a trailing `/api/v1`. Rebuild after changing it.

## Verification

### Automated tests

Run each block from the repository root with dependencies installed.

```sh
cd backend
source .venv/bin/activate
python -m pytest -q
python scripts/check_practice_routes.py http://127.0.0.1:8000
```

The route probe needs a running server. It reads OpenAPI and sends empty JSON to three POST handlers. Expect 401 or 422. It sends no usable recording or word.

```sh
cd frontend
flutter analyze
flutter test
# Optional, with the local backend running and browser playback allowed
flutter test --platform chrome test/live_practice.dart
```

| Tests | What they exercise |
|---|---|
| [test_db.py](../backend/tests/test_db.py), [test_health.py](../backend/tests/test_health.py) | Settings path, TLS options, client reuse, safe failure handling and health. |
| [test_turn.py](../backend/tests/test_turn.py), [test_stt.py](../backend/tests/test_stt.py), [test_partner_agent.py](../backend/tests/test_partner_agent.py) | Upload handling, development auth, quota fallback, timed words, provider errors and generated questions. |
| [test_fluency.py](../backend/tests/test_fluency.py), [test_grammar_coach.py](../backend/tests/test_grammar_coach.py), [test_session_summary.py](../backend/tests/test_session_summary.py) | Score arithmetic, pause boundary, structured coaching, owner history and aggregation. |
| [test_practice.py](../backend/tests/test_practice.py) | Guided turns, distinct development profiles, owner deletion, background patterns and speech outages. |
| [widget_test.dart](../frontend/test/widget_test.dart), [coaching_test.dart](../frontend/test/coaching_test.dart), [home_navigation_test.dart](../frontend/test/home_navigation_test.dart) | Local registration, switching, saved summaries, review logic, API contracts, responsive layouts and brand navigation. |
| [live_practice.dart](../frontend/test/live_practice.dart) | Opt-in Chrome check of word synthesis, playback, history and replay. Uses a dedicated test profile. |

**Evidence for this review.** The existing Python 3.13 environment passed all 31 backend tests. Starlette emitted one TestClient/httpx deprecation warning. The local FastAPI schema contained the seven routes documented here. The December 15 homepage work reported 18 Flutter tests passing. Earlier work reported live Chrome word playback and a guided backend check with local MongoDB. Flutter, Atlas, Redis, Firebase, Render and live AI providers were not reverified during this documentation review.

### Manual API walkthrough

Use a private development server, the same profile header for each request and a short consented recording named `sample.wav` in the current directory. The valid requests below can consume provider credits. Run them in one shell. Change the session ID for each new practice run.

```sh
base=http://127.0.0.1:8000
owner="X-Development-Profile: $(python3 -c 'import secrets,base64; print(base64.urlsafe_b64encode(secrets.token_bytes(16)).decode())')"
curl -sS "$base/api/health"
curl -sS -H "$owner" -H 'Content-Type: application/json' \
  -d '{"session_id":"demo_01","scenario":"college_viva","level":"intermediate","focus":"pace","variation":0}' \
  "$base/api/v1/conversations/start"
curl -sS -H "$owner" -F 'audio=@sample.wav;type=audio/wav' \
  -F session_id=demo_01 -F scenario=college_viva "$base/api/v1/turn"
curl -sS -H "$owner" "$base/api/v1/sessions/demo_01/summary"
curl -sS -H "$owner" "$base/api/v1/sessions"
curl -sS -H "$owner" -H 'Content-Type: application/json' \
  -d '{"word":"opportunity"}' "$base/api/v1/pronunciation"
```

Expect connected MongoDB, a follow-up question, a nonempty transcript, a one-turn summary with two tips, a matching history row and nonempty word audio. Repeat the summary before another turn to check caching. For user-led testing skip the opening and choose a fresh ID. Use a second profile and verify that the first session is absent. Only for a disposable owner, run the following deletion test. It erases **every session for that owner**.

```sh
curl -i -X DELETE -H "$owner" "$base/api/v1/user/data"
curl -sS -H "$owner" "$base/api/v1/sessions"
```

Expect 204 and then an empty list. In the UI, verify both conversation modes, finish a scorecard, replay and record a word, mark it for review, switch accounts and check isolation. Confirm that the brand returns Home without logging out.

### Speech quality evaluation

[eval_stt.py](../backend/scripts/eval_stt.py) compares latency, word error rate and retained filler examples using reference transcripts. It imports `jiwer`, an extra dependency absent from requirements. From the activated backend directory, install it with `python -m pip install jiwer`, provide consented matching MP3s under `eval_audio/` named `clip1_clean.mp3`, `clip2_fillers.mp3` and `clip3_codemix.mp3`, then run `python scripts/eval_stt.py`. Missing files are skipped. Each configured service receives the clips. This script uses its own filler list and request options, so compare its results with real turn metrics before adjusting heuristics.

## Deployment

The repository provides application code and a Render-oriented run command. Provision the database, quota store, credentials and hosting independently.

1. Deploy the intended revision with service root `backend` and Python 3.11+. Build with `python -m pip install -r requirements.txt`. Set the production variables above, explicitly disable bypass, configure Firebase Admin and restrict CORS to the deployed web origins.
2. Configure Atlas network access and database permissions for reads, inserts, updates and deletes. Test connectivity from the deployment environment. Confirm Redis supports the Lua operation used by the quota service.
3. Start the web service with `uvicorn app.main:app --host 0.0.0.0 --port "$PORT"`. Check the response body of `/api/health`. From a backend checkout run `python scripts/check_practice_routes.py https://your-api-host`. Confirm the revision before releasing the client.
4. Use a staging identity to check a valid Firebase token, rejected missing credentials, a guided answer, word playback, summary caching and isolation. Health only checks MongoDB. The schema probe cannot verify credentials or provider availability.
5. Before publishing an authenticated client, integrate token acquisition and refresh across all API calls, including word synthesis and deletion. Replace the Android example application ID and debug release signing in [build.gradle.kts](../frontend/android/app/build.gradle.kts). [Main manifest](../frontend/android/app/src/main/AndroidManifest.xml) declares microphone and internet access. [Debug manifest](../frontend/android/app/src/debug/AndroidManifest.xml) permits local HTTP.

Build commands from `frontend/` after setting a real API origin in the shell.

```sh
flutter build web --release --dart-define=SPEAKUP_API_URL="$API_ORIGIN"
flutter build appbundle --release --dart-define=SPEAKUP_API_URL="$API_ORIGIN"
```

Serve `build/web/` over HTTPS. Validate signed Android output on a device before distribution. Track response latency, provider failures, quota exhaustion and degraded health without logging raw recordings, credentials or transcripts. Keep the prior compatible client/server revisions available for rollback.

## Troubleshooting

| Symptom | Diagnostic path |
|---|---|
| Both new practice screens return 404 | Compare the compiled host and deployed OpenAPI paths using [check_practice_routes.py](../backend/scripts/check_practice_routes.py). Verify service root, revision and prefix. A summary-only 404 can mean no learner words for this owner. |
| Health is degraded or storage returns 503 | Check URI placeholders, DNS, Atlas network access and database selection. For TLS errors inspect [db._tls_options](../backend/app/db.py). SRV or explicitly TLS-enabled URIs use certifi unless overridden. Keep verification enabled. For authentication errors check the database user, percent-encoded credentials and authSource. Restart after configuration changes. |
| Login works but requests return 401 | Inspect the actual identity mode. Local sign-in supplies no Firebase token. In development check both bypass flags and absence of an Authorization header. In production provide a valid ID token. |
| Empty, invalid or rejected upload | 400 indicates missing bytes or unreadable duration, 413 indicates over 90 seconds, 415 indicates an unsupported MIME type. For 422 inspect field names, word syntax and guided plan constraints. |
| 409 on guided practice | Use the original scenario for follow-ups. Start a new session to change the plan. |
| 429 or quota-related 503 | Check the UTC allowance and Redis connectivity. Uncached summaries and reference audio share the same budget. |
| 502 from speech or coaching | Check network access, configured providers, timestamps, chat model and response validation. Missing provider configuration can return 503. A working Deepgram key alone cannot generate partner replies. |
| Text appears with no audio | Inspect Edge TTS connectivity, browser playback permission and device volume. Avoid resubmitting a successful turn just to recover audio. |
| Progress differs across devices | Compare the profile, browser origin and completed local records. The server list includes unfinished conversations with learner turns. No automatic reconciliation exists. |

### Remaining engineering challenges

- **Retries and partial writes.** Message pairs use `insert_many` without an application transaction. Ordinary turns have no idempotency key. A timeout after persistence can lead to duplicate turns. Simultaneous uncached summaries can consume multiple quota units.
- **Latency and memory.** Fallback STT can add another provider timeout. The route buffers uploads and base64 audio. Flutter allows 120 seconds for multipart send and 30 seconds for reading the response. The session GET calls lack explicit client timeouts.
- **Measurement quality.** Short answers magnify per-100-word rates. Punctuation and tokenization affect restarts and fillers. History scores use the raw mean WPM while summaries round it before scoring, allowing occasional differences near rounding boundaries.
- **Privacy and portability.** Local history contains examples from speech. Preference storage has no application encryption. Device loss or browser clearing can remove the only copy of a local profile.

## Roadmap

These proposals follow the project goals and the implementation gaps above. They are separate from the current API contract.

| Priority | Enhancement | Acceptance check |
|---|---|---|
| Before public launch | Firebase-backed Flutter AuthService, token refresh, explicit local-history migration and secure account recovery | Two accounts on separate devices can access only their own data. Expired and revoked credentials follow tested recovery paths. |
| Before public launch | Recording consent, retention policy, temporary-file cleanup, byte limits and verifiable deletion. If R2 is introduced, include its objects in the cascade. | A disposable account deletion test covers every configured store and reports partial failures. |
| Reliability | Add turn idempotency, coordinate summary generation, instrument stage timings and move more analytics off the reply path. Evaluate streamed audio. | Duplicate requests preserve one learner turn. Compare time to first audible reply and tail latency on representative networks. |
| Coaching | Add Hindi and Telugu explanations, evidence-backed pronunciation assessment and resume/project-driven HR interviews with separate delivery and substance scores. | Pydantic rejects malformed responses. Pronunciation requires provider evidence and explicit recording consent. HR feedback cites the learner's answer. |
| Learning and reach | Generate five-minute review drills, add offline lesson caching, sync progress and provision an iOS runner. | A learner can complete a cached drill offline and synchronize once without duplicate XP. Test microphone and playback on iOS hardware. |
| Quality | Expand Indian-English speech fixtures, test real MongoDB/Redis and Firebase integration in staging, and automate route checks before deployment. | A missing route, cross-owner read or score regression fails the release check. |
