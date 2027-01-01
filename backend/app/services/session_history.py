import logging

from pymongo.errors import PyMongoError

from app import db
from app.schemas.session_history import (
    ConversationMessage,
    SessionDetailResponse,
    SessionHistoryItem,
)
from app.services.disfluency import session_patterns
from app.services.errors import TurnProcessingError
from app.services.fluency import compute_fluency_score

logger = logging.getLogger(__name__)

MESSAGE_COLLECTION = "conversation_messages"
SESSION_HISTORY_LIMIT = 20
SESSION_COLLECTION = "conversation_sessions"


async def list_user_sessions(user_id: str) -> list[SessionHistoryItem]:
    if db.mongo_database is None:
        raise TurnProcessingError(
            "Session history is unavailable: MongoDB is not connected.",
            status_code=503,
        )

    pipeline = [
        {"$match": {"user_id": user_id, "role": "user"}},
        {"$sort": {"created_at": -1}},
        {
            "$group": {
                "_id": "$session_id",
                "scenario": {
                    "$first": {"$ifNull": ["$scenario", "casual_chat"]}
                },
                "turn_count": {"$sum": 1},
                "analysis": {"$push": {"$ifNull": ["$patterns", "$content"]}},
                "average_wpm": {"$avg": "$fluency.wpm"},
                "total_filler_words": {
                    "$sum": {"$ifNull": ["$fluency.filler_count", 0]}
                },
                "total_long_pauses": {
                    "$sum": {"$size": {"$ifNull": ["$fluency.long_pauses", []]}}
                },
                "total_words": {
                    "$sum": {"$ifNull": ["$transcript_word_count", 0]}
                },
                "last_active_at": {"$max": "$created_at"},
            }
        },
        {"$sort": {"last_active_at": -1}},
        {"$limit": SESSION_HISTORY_LIMIT},
    ]
    try:
        sessions = await db.mongo_database[MESSAGE_COLLECTION].aggregate(
            pipeline
        ).to_list(length=SESSION_HISTORY_LIMIT)
    except PyMongoError as exc:
        logger.exception("Unable to load session history")
        raise TurnProcessingError(
            "Session history is unavailable: check the MongoDB connection.",
            status_code=503,
        ) from exc

    items = [
        SessionHistoryItem(
            session_id=session["_id"],
            scenario=session.get("scenario") or "casual_chat",
            turn_count=int(session["turn_count"]),
            average_wpm=round(float(session.get("average_wpm") or 0), 2),
            fluency_score=compute_fluency_score(
                float(session.get("average_wpm") or 0),
                int(session.get("total_filler_words") or 0),
                int(session.get("total_long_pauses") or 0),
                int(session.get("total_words") or 0),
                sum(session_patterns(session.get("analysis", []))[0].values()),
            ),
            last_active_at=session["last_active_at"],
        )
        for session in sessions
    ]
    try:
        metadata = await db.mongo_database[SESSION_COLLECTION].find(
            {"user_id": user_id}
        ).sort("last_active_at", -1).limit(SESSION_HISTORY_LIMIT).to_list(
            length=SESSION_HISTORY_LIMIT
        )
    except PyMongoError as exc:
        logger.exception("Unable to load session metadata")
        raise TurnProcessingError(
            "Session history is unavailable: check the MongoDB connection.",
            status_code=503,
        ) from exc
    known = {item.session_id for item in items}
    for session in metadata:
        session_id = session.get("session_id")
        if not session_id or session_id in known:
            continue
        known.add(session_id)
        items.append(
            SessionHistoryItem(
                session_id=session_id,
                scenario=session.get("scenario") or "casual_chat",
                turn_count=0,
                average_wpm=0,
                fluency_score=0,
                last_active_at=session.get("last_active_at") or session["created_at"],
            )
        )
    items.sort(key=lambda item: item.last_active_at, reverse=True)
    return items[:SESSION_HISTORY_LIMIT]


async def get_user_session_detail(
    user_id: str, session_id: str
) -> SessionDetailResponse:
    """Return only messages and scorecard belonging to the verified owner."""
    if db.mongo_database is None:
        raise TurnProcessingError(
            "Session history is unavailable: MongoDB is not connected.",
            status_code=503,
        )
    try:
        session = await db.mongo_database[SESSION_COLLECTION].find_one(
            {"user_id": user_id, "session_id": session_id}
        )
        rows = await db.mongo_database[MESSAGE_COLLECTION].find(
            {"user_id": user_id, "session_id": session_id}
        ).sort([("created_at", 1), ("_id", 1)]).to_list(length=None)
    except PyMongoError as exc:
        logger.exception("Unable to load owned session detail")
        raise TurnProcessingError(
            "Session history is unavailable: check the MongoDB connection.",
            status_code=503,
        ) from exc

    if session is None and not rows:
        raise TurnProcessingError("Session not found.", status_code=404)
    messages = [
        ConversationMessage(
            role=row["role"], content=row["content"], created_at=row["created_at"]
        )
        for row in rows
        if row.get("role") in {"user", "assistant"}
        and isinstance(row.get("content"), str)
    ]
    scenario = (session or {}).get("scenario") or next(
        (row.get("scenario") for row in rows if row.get("scenario")),
        "casual_chat",
    )
    summary = None
    if any(message.role == "user" for message in messages):
        from app.services.session_summary import summarize_session

        try:
            summary = await summarize_session(user_id, session_id)
        except TurnProcessingError as exc:
            if exc.status_code != 404:
                raise
    return SessionDetailResponse(
        session_id=session_id,
        scenario=scenario,
        messages=messages,
        summary=summary,
    )
