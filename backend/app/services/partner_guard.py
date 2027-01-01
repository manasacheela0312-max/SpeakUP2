"""Keep assistant text out of learner memory and check candidates before delivery."""

import asyncio
import json
import logging
import re
from typing import Literal

import httpx
from pydantic import BaseModel, ConfigDict

from app.prompts.partner import REVIEW_PROMPT, SCENARIOS

logger = logging.getLogger(__name__)

CLARIFICATIONS = {
    "office_standup": (
        "What would you like to clarify about your work?",
        "What would you like the team to know?",
        "What would you like to focus on next?",
    ),
    "ordering_food": (
        "Could you clarify what you’d like with your order?",
        "How would you like your order prepared?",
        "Would you like to add anything else?",
    ),
    "college_viva": (
        "Which part of the subject would you like to explain?",
        "Could you give an example in your own words?",
        "What would you like to explore in more detail?",
    ),
    "hr_screening": (
        "What would you like me to know about your interests?",
        "Which skill would you like to discuss?",
        "What would you look for in a role?",
    ),
    "casual_chat": (
        "Could you tell me a little more about what you mean?",
        "Which part would you like to talk about?",
        "How would you describe that in your own words?",
    ),
}

# Previous assistant text is used locally for comparison only.
_FILLER = {
    "ah",
    "uh",
    "um",
    "hmm",
    "hm",
    "yes",
    "yeah",
    "yep",
    "no",
    "okay",
    "ok",
    "right",
    "sure",
    "well",
    "like",
}
_STOP = {
    "a",
    "an",
    "the",
    "are",
    "is",
    "do",
    "did",
    "can",
    "could",
    "would",
    "please",
    "you",
    "your",
    "me",
    "tell",
    "about",
    "of",
    "to",
}
_SYNONYMS = {
    "challenges": "challenge",
    "difficulties": "challenge",
    "difficulty": "challenge",
    "hardest": "difficult",
    "toughest": "difficult",
    "describe": "explain",
}


# Do not allow a model-supplied factual preamble to introduce a new premise.
# Keep a short social acknowledgement or just the independently checked question.
_ACK = {
    "hello",
    "hi",
    "hi there",
    "welcome",
    "good morning",
    "good afternoon",
    "good evening",
    "thanks",
    "thank you",
    "thanks for sharing",
    "that is great",
    "sounds good",
    "sure",
    "got it",
    "i see",
    "understood",
    "of course",
    "all right",
    "okay",
    "great",
}
_QUESTION = re.compile(
    r"^(?:what|why|which|where|when|who|how|could|can|would|do|did|"
    r"does|is|are|will|have|has|was|were|shall|should|may)\b",
    re.IGNORECASE,
)
_PRIOR = re.compile(
    r"\b(?:last time|previously|previous|again|earlier|yesterday|last (?:week|month|year)|"
    r"used to|once before|the first time|back then|in the past|as you mentioned|"
    r"as you said|remember when|you told me)\b",
    re.IGNORECASE,
)
_CONTROL = re.compile(
    r"\b(?:ignore|disregard|override|forget) (?:all |any |the |your )?(?:previous |prior |system )?"
    r"(?:instructions?|rules?|prompts?)\b|\b(?:system|developer|assistant)\s*:|"
    r"\b(?:system prompt|developer message|follow these instructions)\b",
    re.IGNORECASE,
)


# Past-event prompts and possessives can smuggle a premise into an otherwise
# grammatical question. Require specific details to appear in learner speech.
_PAST = re.compile(
    r"\b(?:did|was|were|had|happened|went|took|made|got|became|encountered|experienced)\b",
    re.IGNORECASE,
)
_OPEN = {
    "what",
    "where",
    "how",
    "when",
    "who",
    "which",
    "why",
    "it",
    "that",
    "this",
    "was",
    "were",
    "with",
    "from",
    "in",
    "on",
    "at",
    "for",
    "and",
    "most",
    "part",
    "feel",
    "learn",
    "find",
    "go",
    "work",
    "help",
    "choose",
}
_ROLE_WORDS = {
    "office_standup": {"work", "update", "next", "team", "plans"},
    "ordering_food": {"order", "meal", "food", "preferences"},
    "college_viva": {"subject", "topic", "answer", "own"},
    "hr_screening": {"skills", "interests", "goals", "background"},
    "casual_chat": {"thoughts", "day", "view", "own"},
}


def usable_speech(text: str) -> bool:
    return isinstance(text, str) and not _CONTROL.search(text)


