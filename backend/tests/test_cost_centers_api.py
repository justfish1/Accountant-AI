from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.main import app, get_current_user

client = TestClient(app)
LINE = "/v1/companies/company-1/journal-lines/00000000-0000-4000-8000-000000000001/cost-center"


def call(monkeypatch, reply, method, url, body=None):
    captured = {}

    def fake_post(target, **kwargs):
        captured.update(kwargs, url=target)
        return reply

    app.dependency_overrides[get_current_user] = lambda: {"id": "user", "access_token": "caller-token"}
    monkeypatch.setattr("app.main.get_settings", lambda: SimpleNamespace(
        supabase_url="https://example.supabase.co", supabase_publishable_key="sb_publishable_test",
    ))
    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        return client.request(method, url, json=body), captured
    finally:
        app.dependency_overrides.clear()


def test_a_line_is_tagged_with_the_caller_token(monkeypatch):
    reply = SimpleNamespace(status_code=200, json=lambda: "line-1")
    response, captured = call(monkeypatch, reply, "PATCH", LINE, {"cost_center_id": None})

    assert response.status_code == 200
    assert captured["url"].endswith("/rpc/set_journal_line_cost_center")
    assert captured["json"]["p_cost_center_id"] is None
    assert captured["headers"]["Authorization"] == "Bearer caller-token"


def test_known_rule_message_is_returned(monkeypatch):
    message = "Cost centers can only change on original draft entries"
    reply = SimpleNamespace(status_code=400, json=lambda: {"message": message})
    response, _ = call(monkeypatch, reply, "PATCH", LINE, {"cost_center_id": None})

    assert response.status_code == 422
    assert response.json()["detail"] == message


def test_duplicate_code_is_a_conflict(monkeypatch):
    reply = SimpleNamespace(status_code=409, json=lambda: {})
    response, _ = call(monkeypatch, reply, "POST", "/v1/companies/company-1/cost-centers", {"code": "CC1", "name": "Cairo"})

    assert response.status_code == 409
