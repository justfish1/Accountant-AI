from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.main import app, get_current_user

client = TestClient(app)


def setup_user(monkeypatch):
    app.dependency_overrides[get_current_user] = lambda: {
        "id": "verified-user-id", "access_token": "verified-access-token"
    }
    monkeypatch.setattr("app.main.get_settings", lambda: SimpleNamespace(
        supabase_url="https://example.supabase.co",
        supabase_publishable_key="sb_publishable_test",
    ))


def teardown_user():
    app.dependency_overrides.clear()


def test_close_period_calls_restricted_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [
            {"period_id": "period-1", "status": "closed"}
        ])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post("/v1/companies/company-1/accounting-periods/period-1/close")
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["accounting_period"]["status"] == "closed"
    assert captured["url"].endswith("/rest/v1/rpc/close_accounting_period")


def test_reopen_period_requires_a_reason(monkeypatch):
    setup_user(monkeypatch)
    try:
        response = client.post(
            "/v1/companies/company-1/accounting-periods/period-1/reopen",
            json={"reason": "short"},
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_reopen_period_calls_rpc_with_reason(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [
            {"period_id": "period-1", "status": "open"}
        ])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/accounting-periods/period-1/reopen",
            json={"reason": "Correcting a documented posting error"},
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["accounting_period"]["status"] == "open"
    assert captured["url"].endswith("/rest/v1/rpc/reopen_accounting_period")
    assert captured["json"]["p_reason"] == "Correcting a documented posting error"
