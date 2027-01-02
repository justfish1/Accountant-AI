from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def test_responses_are_not_cached_and_require_https():
    response = client.get("/health")

    assert response.headers["cache-control"] == "no-store"
    assert "max-age" in response.headers["strict-transport-security"]


def test_oversized_bodies_are_refused():
    response = client.post("/v1/journal-entries/validate", content=b"x" * (2 * 1024 * 1024 + 1))

    assert response.status_code == 413


def test_api_documentation_is_off_by_default():
    assert client.get("/docs").status_code == 404
    assert client.get("/openapi.json").status_code == 404
