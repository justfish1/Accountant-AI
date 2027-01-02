from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.main import app, get_current_user

client = TestClient(app)
URL = "/v1/companies/company-1/fx-revaluations"


def call(monkeypatch, reply, body):
    app.dependency_overrides[get_current_user] = lambda: {"id": "user", "access_token": "caller-token"}
    monkeypatch.setattr("app.main.get_settings", lambda: SimpleNamespace(
        supabase_url="https://example.supabase.co", supabase_publishable_key="sb_publishable_test",
    ))
    monkeypatch.setattr("app.main.httpx.post", lambda *a, **k: reply)
    try:
        return client.post(URL, json=body)
    finally:
        app.dependency_overrides.clear()


def test_zero_rate_is_rejected(monkeypatch):
    assert call(monkeypatch, None, {"as_of": "2026-06-30", "rates": {"USD": "0"}}).status_code == 422


def test_database_reason_is_returned(monkeypatch):
    message = "There is no exchange difference to record"
    reply = SimpleNamespace(status_code=400, json=lambda: {"message": message})
    response = call(monkeypatch, reply, {"as_of": "2026-06-30", "rates": {"USD": "55"}})

    assert response.status_code == 422
    assert response.json()["detail"] == message
