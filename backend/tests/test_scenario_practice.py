import asyncio
import pytest
from fastapi.testclient import TestClient

import app.api.dependencies as dependencies
from app.main import app
from app.schemas.scenario_practice import ScenarioAssessment
from app.schemas.turn import WordTiming
from app.services import scenario_practice
from tests.test_turn import _wav_audio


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


def test_scenario_list_includes_text_and_picture_prompts():
    response = TestClient(app).get("/api/v1/scenarios")

    assert response.status_code == 200
    prompts = response.json()["prompts"]
    assert any(prompt["kind"] == "text" for prompt in prompts)
    pictures = [prompt for prompt in prompts if prompt["kind"] == "picture"]
    assert pictures
    assert all(prompt["image_url"] for prompt in pictures)
    assert all(prompt["guiding_question"] for prompt in prompts)


def test_scenario_evaluation_reuses_fluency_and_persists_metrics(monkeypatch):
    database = _Database()
    monkeypatch.setattr(scenario_practice.db, "mongo_database", database)

    async def quota(_user_id):
        return None

    async def transcribe(_audio, _filename, _content_type):
        return "Um, I would order soup.", [
            WordTiming(word="Um", start=0, end=0.25),
            WordTiming(word="I", start=0.3, end=0.5),
            WordTiming(word="would", start=0.6, end=0.9),
            WordTiming(word="order", start=1.0, end=1.3),
            WordTiming(word="soup", start=1.4, end=1.8),
        ]

    async def assess(_prompt, transcript):
        assert transcript == "Um, I would order soup."
        return ScenarioAssessment(
            relevance_score=90,
            feedback=["Mention one more detail about your order."],
        )

    monkeypatch.setattr(scenario_practice, "consume_turn_quota", quota)
    monkeypatch.setattr(scenario_practice, "transcribe_audio", transcribe)
    monkeypatch.setattr(scenario_practice, "_assess_relevance", assess)

    result = asyncio.run(
        scenario_practice.evaluate_scenario(
            "user-1",
            "ordering_food",
            b"audio",
            "response.wav",
            "audio/wav",
        )
    )

    assert result.transcript == "Um, I would order soup."
    assert result.fluency.filler_count == 1
    assert result.relevance_score == 90
    assert result.overall_score == round(
        (result.fluency_score + result.relevance_score) / 2
    )
    assert database.collection.documents[0]["user_id"] == "user-1"
    assert database.collection.documents[0]["duration_seconds"] == 1.8


def test_scenario_with_unknown_prompt_returns_not_found(monkeypatch):
    async def user():
        return {"uid": "user-1"}

    monkeypatch.setitem(app.dependency_overrides, dependencies.get_current_user, user)
    try:
        response = TestClient(app).post(
            "/api/v1/scenarios/evaluate",
            data={"prompt_id": "not-a-prompt"},
            files={"audio": ("answer.wav", _wav_audio(1), "audio/wav")},
        )
    finally:
        app.dependency_overrides.pop(dependencies.get_current_user, None)

    assert response.status_code == 404


def test_assessment_schema_rejects_empty_feedback():
    with pytest.raises(ValueError):
        ScenarioAssessment(relevance_score=50, feedback=[" "])
