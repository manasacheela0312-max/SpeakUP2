"""Run after deploying the API, before releasing the Flutter client."""
import argparse
import asyncio

import httpx


async def check(base: str) -> None:
    async with httpx.AsyncClient(base_url=base.rstrip("/") + "/", timeout=90) as client:
        schema = await client.get("openapi.json")
        schema.raise_for_status()
        paths = schema.json()["paths"]
        missing = []
        for path in ("api/v1/conversations/start", "api/v1/pronunciation", "api/v1/turn"):
            # No audio, valid word, or session ID. Cannot trigger a paid call.
            response = await client.post(path, json={})
            print(f"POST {response.request.url} -> {response.status_code}")
            if ("post" not in paths.get("/" + path, {})
                    or response.status_code not in (401, 422)):
                missing.append(path)
        if missing:
            raise SystemExit("Missing or unexpected routes: " + ", ".join(missing))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base_url")
    asyncio.run(check(parser.parse_args().base_url))