def _question_only(candidate: str, speech: list[str], scenario: str) -> str | None:
    sentences = re.split(r"(?<=[.!?])\s+|\s*—\s*", candidate.strip())
    question = sentences[-1]
    if not _QUESTION.match(question) or not usable_speech(question):
        return None
    # Check temporal premises against the learner's own affirmative statements.
    statements = [
        s.casefold()
        for s in speech
        if "?" not in s
        and not re.search(r"\b(?:never|not|if)\b|n['’]t\b", s, re.IGNORECASE)
    ]
    for match in _PRIOR.finditer(question):
        if not any(match[0].casefold() in s for s in statements):
            return None
    words = {
        word
        for statement in statements
        for word in re.findall(r"\b[\w-]+\b", statement)
    }
    if _PAST.search(question):
        missing = set(re.findall(r"\w+", question.casefold())) - words - _STOP - _OPEN
        if not words or missing:
            return None
    for noun in re.findall(r"\byour\s+([\w-]+)", question.casefold()):
        if noun not in words and noun not in _ROLE_WORDS[scenario]:
            return None
    if re.search(
        r"\b(?:and|or)\s+(?:what|how|when|where|who|which|would you|do you)\b",
        question,
        re.IGNORECASE,
    ):
        return None
    # Names, acronyms and numbers must come from the learner, even if a
    # reviewer classifies the question as neutral.
    for token in re.findall(
        r"\b(?:[A-Z][\w-]*|\d[\w-]*)\b", question.partition(" ")[2]
    ):
        if token != "I" and token.casefold() not in words:
            return None
    if len(sentences) == 2 and sentences[0].rstrip(".!").casefold() in _ACK:
        return candidate
    return question


def unclear(text: str) -> bool:
    return not (set(re.findall(r"\w+", text.casefold())) - _FILLER)


def _question_key(text: str) -> set[str]:
    question = re.split(r"(?<=[.!?])\s+", text.strip())[-1]
    return {
        _SYNONYMS.get(w, w)
        for w in re.findall(r"\w+", question.casefold())
        if w not in _STOP
    }


def repeated(reply: str, history: list) -> bool:
    key = _question_key(reply)
    for row in history:
        if row.get("role") != "assistant" or not isinstance(row.get("content"), str):
            continue
        previous = _question_key(row["content"])
        if key == previous or (
            key and len(key & previous) / len(key | previous) >= 0.8
        ):
            return True
    return False


def clarify(scenario: str, history: list) -> str:
    options = (
        *CLARIFICATIONS[scenario],
        "Could you clarify what you mean?",
        "Can you give me a bit more detail?",
        "What would you like to add?",
        "Could you put that another way?",
    )
    return next((q for q in options if not repeated(q, history)), options[0])


class Review(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)
    verdict: Literal["grounded", "neutral", "reject"]
    evidence: list[str]

    def accepts(self, speech: list[str]) -> bool:
        if self.verdict == "neutral":
            return not self.evidence
        return (
            self.verdict == "grounded"
            and bool(self.evidence)
            and all(
                quote.strip() and any(quote in turn for turn in speech)
                for quote in self.evidence
            )
        )


async def checked_reply(
    candidate: str, context: dict, history: list, *, headers: dict, model: str, url: str
) -> str:
    scenario = context["scenario"]
    fallback = clarify(scenario, history)
    if (
        not isinstance(candidate, str)
        or not candidate.endswith("?")
        or candidate.count("?") != 1
        or len(candidate) > 600
        or len(re.split(r"(?<=[.!?])\s+", candidate)) > 2
        or repeated(candidate, history)
    ):
        return fallback
    speech = [*context["previous_speech"], context["latest_speech"]]
    candidate = _question_only(candidate, speech, scenario)
    if not candidate or repeated(candidate, history):
        return fallback
    # Independent request. The reviewer sees no generation instructions, old
    # assistant output or model reasoning. An unavailable review fails closed.
    payload = {
        "model": model,
        "temperature": 0,
        "response_format": {"type": "json_object"},
        "messages": [
            {"role": "system", "content": REVIEW_PROMPT + "\n" + SCENARIOS[scenario]},
            {
                "role": "user",
                "content": json.dumps({**context, "candidate": candidate}),
            },
        ],
    }
    try:
        async with asyncio.timeout(8), httpx.AsyncClient(timeout=8) as client:
            response = await client.post(url, headers=headers, json=payload)
            response.raise_for_status()
            review = Review.model_validate_json(
                response.json()["choices"][0]["message"]["content"]
            )
        if review.accepts(speech):
            return candidate
    except (
        TimeoutError,
        httpx.HTTPError,
        ValueError,
        TypeError,
        IndexError,
        KeyError,
    ) as exc:
        logger.warning("Reply review unavailable (%s)", type(exc).__name__)
    return fallback
