# SpeakUp – Project Context & Coding Agent Instructions

## 1. Product Overview
SpeakUp is a cross-platform (Android, iOS, Web) voice-first AI spoken-English and mock HR interview coach built for Indian college students and job-seekers.
- **Core Loop:** User records voice -> Backend transcribes audio (preserving filler words like "um", "uh", pauses) -> Conversational Partner Agent replies in 2 sentences ending with a question (no mid-conversation grammar lecturing) -> TTS streams audio reply immediately -> Async Feedback Agent evaluates fluency, WPM, filler rate, pauses, and grammar with explanations in English, Hindi, or Telugu.
- **Key Features:** Goal onboarding, practice scenarios (HR screening, college viva, office standup, ordering food), resume/project-driven Mock HR interviews (Delivery vs. Substance dual scorecard), spaced-repetition daily 5-minute drills from past mistakes, offline lesson caching, streaks/XP, and strict privacy/consent/deletion controls.

## 2. Repository Structure & Tech Stack
- `frontend/`: Flutter (Dart) cross-platform app (Android, iOS, Web). Uses Drift/SQLite for offline caching and Firebase Auth.
- `backend/`: Python 3.11+ **FastAPI** server with async endpoints, Pydantic v2 validation, Motor (async MongoDB Atlas), Redis (rate-limiting/quotas), Cloudflare R2 (temporary audio storage), Firebase Admin SDK (JWT verification), STT (Azure Speech / Whisper / Deepgram), LLM (Gemini / Groq), and TTS (Azure Speech).
- `docs/`: `API_CONTRACT.md` and architecture notes.

## 3. Strict Engineering & Guardrail Rules
1. **Do NOT Touch `frontend/` Unless Explicitly Asked:** The frontend is maintained by a teammate. When working in `backend/`, keep all changes strictly inside `backend/` and `docs/`.
2. **Low-Latency Voice Pipeline:** Never block `POST /api/v1/turn` (or WebSocket voice turns) on feedback analytics, grammar grading, or R2 audio uploads. Return the Partner Agent reply + TTS audio first; run analytics, grammar evaluation, and storage as FastAPI `BackgroundTasks`.
3. **Strict Structured Outputs:** All AI evaluation responses (grammar fixes, Hindi/Telugu explanations, HR substance scores, daily drills) must be validated with **Pydantic models** so malformed LLM JSON never reaches the client.
4. **Anti-Hallucination & Tone Guardrails:**
   - Partner Agent: Max 2 sentences, must end with a follow-up question, encouraging tone, never breaks persona or corrects grammar during live conversation.
   - Feedback Agent: Max 3 corrections per turn; skip false positives; generate natural conversational Hindi/Telugu (Hinglish/Tenglish friendly, not overly formal textbook translations).
   - Pronunciation: Rely on STT word/phoneme confidence scores—never guess pronunciation from plain text alone.
5. **Security & FinOps:** Enforce Firebase Auth JWT verification, audio MIME-type/duration validation (max 90s), Redis per-user daily quotas before calling paid AI APIs, and full cascading deletion (`DELETE /api/v1/user/data`) across MongoDB and Cloudflare R2.
6. **Code Style & Verification:**
   - Use async/await for all I/O (`httpx`, `motor`, `redis.asyncio`).
   - Keep routes thin (`app/api/routes/`), business/AI logic in `app/services/`, prompts in `app/prompts/`, and schemas in `app/schemas/`.
   - Always include runnable `pytest` tests or exact curl/Swagger verification steps after creating or editing endpoints.