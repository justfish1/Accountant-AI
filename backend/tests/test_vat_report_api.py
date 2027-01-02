from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.main import app, get_current_user

client = TestClient(app)
URL = "/v1/companies/company-1/reports/vat"


def test_reversed_dates_are_rejected():
    app.dependency_overrides[get_current_user] = lambda: {"id": "user", "access_token": "caller-token"}
    try:
        response = client.get(URL, params={"from_date": "2026-07-01", "to_date": "2026-06-01"})
    finally:
        app.dependency_overrides.clear()

    assert response.status_code == 422


def test_report_is_read_with_the_caller_token(monkeypatch):
    captured = {}

    def fake_post(target, **kwargs):
        captured.update(kwargs, url=target)
        return SimpleNamespace(status_code=200, json=lambda: {"input_tax": 700})

    app.dependency_overrides[get_current_user] = lambda: {"id": "user", "access_token": "caller-token"}
    monkeypatch.setattr("app.main.get_settings", lambda: SimpleNamespace(
        supabase_url="https://example.supabase.co", supabase_publishable_key="sb_publishable_test",
    ))
    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.get(URL, params={"from_date": "2026-06-01", "to_date": "2026-06-30"})
    finally:
        app.dependency_overrides.clear()

    assert response.json() == {"input_tax": 700}
    assert captured["headers"]["Authorization"] == "Bearer caller-token"
