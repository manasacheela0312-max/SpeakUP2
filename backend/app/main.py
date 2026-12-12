from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.config import get_settings
from app.db import check_mongodb, close_mongodb, connect_mongodb


@asynccontextmanager
async def lifespan(app: FastAPI):
    await connect_mongodb()
    yield
    await close_mongodb()


settings = get_settings()
app = FastAPI(
    title=settings.app_name,
    version="0.1.0",
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.cors_origin_list,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.get("/api/health")
async def health() -> dict[str, str]:
    mongo_connected = await check_mongodb()
    return {
        "status": "healthy" if mongo_connected else "degraded",
        "mongodb": "connected" if mongo_connected else "disconnected",
    }
