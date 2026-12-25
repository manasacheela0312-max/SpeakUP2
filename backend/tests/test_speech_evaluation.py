import asyncio

import pytest

from app.schemas.grammar_coach import GrammarCoachResult
from app.services.speech_evaluation import evaluation_graph


def finding(quote, confidence=0.9):
    return dict(evidence=quote, confidence=confidence, observation="Clear example.",
                tip=f"Expand on {quote}.")


def evaluate(**overrides):
    turns = ["Um, I built, I built a good tool.", "It save time."]
    pause = {"start": 1.0, "end": 3.0, "duration": 2.0}
    correction = dict(original="It save", improved="It saves", reason="Agreement")
    data = dict(grammar_upgrades=[correction], coaching_tips=["One", "Two"],
                vocabulary=finding("good"), clarity=finding("a good tool"))
    data.update(overrides)
    calls = []

    async def coach(transcripts, *, scenario):
        calls.append((transcripts, scenario))
        return GrammarCoachResult.model_validate(data)

    state = {
        "totals": {"transcripts": turns, "scenario": "hr_screening",
                   "pauses": [[pause], []], "fillers": [{"um": 1}, {}]},
        "summary": {"total_long_pauses": 1, "average_wpm": 155,
                    "total_words": 11, "total_filler_words": 1},
    }
    result = asyncio.run(evaluation_graph.ainvoke(state, context=coach))
    assert calls == [(turns, "hr_screening")]
    return result


def test_six_agents_share_evidence_and_one_coaching_call():
    result = evaluate()
    assert result["fluency"].pace == "natural"
    assert result["fluency"].pauses[0].duration == 2
    assert result["delivery"].hesitations == {"um": 1}
    assert result["delivery"].repetitions == {"I built": 1}
    assert result["vocabulary"].repeated_words == {"i": 2, "built": 2}
    assert result["vocabulary"].unique_words == 8
    assert result["clarity"].scenario == "hr_screening"
    review = result["review"]
    assert review.flags == []
    assert review.confidence == 0.9
    assert review.feedback.grammar_upgrades == result["grammar"].corrections
    assert review.feedback.coaching_tips == ["Expand on good.", "Expand on a good tool."]


def test_reviewer_suppresses_unsupported_and_duplicate_feedback():
    review = evaluate(
        vocabulary=finding("I built"), clarity=finding("invented"),
        grammar_upgrades=[dict(original="save time", improved="saves time", reason="Agreement"),
                          dict(original="save time", improved="saved time", reason="Tense"),
                          dict(original="he went", improved="he goes", reason="Tense")],
    )["review"]
    assert len(review.feedback.grammar_upgrades) == 1
    assert review.feedback.coaching_tips == ["One", "Two"]
    assert set(review.flags) == {"duplicate vocabulary penalty", "unsupported clarity",
                                 "duplicate grammar penalty", "unsupported grammar"}


@pytest.mark.parametrize("confidence", [0.2, 1.1, "high"])
def test_unreliable_or_malformed_finding_falls_back_without_losing_other_agent(confidence):
    result = evaluate(clarity=finding("tool", confidence))
    assert "unreliable clarity" in result["review"].flags
    assert result["review"].feedback.coaching_tips == ["Expand on good.", "One"]


def test_session_uses_reviewed_feedback_and_original_score(monkeypatch):
    from unittest.mock import AsyncMock, Mock

    from app.services import session_summary
    from app.services.fluency import compute_fluency_score

    row = {
        "latest": "row", "scenario": "hr_screening", "turn_count": 1,
        "transcripts": ["Um, I built, I built a good tool for my class."],
        "analysis": [{"repetitions": {"I built": 1}, "openings": {}}],
        "total_words": 11, "average_wpm": 96, "total_filler_words": 1,
        "fillers": [{"um": 1}], "total_long_pauses": 1,
        "pauses": [[{"start": 2, "end": 4, "duration": 2}]],
    }
    collection = Mock()
    collection.aggregate.return_value.to_list = AsyncMock(return_value=[row])
    collection.update_one = AsyncMock()
    monkeypatch.setattr(session_summary.db, "mongo_database", {"conversation_messages": collection})
    quota = AsyncMock()
    monkeypatch.setattr(session_summary, "consume_turn_quota", quota)
    coach = AsyncMock(return_value=GrammarCoachResult(
        grammar_upgrades=[], coaching_tips=["First", "Second"],
        vocabulary=finding("good tool"), clarity=finding("my class"),
    ))
    monkeypatch.setattr(session_summary, "coach_session_transcripts", coach)
    result = asyncio.run(session_summary.summarize_session("user", "session"))
    coach.assert_awaited_once_with(row["transcripts"], scenario="hr_screening")
    quota.assert_awaited_once_with("user")
    assert result.coaching_tips == ["Expand on good tool.", "Expand on my class."]
    assert result.fluency_score == compute_fluency_score(96, 1, 1, 11, 1)
    assert collection.update_one.await_args.args[1] == {"$set": {"scorecard": result.model_dump()}}
