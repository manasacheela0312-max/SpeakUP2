from pydantic import BaseModel


class TurnResponse(BaseModel):
    session_id: str
    user_transcript: str
    ai_reply_text: str
    audio_base64: str
    latency_ms: int
