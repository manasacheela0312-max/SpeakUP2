from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.api.routes.sessions import router as sessions_router
from app.api.routes.turn import router as turn_router
from app.config import get_settings
from app.db import check_mongodb, close_mongodb, connect_mongodb
from app.services.quota import close_redis


@asynccontextmanager
async def lifespan(app: FastAPI):
    await connect_mongodb()
    yield
    await close_redis()
    await close_mongodb()


settings = get_settings()
app = FastAPI(
    title=settings.app_name,
    version="0.1.0",
    lifespan=lifespan,
)

# app.add_middleware(
#     CORSMiddleware,
#     allow_origins=settings.cors_origin_list,
#     allow_credentials=True,
#     allow_methods=["*"],
#     allow_headers=["*"],
# )

use_wildcard = settings.cors_origin_list == ["*"]
app.add_middleware(
    CORSMiddleware,
    allow_origins=[] if use_wildcard else settings.cors_origin_list,
    allow_origin_regex=r"https?://.*" if use_wildcard else None,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(turn_router)
app.include_router(sessions_router)


@app.get("/api/health")
async def health() -> dict[str, str]:
    mongo_connected = await check_mongodb()
    return {
        "status": "healthy" if mongo_connected else "degraded",
        "mongodb": "connected" if mongo_connected else "disconnected",
    }
