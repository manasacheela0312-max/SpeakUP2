import re
from collections import Counter

from app.schemas.turn import FluencyMetrics, LongPause, WordTiming

FILLER_WORDS = {
    "um",
    "uh",
    "ah",
    "uhh",
    "umm",
    "actually",
    "basically",
    "like",
}
WORD_PATTERN = re.compile(r"\b[\w']+\b")
LONG_PAUSE_THRESHOLD_SECONDS = 1.5


def compute_fluency_score(
    average_wpm: float,
    total_filler_words: int,
    total_long_pauses: int,
    total_words: int,
) -> int:
    if total_words <= 0:
        return 0

    pace_penalty = 0.0
    if average_wpm < 100:
        pace_penalty = min(30.0, (100 - average_wpm) * 0.6)
    elif average_wpm > 155:
        pace_penalty = min(30.0, (average_wpm - 155) * 0.6)

    filler_ratio = total_filler_words / total_words if total_words > 0 else 0
    filler_penalty = min(40.0, max(0.0, filler_ratio * 100))
    pause_penalty = min(30.0, max(0, total_long_pauses) * 5.0)
    return max(0, min(100, round(100 - pace_penalty - filler_penalty - pause_penalty)))


def analyze_fluency(
    transcript: str,
    word_timings: list[WordTiming],
) -> FluencyMetrics:
    filler_counts: Counter[str] = Counter()
    tokens = [match.group(0).lower() for match in WORD_PATTERN.finditer(transcript)]
    index = 0
    while index < len(tokens):
        if tokens[index] == "you" and index + 1 < len(tokens) and tokens[index + 1] == "know":
            filler_counts["you know"] += 1
            index += 2
            continue
        if tokens[index] in FILLER_WORDS:
            filler_counts[tokens[index]] += 1
        index += 1

    wpm = 0.0
    if word_timings:
        spoken_span = word_timings[-1].end - word_timings[0].start
        if spoken_span > 0:
            wpm = round(len(word_timings) * 60 / spoken_span, 2)

    if wpm < 100:
        pace_label = "slow"
    elif wpm <= 155:
        pace_label = "natural"
    else:
        pace_label = "fast"

    long_pauses = []
    for previous, current in zip(word_timings, word_timings[1:]):
        gap = current.start - previous.end
        if gap > LONG_PAUSE_THRESHOLD_SECONDS:
            long_pauses.append(
                LongPause(
                    start=previous.end,
                    end=current.start,
                    duration=round(gap, 3),
                )
            )

    return FluencyMetrics(
        wpm=wpm,
        pace_label=pace_label,
        filler_count=sum(filler_counts.values()),
        filler_words=dict(filler_counts),
        long_pauses=long_pauses,
    )
