"""Conservative transcript cues. Openings are observations, never score penalties."""
import asyncio
import logging
import re
from collections import Counter

from pymongo.errors import PyMongoError

from app import db

TOKEN = re.compile(r"\b[\w']+\b")
HESITATION = re.compile(r"(?:u+m+|u+h+|a+h+|e+r+m*|h+m+|m+h+m+)$")
INTENSIFIERS = {"very", "really", "so", "much", "more", "never", "no", "yes", "again"}


def fillers(text: str) -> Counter[str]:
    matches = list(TOKEN.finditer(text))
    tokens = [m.group().lower() for m in matches]
    result = Counter()
    for i, word in enumerate(tokens):
        if HESITATION.fullmatch(word):
            result[word] += 1
            continue
        size = 2 if tokens[i:i + 2] in (["you", "know"], ["i", "mean"]) else 1
        end = i + size
        left = text[matches[i - 1].end():matches[i].start()] if i else ","
        right = text[matches[end - 1].end():matches[end].start() if end < len(tokens) else None]
        aside = re.search(r"[,.;:!?…—-]", left) and re.search(r"[,.;:!…—-]", right)
        phrase = " ".join(tokens[i:end])
        if aside and phrase in {"you know", "i mean", "like", "actually", "basically", "well", "so"}:
            result[phrase] += 1
    # Unknown parenthetical expressions can interrupt a restart. Require
    # identical two-word anchors, and leave meaningful one-off asides alone.
    for i in range(2, len(tokens) - 2):
        if not re.search(r"[,—]", text[matches[i - 1].end():matches[i].start()]):
            continue
        for j in range(i + 1, min(i + 5, len(tokens) - 1)):
            if tokens[i - 2:i] != tokens[j:j + 2]:
                continue
            if not re.search(r"[,—]", text[matches[j - 1].end():matches[j].start()]):
                continue
            inserted = tokens[i:j]
            phrase = " ".join(inserted)
            if phrase not in result and not any(w in result for w in inserted):
                result[phrase] += 1
            break
    return result


def patterns(transcripts: list[str]) -> tuple[dict[str, int], dict[str, int]]:
    repeats, starts = Counter(), Counter()
    for text in transcripts:
        for sentence in re.split(r"[.!?\n]+", text):
            matches = list(TOKEN.finditer(sentence))
            words = [m.group().lower() for m in matches]
            if len(words) >= 3:
                starts[" ".join(words[:2])] += 1
            # Greedily match the longest restart, allowing a short aside.
            i = 0
            while i < len(words):
                found = False
                for size in range(min(6, (len(words) - i) // 2), 0, -1):
                    chunk = words[i:i + size]
                    for gap in range(4):
                        j = i + size + gap
                        if words[j:j + size] != chunk:
                            continue
                        between = sentence[matches[i + size - 1].end():matches[j].start()]
                        if gap and not (re.search(r"[,—…-].*[,—…-]", between)
                                        or all(HESITATION.fullmatch(w) for w in words[i + size:j])):
                            continue
                        if size == 1 and (chunk[0] in INTENSIFIERS | {"had", "that"}
                                          or HESITATION.fullmatch(chunk[0])
                                          or (not gap and "," in between and chunk[0] not in {"i", "we", "the", "a"})):
                            continue
                        if chunk == ["you", "know"]:
                            continue
                        example = sentence[matches[i].start():matches[i + size - 1].end()]
                        repeats[example] += 1
                        i = j
                        found = True
                        break
                    if found:
                        break
                if not found:
                    i += 1
    return dict(repeats), dict(starts)


async def cache_patterns(uid: str, session: str, transcript: str) -> None:
    """Identical transcripts have identical patterns, even when spoken twice."""
    if db.mongo_database is None:
        return
    repetitions, openings = await asyncio.to_thread(patterns, [transcript])
    try:
        await db.mongo_database["conversation_messages"].update_many(
            {"user_id": uid, "session_id": session, "role": "user", "content": transcript},
            {"$set": {"patterns": {"repetitions": repetitions, "openings": openings}}},
        )
    except PyMongoError:
        logging.getLogger(__name__).warning("Session will recompute speech patterns")


def session_patterns(rows: list[dict | str]) -> tuple[dict[str, int], dict[str, int]]:
    """Fallback to text for legacy messages or a scorecard requested immediately."""
    repetitions, openings = Counter(), Counter()
    for row in rows:
        if isinstance(row, str):
            repeated, starts = patterns([row])
        else:
            repeated, starts = row["repetitions"], row["openings"]
        repetitions.update(repeated)
        openings.update(starts)
    return dict(repetitions), dict(openings)
