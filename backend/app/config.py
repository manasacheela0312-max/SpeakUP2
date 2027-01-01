from functools import lru_cache
from pathlib import Path

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Environment-backed application configuration."""

    model_config = SettingsConfigDict(
        env_file=Path(__file__).resolve().parents[1] / ".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )

    app_name: str = "SpeakUp API"
    app_env: str = "development"
    api_host: str = "0.0.0.0"
    api_port: int = 8000
    mongo_uri: str = "mongodb://localhost:27017"
    mongo_db_name: str = "speakup"
    cors_origins: str = "*"
    groq_api_key: str | None = None
    groq_chat_model: str = "openai/gpt-oss-20b"
    deepgram_api_key: str | None = None
    redis_url: str | None = None
    dev_bypass_auth: bool = False
    firebase_project_id: str = "speakup-f3160"

    @property
    def cors_origin_list(self) -> list[str]:
        if self.cors_origins.strip() == "*":
            return ["*"]
        return [origin.strip() for origin in self.cors_origins.split(",") if origin.strip()]


@lru_cache
def get_settings() -> Settings:
    return Settings()
