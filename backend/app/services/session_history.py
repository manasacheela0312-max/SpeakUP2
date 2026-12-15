import logging

from pymongo.errors import PyMongoError

from app import db
from app.schemas.session_history import SessionHistoryItem
from app.services.disfluency import session_patterns
from app.services.errors import TurnProcessingError
from app.services.fluency import compute_fluency_score

logger = logging.getLogger(__name__)

MESSAGE_COLLECTION = "conversation_messages"
SESSION_HISTORY_LIMIT = 20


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

    return [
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
