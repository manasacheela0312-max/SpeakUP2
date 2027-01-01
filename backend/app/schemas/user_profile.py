from pydantic import BaseModel, ConfigDict, Field


class UserProfileInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    name: str | None = Field(default=None, max_length=120)


class UserProfileResponse(BaseModel):
    uid: str
    name: str
    email: str
