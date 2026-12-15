# SpeakUp coaching update

## Local setup

Run from the repository root in two terminals. Use a private local MongoDB instance and a development database. Debug builds on local web and desktop target 127.0.0.1 port 8000. Android debug defaults to the emulator host 10.0.2.2 and permits HTTP in debug only. Use an explicit reachable HTTPS origin for physical devices. Release builds and non-local web builds use the existing Render deployment unless SPEAKUP_API_URL is supplied at build time. An optional trailing /api/v1 is normalized. Rebuild after changing this value.

```sh
cd backend
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
python -m pytest -q
# Create backend/.env from .env.example if needed. Set GROQ_API_KEY there.
APP_ENV=development DEV_BYPASS_AUTH=true python -m uvicorn app.main:app --reload --host 127.0.0.1
```

```sh
cd frontend
flutter pub get
flutter analyze
flutter test
flutter run -d chrome --dart-define=SPEAKUP_API_URL=http://localhost:8000
```

Use HTTPS on devices. For an Android emulator, point the API override at a reachable backend. The checkout has no iOS runner. Microphone access requires permission and a secure browser context or localhost.

## Services and ownership

- Groq supplies Whisper transcription, partner questions and grammar feedback. DEEPGRAM_API_KEY enables the existing transcription fallback. Edge TTS needs network access and uses en-IN-NeerjaNeural. No pronunciation assessment service is configured.
- The existing API requires Firebase ID tokens outside development, Firebase Admin application default credentials, MongoDB and REDIS_URL. Set APP_ENV=production and DEV_BYPASS_AUTH=false. Keep the bypass on a private development machine only. The local Flutter account provider does not issue Firebase tokens. A production client needs a verified token provider before the authenticated features will work.
- In development bypass mode only, X-Development-Profile separates the random, device-local profile IDs. Anyone able to supply the same ID can impersonate that development profile. A valid bearer token takes precedence. Legacy anonymous development requests still use the shared ID. There is no automatic attribution or migration of that shared history.
- MongoDB conversation_messages contains transcripts, replies and turn metrics. Guided assistant messages carry the validated plan. A background task stores patterns on user messages. Missing patterns are recomputed on demand. The newest user message caches the validated session scorecard. A later user turn causes a fresh summary. No collection migration is required.
- The device keeps profile-scoped history, pronunciation events, progress and learning snapshots under speakup.v1.user.<id>. Older records without detailed metrics are excluded from weakness updates. The app rebuilds time-sensitive recommendations from recorded observations. These preferences are device-local and unencrypted. No cross-device sync is provided. Voice turns go to transcription services. Word recordings are held in memory only. Typed words go to the TTS service.
- The delete control clears the current user's MongoDB messages and derived local practice records. It preserves login, preferences and daily quota counters. The repository has no R2 storage integration. This does not erase external provider logs or other devices.

## API additions

All routes use the existing identity dependency. Openings, word requests, voice turns and new grammar evaluations consume the shared daily request quota. Replaying cached audio makes no request.

| Method | Path | Contract |
| --- | --- | --- |
| POST | /api/v1/conversations/start | JSON with session_id, scenario and optional level, focus, variation. Returns ai_reply_text and audio_base64. Continue with the existing multipart turn route using the same session ID and scenario. |
| POST | /api/v1/pronunciation | JSON such as {"word":"opportunity"}. Returns audio_base64 containing MP3 audio. Single English word up to 64 characters, including internal apostrophes or hyphens. |
| GET | /api/v1/sessions/{session_id}/summary | Adds total_words, filler_rate, filler_words, repetitions and openings. Empty or unknown sessions return 404. |
| DELETE | /api/v1/user/data | Removes the caller's conversation messages and cached analytics. Returns 204. Disabled for the shared development identity. |

## Interpreting progress

Fluency starts at 100 for speech with a positive word count. Deduct 0.6 per WPM outside 100–155 up to 30, then subtract fillers, gaps over 1.5 seconds and likely restarts per 100 words, capped at 40, 20 and 10 respectively. Round the result and clamp to 0–100. Session WPM is the mean of turn WPM. Repeated openings are coaching observations only. Context rules use transcript punctuation, interruptions, repeated spans and hesitation sounds. These are estimates and can miss deliberate emphasis or poorly punctuated speech.

Overall fluency averages saved session scores. Weekly time sums successful conversation recording durations over seven local dates, against seven times the daily goal. Streaks count consecutive local dates with completed conversations or word recordings, allowing yesterday as the most recent active day. Conversations earn 10 XP or 15 for guided practice. Recordings earn 3 XP per unique word per day. A drop of at least half from 5 or more fillers per 100 words earns 5 XP when both consecutive sessions contain at least 20 words.

Learning uses the last five scores for difficulty. Frequency counts affected sessions. Severity scales the measured event rate or pace deviation to 0–1. Persistent issues reset the next review to one day. Improvement advances through the configurable intervals in Learning (1, 2, 4, 7, 14 days). Guided requests send the focus, difficulty and variation. Grammar is grouped by the presence of coaching upgrades. Word review is learner-selected and kept separate from measured speech performance.

## Live checks with configured providers

1. Register two local profiles. In the first, open Practice and choose You lead. Record a response, listen to the reply and finish the scorecard.
2. Choose AI-led conversation. Verify an audible opening before touching the mic, respond and verify a relevant follow-up. Finish several sessions and check Progress for changing priorities and history.
3. Listen to a word, replay it, record it and compare. Mark it for review and confirm the recording contributes XP once per day. Playback alone earns none.
4. Switch profiles. Verify that scores, word history and recommendations belong to the selected profile. Test deletion only on disposable test data.


## Deployment and route checks

The Render service must contain the updated backend including new Python modules, with backend as its working directory. Start it with the existing environment variables and the following command.

```sh
uvicorn app.main:app --host 0.0.0.0 --port "$PORT"
```

A successful health check is insufficient. From backend, verify the running schema and POST handlers with either server URL.

```sh
python scripts/check_practice_routes.py http://127.0.0.1:8000
python scripts/check_practice_routes.py https://speakup-t4hy.onrender.com
```

Empty POSTs should return 401 or 422. A 404 means the deployment or prefix must be fixed. No voice data or valid practice request is sent. Real conversations require GROQ_API_KEY and MongoDB. A voice outage leaves conversation text available with an empty audio_base64 string. Word synthesis instead returns an error. PronunciationAssessor in app/services/pronunciation.py defines the optional provider interface. An assessment provider with word or phoneme evidence, credentials, explicit recording upload consent, validated upload handling and score storage are required before enabling assessment. No recordings are uploaded by word practice today.

The opt-in Chrome test exercises real TTS playback, device history, and replay from the Flutter screen. Run with the development server running and sound allowed for test gestures.

```sh
cd frontend
flutter test --platform chrome test/live_practice.dart
```
