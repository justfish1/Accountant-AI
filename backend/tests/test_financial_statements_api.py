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


def test_income_statement_uses_posted_only_rpc_and_returns_totals(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [
            {"account_id": "rev-1", "account_type": "revenue", "amount": "100.00"},
            {"account_id": "exp-1", "account_type": "expense", "amount": "35.50"},
        ])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.get(
            "/v1/companies/company-1/reports/income-statement?start_date=2026-01-01&end_date=2026-01-31"
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["total_revenue"] == "100.00"
    assert response.json()["total_expenses"] == "35.50"
    assert response.json()["net_income"] == "64.50"
    assert captured["url"].endswith("/rest/v1/rpc/get_income_statement")
    assert captured["json"]["p_start_date"] == "2026-01-01"


def test_income_statement_rejects_reversed_date_range(monkeypatch):
    setup_user(monkeypatch)
    try:
        response = client.get(
            "/v1/companies/company-1/reports/income-statement?start_date=2026-02-01&end_date=2026-01-01"
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_balance_sheet_uses_as_of_date_and_calculates_equation(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [
            {"account_id": "asset-1", "account_type": "asset", "amount": "150.00"},
            {"account_id": "liab-1", "account_type": "liability", "amount": "40.00"},
            {"account_id": "equity-1", "account_type": "equity", "amount": "110.00"},
        ])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.get(
            "/v1/companies/company-1/reports/balance-sheet?as_of_date=2026-01-31"
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["total_assets"] == "150.00"
    assert response.json()["liabilities_and_equity"] == "150.00"
    assert response.json()["balance_difference"] == "0.00"
    assert captured["url"].endswith("/rest/v1/rpc/get_balance_sheet")
    assert captured["json"]["p_as_of_date"] == "2026-01-31"
