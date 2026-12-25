"""Session-only graph. Share one quota-covered Groq extraction across agents."""
import re
from collections import Counter
from collections.abc import Callable
from typing import TypedDict

from langgraph.graph import END, START, StateGraph
from langgraph.runtime import Runtime

from app.schemas.grammar_coach import GrammarCoachResult
from app.schemas.speech_evaluation import Clarity, Delivery, Fluency, Grammar, Review, Vocabulary
from app.services.disfluency import HESITATION, TOKEN, session_patterns
from app.services.fluency import LONG_PAUSE_THRESHOLD_SECONDS


class State(TypedDict, total=False):
    totals: dict
    summary: dict
    language: GrammarCoachResult
    fluency: Fluency
    grammar: Grammar
    vocabulary: Vocabulary
    delivery: Delivery
    clarity: Clarity
    review: Review


async def extract(state: State, runtime: Runtime[Callable]):
    totals = state["totals"]
    scenario = totals.get("scenario")
    options = {"scenario": scenario} if scenario else {}
    return {"language": await runtime.context(totals["transcripts"], **options)}


def fluency_agent(state: State):
    summary = state["summary"]
    wpm = summary["average_wpm"]
    count = summary["total_long_pauses"]
    pauses = [p for group in state["totals"].get("pauses", []) for p in group]
    if not wpm:
        pace = "unknown"
    elif wpm < 100:
        pace = "slow"
    else:
        pace = "natural" if wpm <= 155 else "fast"
    return {"fluency": Fluency(
        wpm=wpm, pace=pace, pause_count=count, pauses=pauses,
        pauses_per_100_words=100 * count / summary["total_words"],
        confidence=1 if wpm and count == len(pauses) else 0.5,
    )}


def delivery_agent(state: State):
    totals = state["totals"]
    # Existing patterns include repeated runs and restarts around short asides.
    repetitions, openings = session_patterns(totals.get("analysis", totals["transcripts"]))
    counts = Counter()
    for group in totals.get("fillers", []):
        counts.update(group or {})
    return {"delivery": Delivery(
        fillers=counts, repetitions=repetitions, openings=openings,
        hesitations={k: n for k, n in counts.items() if HESITATION.fullmatch(k)},
        confidence=1 if counts.total() == state["summary"]["total_filler_words"] else 0.5,
    )}


def normalize(text: str) -> str:
    return " ".join(TOKEN.findall(text.casefold()))


def quoted(quote: str, turns: list[str]) -> bool:
    pattern = re.compile(r"(?<!\w)" + re.escape(quote) + r"(?!\w)")
    return bool(normalize(quote)) and any(pattern.search(turn) for turn in turns)


def grammar_agent(state: State):
    corrections = state["language"].grammar_upgrades
    turns = state["totals"]["transcripts"]
    supported = sum(quoted(c.original, turns) for c in corrections)
    return {"grammar": Grammar(
        corrections=corrections, confidence=supported / len(corrections) if corrections else 1,
    )}


def vocabulary_agent(state: State):
    tokens = Counter(
        word for turn in state["totals"]["transcripts"]
        for word in normalize(turn).split() if not HESITATION.fullmatch(word)
    )
    finding = state["language"].vocabulary
    return {"vocabulary": Vocabulary(
        unique_words=len(tokens), token_count=tokens.total(),
        repeated_words={w: n for w, n in tokens.items() if n > 1},
        finding=finding, confidence=finding.confidence if finding and tokens else 0,
    )}


def clarity_agent(state: State):
    scenario = state["totals"].get("scenario")
    finding = state["language"].clarity
    # Without scenario context only internal coherence can be assessed.
    confidence = finding.confidence if finding else 0
    return {"clarity": Clarity(
        scenario=scenario, finding=finding,
        confidence=confidence if scenario else min(confidence, 0.5),
    )}


def reviewer_agent(state: State):
    turns = state["totals"]["transcripts"]
    flow, delivery = state["fluency"], state["delivery"]
    flags, evidence, corrections, tips = [], [], [], []
    if flow.confidence < 1 or any(
        p.end - p.start <= LONG_PAUSE_THRESHOLD_SECONDS
        or round(p.end - p.start, 3) != p.duration for p in flow.pauses
    ):
        flags.append("unverified timing")
    if delivery.confidence < 1:
        flags.append("inconsistent filler counts")

    # Delivery owns these cues. Other agents cannot penalize them again.
    used = set()
    normalized = [f" {normalize(turn)} " for turn in turns]
    for phrase in [*delivery.fillers, *delivery.repetitions]:
        key = normalize(phrase)
        if not key or not any(f" {key} " in turn for turn in normalized):
            flags.append("unsupported delivery cue")
        elif key in used:
            flags.append("duplicate delivery penalty")
        else:
            evidence.append(phrase)
            used.add(key)

    def accept(source: str, quote: str) -> bool:
        key = normalize(quote)
        if not quoted(quote, turns):
            flags.append(f"unsupported {source}")
            return False
        if key in used:
            flags.append(f"duplicate {source} penalty")
            return False
        used.add(key)
        evidence.append(quote)
        return True

    for correction in state["grammar"].corrections:
        if correction.original == correction.improved:
            flags.append("unchanged correction")
        elif accept("grammar", correction.original):
            corrections.append(correction)

    for name in ("vocabulary", "clarity"):
        assessment = state[name]
        finding = assessment.finding
        if not finding or assessment.confidence <= 0.5:
            flags.append(f"unreliable {name}")
        elif accept(name, finding.evidence):
            tips.append(finding.tip)

    fallback = state["language"].coaching_tips
    selected = list(dict.fromkeys(tips + fallback))[:2]
    feedback = GrammarCoachResult(
        grammar_upgrades=corrections, coaching_tips=selected if len(selected) == 2 else fallback
    )
    confidence = min(
        state[name].confidence
        for name in ("fluency", "delivery", "grammar", "vocabulary", "clarity")
    )
    return {"review": Review(
        feedback=feedback, flags=flags, evidence=evidence,
        confidence=min(confidence, 0.5) if flags else confidence,
    )}


builder = StateGraph(State, context_schema=Callable)
builder.add_node("extract", extract)
builder.add_edge(START, "extract")
agents = [fluency_agent, delivery_agent, grammar_agent, vocabulary_agent, clarity_agent]
for agent in agents:
    builder.add_node(agent)
    builder.add_edge(START if agent in (fluency_agent, delivery_agent) else "extract", agent.__name__)
builder.add_node(reviewer_agent)
builder.add_edge([agent.__name__ for agent in agents], "reviewer_agent")
builder.add_edge("reviewer_agent", END)
evaluation_graph = builder.compile()
