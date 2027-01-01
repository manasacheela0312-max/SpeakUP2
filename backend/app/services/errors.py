import asyncio
from collections.abc import Awaitable, Callable
from typing import TypeVar

import httpx

T = TypeVar("T")


class TurnProcessingError(Exception):
    def __init__(self, detail: str, status_code: int) -> None:
        super().__init__(detail)
        self.detail = detail
        self.status_code = status_code


async def retry_generation(request: Callable[[], Awaitable[T]]) -> T:
    """Retry once before persisting results, without changing AI inputs."""
    try:
        return await request()
    except TurnProcessingError as error:
        if error.status_code == 429:
            cause = error.__cause__
            if not isinstance(cause, httpx.HTTPStatusError):
                raise
            delay = cause.response.headers.get("retry-after", "1")
            if not delay.isdecimal() or len(delay) > 2 or int(delay) > 5:
                raise
            await asyncio.sleep(int(delay))
        elif error.status_code != 502:
            raise
    return await request()


def provider_error(error: Exception, message: str) -> TurnProcessingError:
    if isinstance(error, httpx.HTTPStatusError):
        status = error.response.status_code
        if status == 429:
            return TurnProcessingError("AI service is busy. Please retry shortly.", 429)
        if status < 500 and status != 408:
            return TurnProcessingError("AI service rejected the request.", 503)
    return TurnProcessingError(message, 502)
