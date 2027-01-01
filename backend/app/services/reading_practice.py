import logging
import re
from datetime import UTC, datetime
from difflib import SequenceMatcher

from bson import ObjectId
from pymongo.errors import PyMongoError

from app import db
from app.schemas.reading_practice import (
    ComparedWord,
    ReadingEvaluationResponse,
    ReadingPassage,
)
from app.services.errors import TurnProcessingError
from app.services.quota import consume_turn_quota
from app.services.stt import transcribe_audio

logger = logging.getLogger(__name__)

READING_COLLECTION = "reading_attempts"
_WORD_PATTERN = re.compile(r"[^\W_]+(?:['’][^\W_]+)*", re.UNICODE)

READING_PASSAGES = [
    ReadingPassage(
        id="easy-garden",
        title="A small garden",
        difficulty="Easy",
        text=(
            "Maya planted tomatoes beside the kitchen window. Each morning, "
            "she watered the soil and watched new leaves grow. Soon, the family "
            "picked fresh tomatoes for lunch."
        ),
    ),
    ReadingPassage(
        id="easy-library",
        title="The library visit",
        difficulty="Easy",
        text=(
            "After school, Arun walked to the library with his sister. They "
            "chose a storybook and sat near a sunny window. On the way home, "
            "they talked about their favourite character."
        ),
    ),
    ReadingPassage(
        id="medium-teamwork",
        title="A team project",
        difficulty="Medium",
        text=(
            "The college team had only one week to prepare its presentation. "
            "Rather than divide the work without a plan, each student shared "
            "their strengths and agreed on a clear deadline. Their final talk "
            "was confident because everyone had practised together."
        ),
    ),
    ReadingPassage(
        id="medium-rain",
        title="An unexpected shower",
        difficulty="Medium",
        text=(
            "The afternoon sky turned dark just as the commuters left the "
            "station. A tea seller offered shelter beneath his awning, and "
            "strangers made room for one another. When the rain slowed, the "
            "street felt quieter and the air smelled fresh."
        ),
    ),
    ReadingPassage(
        id="hard-learning",
        title="Learning through practice",
        difficulty="Hard",
        text=(
            "Fluent communication is rarely the result of memorising perfect "
            "sentences. It develops through deliberate practice: organising "
            "ideas, noticing how listeners respond, and trying again with "
            "greater clarity. Small, consistent improvements can make difficult "
            "conversations feel natural over time."
        ),
    ),
    ReadingPassage(
        id="hard-city",
        title="Designing a thoughtful city",
        difficulty="Hard",
        text=(
            "A well-designed city makes everyday choices easier without "
            "drawing attention to its infrastructure. Reliable public transport, "
            "shaded footpaths, and accessible public spaces connect people to "
            "opportunities while reducing unnecessary travel. These benefits "
            "depend on listening to residents as carefully as engineers."
        ),
    ),
]

_PASSAGES_BY_ID = {passage.id: passage for passage in READING_PASSAGES}


def list_reading_passages() -> list[ReadingPassage]:
    return READING_PASSAGES


def compare_reading_words(target_text: str, heard_text: str) -> tuple[
    list[ComparedWord], list[str]
]:
    target_words = _WORD_PATTERN.findall(target_text)
    heard_words = _WORD_PATTERN.findall(heard_text)
    target_normalized = [word.casefold().replace("’", "'") for word in target_words]
    heard_normalized = [word.casefold().replace("’", "'") for word in heard_words]
    comparison: list[ComparedWord | None] = [None] * len(target_words)
    extras: list[str] = []

    matcher = SequenceMatcher(
        a=target_normalized,
        b=heard_normalized,
        autojunk=False,
    )
    for operation, target_start, target_end, heard_start, heard_end in matcher.get_opcodes():
        if operation == "equal":
            for target_index, heard_index in zip(
                range(target_start, target_end),
                range(heard_start, heard_end),
            ):
                comparison[target_index] = ComparedWord(
                    target_word=target_words[target_index],
                    status="correct",
                    heard_word=heard_words[heard_index],
                )
        elif operation == "replace":
            paired = min(target_end - target_start, heard_end - heard_start)
            for offset in range(paired):
                target_index = target_start + offset
                heard_index = heard_start + offset
                comparison[target_index] = ComparedWord(
                    target_word=target_words[target_index],
                    status="incorrect",
                    heard_word=heard_words[heard_index],
                )
            for target_index in range(target_start + paired, target_end):
                comparison[target_index] = ComparedWord(
                    target_word=target_words[target_index],
                    status="missed",
                )
            extras.extend(heard_words[heard_start + paired : heard_end])
        elif operation == "delete":
            for target_index in range(target_start, target_end):
                comparison[target_index] = ComparedWord(
                    target_word=target_words[target_index],
                    status="missed",
                )
        elif operation == "insert":
            extras.extend(heard_words[heard_start:heard_end])

    words = [
        item
        if item is not None
        else ComparedWord(target_word=target_words[index], status="missed")
        for index, item in enumerate(comparison)
    ]
    return words, extras


