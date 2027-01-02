from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.main import app, get_current_user

client = TestClient(app)
URL = "/v1/companies/company-1/foreign-currency-drafts/invoice/00000000-0000-4000-8000-000000000001/exchange-rate"


def call(monkeypatch, reply, body):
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
        return client.post(URL, json=body), captured
    finally:
        app.dependency_overrides.clear()


def test_rate_is_sent_exactly_with_the_caller_token(monkeypatch):
    reply = SimpleNamespace(status_code=200, json=lambda: "53.8500000000")
    response, captured = call(monkeypatch, reply, {"rate": "53.85"})

    assert response.status_code == 200
    assert captured["url"].endswith("/rpc/set_document_exchange_rate")
    assert captured["json"]["p_rate"] == "53.85"
    assert captured["headers"]["Authorization"] == "Bearer caller-token"


def test_zero_rate_is_rejected_before_the_database(monkeypatch):
    response, captured = call(monkeypatch, None, {"rate": "0"})

    assert response.status_code == 422
    assert captured == {}
