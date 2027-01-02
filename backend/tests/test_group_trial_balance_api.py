from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.main import app, get_current_user

client = TestClient(app)
URL = "/v1/organizations/00000000-0000-4000-8000-000000000001/group-trial-balance"


def test_elimination_codes_are_passed_to_the_database(monkeypatch):
    captured = {}

    def fake_post(target, **kwargs):
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: {"rows": []})

    app.dependency_overrides[get_current_user] = lambda: {"id": "user", "access_token": "caller-token"}
    monkeypatch.setattr("app.main.get_settings", lambda: SimpleNamespace(
        supabase_url="https://example.supabase.co", supabase_publishable_key="sb_publishable_test",
    ))
    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.get(URL, params={"as_of": "2026-12-31", "eliminate": ["1900", "2900"]})
    finally:
        app.dependency_overrides.clear()

    assert response.status_code == 200
    assert captured["json"]["p_eliminate_codes"] == ["1900", "2900"]
    assert captured["headers"]["Authorization"] == "Bearer caller-token"
