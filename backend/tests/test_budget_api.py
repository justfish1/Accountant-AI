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


def test_create_financial_budget_uses_controlled_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "budget_id": "budget-1", "status": "draft", "line_count": 1
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/budgets",
            json={
                "name": "FY 2026 operating budget",
                "starts_on": "2026-01-01",
                "ends_on": "2026-12-31",
                "lines": [{
                    "account_id": "00000000-0000-4000-8000-000000000021",
                    "month_start": "2026-01-01",
                    "budget_amount": "1250.5000",
                }],
            },
        )
    finally:
        teardown_user()

    assert response.status_code == 201
    assert response.json()["draft_only"] is True
    assert response.json()["budget"]["status"] == "draft"
    assert captured["url"].endswith("/rpc/create_financial_budget")
    assert captured["json"]["p_lines"][0]["budget_amount"] == "1250.5000"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_budget_rejects_duplicate_account_month_before_rpc(monkeypatch):
    setup_user(monkeypatch)
    calls = []
    monkeypatch.setattr("app.main.httpx.post", lambda *a, **k: calls.append((a, k)))
    line = {
        "account_id": "00000000-0000-4000-8000-000000000021",
        "month_start": "2026-01-01",
        "budget_amount": "100.00",
    }
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/budgets",
            json={
                "name": "Duplicate line budget",
                "starts_on": "2026-01-01",
                "ends_on": "2026-12-31",
                "lines": [line, line],
            },
        )
    finally:
        teardown_user()

    assert response.status_code == 422
    assert calls == []


def test_budget_requires_complete_month_boundaries(monkeypatch):
    setup_user(monkeypatch)
    calls = []
    monkeypatch.setattr("app.main.httpx.post", lambda *a, **k: calls.append((a, k)))
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/budgets",
            json={
                "name": "Invalid period",
                "starts_on": "2026-01-02",
                "ends_on": "2026-12-31",
                "lines": [{
                    "account_id": "00000000-0000-4000-8000-000000000021",
                    "month_start": "2026-01-01",
                    "budget_amount": "100",
                }],
            },
        )
    finally:
        teardown_user()

    assert response.status_code == 422
    assert calls == []


def test_budget_vs_actual_reads_posted_actual_report(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_get(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "budget_id": "budget-1", "account_type": "expense",
            "budget_amount": "1000.0000", "actual_amount": "850.0000",
            "variance_amount": "-150.0000",
        }])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get(
            "/v1/companies/company-1/budget-vs-actual?budget_id=00000000-0000-4000-8000-000000000099"
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["budget_vs_actual"][0]["actual_amount"] == "850.0000"
    assert captured["url"].endswith("/rest/v1/budget_vs_actual")
    assert captured["params"]["budget_id"] == "eq.00000000-0000-4000-8000-000000000099"


def test_approve_budget_uses_independent_approval_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "budget_id": "budget-1", "status": "approved"
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/budgets/00000000-0000-4000-8000-000000000099/approve"
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["budget"]["status"] == "approved"
    assert captured["url"].endswith("/rpc/approve_financial_budget")
