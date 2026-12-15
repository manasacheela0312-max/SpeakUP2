"""Optional assessment boundary, intentionally independent of word synthesis."""
from typing import Protocol

from app.schemas.practice import PronunciationAssessment


class PronunciationAssessor(Protocol):
    """Implement using provider word/phoneme evidence, never TTS or transcript alone."""

    async def assess(
        self, *, reference_word: str, audio: bytes, content_type: str
    ) -> PronunciationAssessment: ...

