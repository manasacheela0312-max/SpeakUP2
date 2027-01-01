import logging

from pymongo.errors import PyMongoError

from app import db
from app.schemas.session_summary import SessionSummaryResponse
from app.services.errors import TurnProcessingError
from app.services.fluency import compute_fluency_score
from app.services.grammar_coach import coach_session_transcripts
from app.services.quota import consume_turn_quota
from app.services.speech_evaluation import evaluation_graph

logger = logging.getLogger(__name__)

MESSAGE_COLLECTION = "conversation_messages"
PRACTICE_COLLECTIONS = (
    MESSAGE_COLLECTION,
    "conversation_sessions",
    "scenario_attempts",
    "reading_attempts",
)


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
        {"$sort": {"created_at": 1, "_id": 1}},
        {
            "$group": {
                "latest": {"$last": "$_id"},
                "scorecard": {"$last": "$scorecard"},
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
                "analysis": {"$push": {"$ifNull": ["$patterns", "$content"]}},
                "transcripts": {"$push": "$content"},
                "scenario": {"$last": "$scenario"},
                "pauses": {"$push": {"$ifNull": ["$fluency.long_pauses", []]}},
                "fillers": {"$push": "$fluency.filler_words"},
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
    if not summary["total_words"]:
        raise TurnProcessingError("Speak at least once to get a scorecard.", 404)
    cached = totals.get("scorecard")
    if cached and cached.get("turn_count") == summary["turn_count"]:
        return SessionSummaryResponse.model_validate(cached)
    await consume_turn_quota(user_id)
    evaluation = await evaluation_graph.ainvoke(
        {"totals": totals, "summary": summary}, context=coach_session_transcripts
    )
    delivery = evaluation["delivery"]
    coach_result = evaluation["review"].feedback

    result = SessionSummaryResponse(
        session_id=session_id,
        average_wpm=summary["average_wpm"],
        fluency_score=compute_fluency_score(
            summary["average_wpm"],
            summary["total_filler_words"],
            summary["total_long_pauses"],
            summary["total_words"],
            sum(delivery.repetitions.values()),
        ),
        total_filler_words=summary["total_filler_words"],
        total_long_pauses=summary["total_long_pauses"],
        turn_count=summary["turn_count"],
        total_words=summary["total_words"],
        filler_rate=round(100 * summary["total_filler_words"] / summary["total_words"], 2),
        filler_words=delivery.fillers,
        repetitions=delivery.repetitions,
        openings=delivery.openings,
        grammar_upgrades=coach_result.grammar_upgrades,
        coaching_tips=coach_result.coaching_tips,
    )
    # A new turn naturally invalidates the cache. Never upsert a deleted message.
    try:
        await db.mongo_database[MESSAGE_COLLECTION].update_one(
            {"_id": totals["latest"], "user_id": user_id, "session_id": session_id},
            {"$set": {"scorecard": result.model_dump()}},
        )
    except PyMongoError as exc:
        raise TurnProcessingError("Unable to save your scorecard. Please retry.", 503) from exc
    return result


async def delete_practice_data(user_id: str) -> None:
    if db.mongo_database is None:
        raise TurnProcessingError("Conversation storage unavailable.", 503)
    try:
        users = db.mongo_database["users"]
        # Invalidate stale clients before clearing data. A failed cleanup is
        # resumable and must never be acknowledged as a successful deletion.
        await users.update_one(
            {"_id": user_id},
            {"$inc": {"generation": 1, "revision": 1}, "$set": {"clearing": True},
             "$unset": {"progress": ""}},
        )
        for collection in PRACTICE_COLLECTIONS:
            await db.mongo_database[collection].delete_many({"user_id": user_id})
        await users.update_one({"_id": user_id}, {"$unset": {"clearing": ""}})
    except PyMongoError as exc:
        raise TurnProcessingError("Could not delete practice history.", 503) from exc