async def evaluate_reading(
    user_id: str,
    passage_id: str | None,
    target_text: str | None,
    audio_bytes: bytes | None,
    filename: str,
    content_type: str,
    transcribed_text: str | None,
    duration_seconds: float | None,
) -> ReadingEvaluationResponse:
    if passage_id:
        passage = _PASSAGES_BY_ID.get(passage_id)
        if passage is None:
            raise TurnProcessingError("Unknown reading passage.", status_code=404)
        target_text = passage.text
    if not target_text or not target_text.strip():
        raise TurnProcessingError(
            "Provide a passage_id or target_text.",
            status_code=422,
        )
    if len(target_text) > 6000:
        raise TurnProcessingError("Target text is too long.", status_code=413)
    if not audio_bytes and not (transcribed_text and transcribed_text.strip()):
        raise TurnProcessingError(
            "Provide an audio recording or transcribed_text.",
            status_code=422,
        )
    if db.mongo_database is None:
        raise TurnProcessingError(
            "Practice storage is unavailable: MongoDB is not connected.",
            status_code=503,
        )

    await consume_turn_quota(user_id)
    word_timings = []
    if transcribed_text and transcribed_text.strip():
        transcript = transcribed_text.strip()
    else:
        transcript, word_timings = await transcribe_audio(
            audio_bytes or b"",
            filename,
            content_type,
        )

    words, extra_words = compare_reading_words(target_text, transcript)
    correct_count = sum(word.status == "correct" for word in words)
    mispronounced_count = sum(word.status == "incorrect" for word in words)
    missed_word_count = sum(word.status == "missed" for word in words)
    accuracy = round(100 * correct_count / len(words), 2) if words else 0.0
    measured_seconds = duration_seconds or (
        max(0.0, word_timings[-1].end - word_timings[0].start)
        if word_timings
        else 0.0
    )
    spoken_count = len(_WORD_PATTERN.findall(transcript))
    wpm = (
        round(spoken_count * 60 / measured_seconds, 2)
        if measured_seconds > 0
        else 0.0
    )
    attempt_id = ObjectId()
    result = ReadingEvaluationResponse(
        session_id=f"reading_{attempt_id}",
        passage_id=passage_id,
        transcript=transcript,
        words=words,
        extra_words=extra_words,
        accuracy_percent=accuracy,
        wpm=wpm,
        mispronounced_count=mispronounced_count,
        missed_word_count=missed_word_count,
        total_issue_count=mispronounced_count + missed_word_count + len(extra_words),
    )
    try:
        await db.mongo_database[READING_COLLECTION].insert_one(
            {
                "_id": attempt_id,
                "user_id": user_id,
                "passage_id": passage_id,
                "wpm": wpm,
                "accuracy_percent": accuracy,
                "total_words": len(words),
                "issue_count": result.total_issue_count,
                "missed_words": result.missed_word_count,
                "mispronounced_words": result.mispronounced_count,
                "duration_seconds": measured_seconds,
                "created_at": datetime.now(UTC),
            }
        )
    except PyMongoError as exc:
        logger.exception("Unable to save reading practice result")
        raise TurnProcessingError(
            "Unable to save your reading result. Please retry.",
            status_code=503,
        ) from exc
    return result
