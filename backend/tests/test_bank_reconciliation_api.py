from datetime import date
from decimal import Decimal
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


def test_create_bank_statement_calls_audited_rpc_and_keeps_draft(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{"statement_id": "statement-1", "status": "draft"}])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/bank-reconciliation-statements",
            json={
                "bank_account_id": "30000000-0000-4000-8000-000000000010",
                "statement_number": "BANK-2026-12",
                "period_start": "2026-12-01",
                "period_end": "2026-12-31",
                "opening_balance": "100.0000",
                "closing_balance": "125.0000",
            },
        )
    finally:
        teardown_user()

    assert response.status_code == 201
    assert response.json()["draft_only"] is True
    assert response.json()["journal_created"] is False
    assert captured["url"].endswith("/rpc/create_bank_reconciliation_statement")
    assert captured["json"]["p_opening_balance"] == "100.0000"
    assert captured["json"]["p_closing_balance"] == "125.0000"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_create_bank_statement_rejects_invalid_date_range_before_rpc(monkeypatch):
    setup_user(monkeypatch)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/bank-reconciliation-statements",
            json={
                "bank_account_id": "30000000-0000-4000-8000-000000000010",
                "statement_number": "BANK-INVALID",
                "period_start": "2026-12-31",
                "period_end": "2026-12-01",
                "opening_balance": "100",
                "closing_balance": "125",
            },
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_list_bank_statements_returns_nested_match_evidence(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_get(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "statement_number": "BANK-1",
            "status": "reconciled",
            "bank_reconciliation_lines": [{
                "signed_amount": "25.0000",
                "bank_reconciliation_matches": [{"journal_entry_line_id": "line-1"}],
            }],
        }])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get("/v1/companies/company-1/bank-reconciliation-statements?limit=25")
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["bank_reconciliation_statements"][0]["status"] == "reconciled"
    assert captured["url"].endswith("/rest/v1/bank_reconciliation_statements")
    assert captured["params"]["company_id"] == "eq.company-1"
    assert "bank_reconciliation_matches" in captured["params"]["select"]


def test_add_bank_statement_line_calls_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{"line_id": "line-1", "line_number": 1}])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/bank-reconciliation-statements/00000000-0000-4000-8000-000000000010/lines",
            json={
                "transaction_date": "2026-12-12",
                "description": "Customer deposit",
                "reference": "REF-1",
                "signed_amount": "25.0000",
            },
        )
    finally:
        teardown_user()

    assert response.status_code == 201
    assert response.json()["bank_reconciliation_line"]["line_number"] == 1
    assert captured["url"].endswith("/rpc/add_bank_reconciliation_line")
    assert captured["json"]["p_signed_amount"] == "25.0000"


def test_match_bank_statement_line_uses_exact_posted_line_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{"match_id": "match-1", "status": "matched"}])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/bank-reconciliation-statements/00000000-0000-4000-8000-000000000010/matches",
            json={
                "statement_line_id": "00000000-0000-4000-8000-000000000011",
                "journal_entry_line_id": "00000000-0000-4000-8000-000000000012",
            },
        )
    finally:
        teardown_user()

    assert response.status_code == 201
    assert response.json()["bank_reconciliation_match"]["status"] == "matched"
    assert captured["url"].endswith("/rpc/match_bank_reconciliation_line")
    assert captured["json"]["p_statement_line_id"].endswith("0011")
    assert captured["json"]["p_journal_entry_line_id"].endswith("0012")


def test_finalize_and_void_use_separate_database_rpcs(monkeypatch):
    setup_user(monkeypatch)
    calls = []

    def fake_post(url, **kwargs):
        calls.append((url, kwargs))
        return SimpleNamespace(status_code=200, json=lambda: [{"statement_id": "statement-1", "status": "reconciled"}])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        finalized = client.post(
            "/v1/companies/company-1/bank-reconciliation-statements/00000000-0000-4000-8000-000000000010/finalize"
        )
        voided = client.post(
            "/v1/companies/company-1/bank-reconciliation-statements/00000000-0000-4000-8000-000000000010/void",
            json={"reason": "Wrong statement period"},
        )
    finally:
        teardown_user()

    assert finalized.status_code == 200
    assert voided.status_code == 200
    assert calls[0][0].endswith("/rpc/finalize_bank_reconciliation_statement")
    assert calls[1][0].endswith("/rpc/void_bank_reconciliation_statement")
    assert calls[1][1]["json"]["p_reason"] == "Wrong statement period"
