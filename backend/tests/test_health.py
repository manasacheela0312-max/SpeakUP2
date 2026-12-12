from fastapi.testclient import TestClient

from app.main import app
import app.main as main_module


def test_health_endpoint(monkeypatch) -> None:
    async def mongo_is_connected() -> bool:
        return True

    async def mongo_connects() -> bool:
        return True

    async def mongo_closes() -> None:
        return None

    monkeypatch.setattr(main_module, "check_mongodb", mongo_is_connected)
    monkeypatch.setattr(main_module, "connect_mongodb", mongo_connects)
    monkeypatch.setattr(main_module, "close_mongodb", mongo_closes)

    with TestClient(app) as client:
        response = client.get("/api/health")

    assert response.status_code == 200
    assert response.json() == {
        "status": "healthy",
        "mongodb": "connected",
    }
