from datetime import date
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


def test_create_account_calls_authorized_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}
    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "account_id": "account-1", "company_id": "company-1",
            "code": "1000", "name": "Cash", "account_type": "asset",
            "parent_account_id": None, "is_active": True,
        }])
    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/accounts",
            json={"code": "1000", "name": "Cash", "account_type": "asset"},
        )
    finally:
        teardown_user()
    assert response.status_code == 201
    assert captured["url"].endswith("/rest/v1/rpc/create_account")
    assert captured["json"]["p_company_id"] == "company-1"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_create_account_rejects_unknown_account_type(monkeypatch):
    setup_user(monkeypatch)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/accounts",
            json={"code": "1000", "name": "Cash", "account_type": "cash"},
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_create_period_calls_authorized_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}
    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "period_id": "period-1", "company_id": "company-1",
            "name": "FY 2026", "starts_on": "2026-01-01",
            "ends_on": "2026-12-31", "status": "open",
        }])
    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/accounting-periods",
            json={"name": "FY 2026", "starts_on": "2026-01-01", "ends_on": "2026-12-31"},
        )
    finally:
        teardown_user()
    assert response.status_code == 201
    assert captured["url"].endswith("/rest/v1/rpc/create_accounting_period")
    assert captured["json"]["p_starts_on"] == "2026-01-01"


def test_create_period_rejects_reversed_dates(monkeypatch):
    setup_user(monkeypatch)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/accounting-periods",
            json={"name": "Invalid", "starts_on": "2026-02-01", "ends_on": "2026-01-01"},
        )
    finally:
        teardown_user()
    assert response.status_code == 422
