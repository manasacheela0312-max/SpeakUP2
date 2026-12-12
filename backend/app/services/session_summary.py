import logging

from pymongo.errors import PyMongoError

from app import db
from app.schemas.session_summary import SessionSummaryResponse
from app.services.errors import TurnProcessingError
from app.services.fluency import compute_fluency_score
from app.services.grammar_coach import coach_session_transcripts

logger = logging.getLogger(__name__)

MESSAGE_COLLECTION = "conversation_messages"


async def summarize_session(
    user_id: str,
    session_id: str,
) -> SessionSummaryResponse:
    if db.mongo_database is None:
        raise TurnProcessingError(
            "Conversation storage is unavailable: MongoDB is not connected.",
            status_code=503,
        )

    pipeline = [
        {
            "$match": {
                "user_id": user_id,
                "session_id": session_id,
                "role": "user",
            }
        },
        {
            "$group": {
                "_id": None,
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
                "turn_count": {"$sum": 1},
                "transcripts": {"$push": "$content"},
            }
        },
    ]
    try:
        aggregated = await db.mongo_database[MESSAGE_COLLECTION].aggregate(
            pipeline
        ).to_list(length=1)
    except PyMongoError as exc:
        logger.exception("Unable to aggregate session fluency")
        raise TurnProcessingError(
            "Session summary is unavailable: check the MongoDB connection.",
            status_code=503,
        ) from exc

    totals = aggregated[0] if aggregated else {}
    summary = {
        "average_wpm": round(float(totals.get("average_wpm") or 0), 2),
        "total_filler_words": int(totals.get("total_filler_words") or 0),
        "total_long_pauses": int(totals.get("total_long_pauses") or 0),
        "turn_count": int(totals.get("turn_count") or 0),
        "total_words": int(totals.get("total_words") or 0),
    }
    coach_result = await coach_session_transcripts(totals.get("transcripts", []))

    return SessionSummaryResponse(
        session_id=session_id,
        average_wpm=summary["average_wpm"],
        fluency_score=compute_fluency_score(
            summary["average_wpm"],
            summary["total_filler_words"],
            summary["total_long_pauses"],
            summary["total_words"],
        ),
        total_filler_words=summary["total_filler_words"],
        total_long_pauses=summary["total_long_pauses"],
        turn_count=summary["turn_count"],
        grammar_upgrades=coach_result.grammar_upgrades,
        coaching_tips=coach_result.coaching_tips,
    )
