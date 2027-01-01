import asyncio
import pytest

from app.schemas.reading_practice import ReadingPassage
from app.services.errors import TurnProcessingError
from app.services import reading_practice


class _Collection:
    def __init__(self):
        self.documents = []

    async def insert_one(self, document):
        self.documents.append(document)


class _Database:
    def __init__(self):
        self.collection = _Collection()

    def __getitem__(self, _name):
        return self.collection


def test_reading_passages_are_grouped_by_difficulty():
    passages = reading_practice.list_reading_passages()

    assert {passage.difficulty for passage in passages} == {
        "Easy",
        "Medium",
        "Hard",
    }
    assert all(passage.text for passage in passages)


def test_word_diff_marks_correct_incorrect_missed_and_extra_words():
    words, extras = reading_practice.compare_reading_words(
        "Maya planted fresh tomatoes today.",
        "Maya planted ripe tomatoes today slowly.",
    )

    assert [word.status for word in words] == [
        "correct",
        "correct",
        "incorrect",
        "correct",
        "correct",
    ]
    assert words[2].heard_word == "ripe"
    assert extras == ["slowly"]

    words, extras = reading_practice.compare_reading_words(
        "Maya planted fresh tomatoes today.",
        "Maya planted tomatoes.",
    )
    assert [word.status for word in words] == [
        "correct",
        "correct",
        "missed",
        "correct",
        "missed",
    ]
    assert extras == []


def test_text_evaluation_returns_accuracy_and_saves_attempt(monkeypatch):
    database = _Database()
    monkeypatch.setattr(reading_practice.db, "mongo_database", database)

    async def quota(_user_id):
        return None

    monkeypatch.setattr(reading_practice, "consume_turn_quota", quota)
    passage = ReadingPassage(
        id="passage",
        title="A garden",
        difficulty="Easy",
        text="Maya waters the garden.",
    )
    monkeypatch.setattr(
        reading_practice,
        "_PASSAGES_BY_ID",
        {passage.id: passage},
    )

    result = asyncio.run(
        reading_practice.evaluate_reading(
            "user-1",
            passage.id,
            None,
            None,
            "transcript.txt",
            "text/plain",
            "Maya waters garden.",
            3,
        )
    )

    assert result.accuracy_percent == 75
    assert result.wpm == 60
    assert result.missed_word_count == 1
    assert result.words[2].status == "missed"
    assert database.collection.documents[0]["accuracy_percent"] == 75


def test_text_evaluation_requires_a_transcript_or_audio(monkeypatch):
    monkeypatch.setattr(reading_practice.db, "mongo_database", object())
    with pytest.raises(TurnProcessingError) as error:
        asyncio.run(
            reading_practice.evaluate_reading(
                "user-1",
                "easy-garden",
                None,
                None,
                "transcript.txt",
                "text/plain",
                None,
                None,
            )
        )
    assert error.value.status_code == 422
