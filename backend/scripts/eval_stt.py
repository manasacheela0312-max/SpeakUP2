import asyncio
import os
import time
from pathlib import Path
import httpx
from dotenv import load_dotenv
from jiwer import wer

load_dotenv()

GROQ_API_KEY = os.getenv("GROQ_API_KEY")
DEEPGRAM_API_KEY = os.getenv("DEEPGRAM_API_KEY")

FILLERS = {"um", "uh", "uhh", "umm", "actually", "basically", "like", "you know"}

TEST_SAMPLES = {
    "clip1_clean.mp3": "I am pursuing my BTech in Information Technology and building an AI speaking coach.",
    "clip2_fillers.mp3": "Um actually yesterday I uh went to the college library to basically finish my project.",
    "clip3_codemix.mp3": "I studied in Hyderabad and participated in Smart India Hackathon.",
}


def count_fillers(text: str) -> list[str]:
    words = [w.strip(".,?!").lower() for w in text.split()]
    return [w for w in words if w in FILLERS]


async def transcribe_groq(file_path: Path) -> tuple[str, float]:
    url = "https://api.groq.com/openai/v1/audio/transcriptions"
    headers = {"Authorization": f"Bearer {GROQ_API_KEY}"}
    data = {
        "model": "whisper-large-v3-turbo",
        "language": "en",
        "prompt": "Transcribe verbatim, keeping every filler word like um, uh, ah, actually, basically, and pauses.",
        "response_format": "json",
    }
    start = time.perf_counter()
    async with httpx.AsyncClient(timeout=30.0) as client:
        with open(file_path, "rb") as f:
            files = {"file": (file_path.name, f, "audio/mpeg")}
            res = await client.post(url, headers=headers, data=data, files=files)
            res.raise_for_status()
    return res.json().get("text", "").strip(), time.perf_counter() - start


async def transcribe_deepgram(file_path: Path) -> tuple[str, float]:
    url = "https://api.deepgram.com/v1/listen?model=nova-2&language=en-IN&smart_format=true&filler_words=true"
    headers = {
        "Authorization": f"Token {DEEPGRAM_API_KEY}",
        "Content-Type": "audio/mpeg",
    }
    start = time.perf_counter()
    async with httpx.AsyncClient(timeout=30.0) as client:
        res = await client.post(url, headers=headers, content=file_path.read_bytes())
        res.raise_for_status()
    transcript = (
        res.json()["results"]["channels"][0]["alternatives"][0]["transcript"].strip()
    )
    return transcript, time.perf_counter() - start


async def main():
    audio_dir = Path("eval_audio")
    for filename, reference in TEST_SAMPLES.items():
        path = audio_dir / filename
        if not path.exists():
            print(f"[SKIP] Missing {path}")
            continue

        print(f"\n=== {filename} ===")
        print(f"Reference : {reference}")

        if GROQ_API_KEY:
            g_text, g_time = await transcribe_groq(path)
            print(f"Groq      : {g_text}")
            print(f"  -> Latency: {g_time:.2f}s | WER: {wer(reference.lower(), g_text.lower()):.2f} | Fillers kept: {count_fillers(g_text)}")

        if DEEPGRAM_API_KEY:
            d_text, d_time = await transcribe_deepgram(path)
            print(f"Deepgram  : {d_text}")
            print(f"  -> Latency: {d_time:.2f}s | WER: {wer(reference.lower(), d_text.lower()):.2f} | Fillers kept: {count_fillers(d_text)}")


if __name__ == "__main__":
    asyncio.run(main())