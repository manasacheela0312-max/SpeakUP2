from app.schemas.turn import WordTiming
from app.services.fluency import analyze_fluency


def test_wpm_uses_total_span_of_word_timestamps() -> None:
    result = analyze_fluency(
        "Hello there",
        [
            WordTiming(word="Hello", start=2.0, end=2.4),
            WordTiming(word="there", start=2.6, end=3.2),
        ],
    )

    assert result.wpm == 100
    assert result.pace_label == "natural"


def test_filler_detection_counts_hesitation_tokens_and_phrases() -> None:
    result = analyze_fluency(
        "Um, uh, ah, uhh, umm, actually, basically, like, you know, you know.",
        [],
    )

    assert result.filler_count == 10
    assert result.filler_words == {
        "um": 1,
        "uh": 1,
        "ah": 1,
        "uhh": 1,
        "umm": 1,
        "actually": 1,
        "basically": 1,
        "like": 1,
        "you know": 2,
    }


def test_long_pauses_only_include_gaps_greater_than_one_point_five_seconds() -> None:
    result = analyze_fluency(
        "One two three",
        [
            WordTiming(word="One", start=0, end=0.4),
            WordTiming(word="two", start=2.0, end=2.3),
            WordTiming(word="three", start=3.8, end=4.0),
        ],
    )

    assert len(result.long_pauses) == 1
    assert result.long_pauses[0].start == 0.4
    assert result.long_pauses[0].end == 2.0
    assert result.long_pauses[0].duration == 1.6
