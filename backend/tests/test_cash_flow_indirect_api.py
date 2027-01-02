from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.main import app, get_current_user

client = TestClient(app)
URL = "/v1/companies/company-1/cash-flow-statement-indirect"


def call(monkeypatch, reply, params):
    captured = {}

    def fake_post(url, **kwargs):
        captured.update(kwargs, url=url)
        return reply

    app.dependency_overrides[get_current_user] = lambda: {"id": "user", "access_token": "caller-token"}
    monkeypatch.setattr("app.main.get_settings", lambda: SimpleNamespace(
        supabase_url="https://example.supabase.co", supabase_publishable_key="sb_publishable_test",
    ))
    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        return client.get(URL, params=params), captured
    finally:
        app.dependency_overrides.clear()


def test_statement_is_read_with_the_caller_token(monkeypatch):
    reply = SimpleNamespace(status_code=200, json=lambda: [{"line_key": "closing", "amount": "10.0000"}])
    response, captured = call(monkeypatch, reply, {"from_date": "2026-01-01", "to_date": "2026-12-31"})

    assert response.status_code == 200
    assert response.json()["lines"][0]["line_key"] == "closing"
    assert captured["url"].endswith("/rpc/get_cash_flow_statement_indirect")
    assert captured["json"] == {"p_company_id": "company-1", "p_from": "2026-01-01", "p_to": "2026-12-31"}
    assert captured["headers"]["Authorization"] == "Bearer caller-token"


def test_reversed_period_is_rejected_before_the_database(monkeypatch):
    response, captured = call(monkeypatch, None, {"from_date": "2026-12-31", "to_date": "2026-01-01"})

    assert response.status_code == 422
    assert captured == {}
