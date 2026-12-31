from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.main import app, get_current_user

client = TestClient(app)


def test_organization_audit_history_uses_verified_token_and_pagination(monkeypatch):
    app.dependency_overrides[get_current_user] = lambda: {
        "id": "verified-user-id", "access_token": "verified-access-token"
    }
    monkeypatch.setattr("app.main.get_settings", lambda: SimpleNamespace(
        supabase_url="https://example.supabase.co",
        supabase_publishable_key="sb_publishable_test",
    ))
    captured = {}

    def fake_get(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "id": 7,
            "event_type": "journal_entry.posted",
            "entity_type": "journal_entry",
            "details": {"entry_number": 12},
        }])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get(
            "/v1/organizations/org-1/audit-events?company_id=company-1&limit=25&offset=10"
        )
    finally:
        app.dependency_overrides.clear()

    assert response.status_code == 200
    assert response.json()["audit_events"][0]["event_type"] == "journal_entry.posted"
    assert captured["url"].endswith("/rest/v1/audit_events")
    assert captured["params"]["organization_id"] == "eq.org-1"
    assert captured["params"]["company_id"] == "eq.company-1"
    assert captured["params"]["limit"] == "25"
    assert captured["params"]["offset"] == "10"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_duplicate_journal_scan_is_read_only_and_uses_company_rls(monkeypatch):
    app.dependency_overrides[get_current_user] = lambda: {
        "id": "verified-user-id", "access_token": "verified-access-token"
    }
    monkeypatch.setattr("app.main.get_settings", lambda: SimpleNamespace(
        supabase_url="https://example.supabase.co",
        supabase_publishable_key="sb_publishable_test",
    ))
    calls = []

    def fake_get(url, **kwargs):
        calls.append((url, kwargs))
        if url.endswith("/companies"):
            return SimpleNamespace(status_code=200, json=lambda: [{"id": "company-1"}])
        return SimpleNamespace(status_code=200, json=lambda: [
            {"journal_entry_id": "entry-a", "entry_number": 1, "entry_date": "2026-01-15",
             "entry_description": "Cash sale", "line_number": 1, "account_id": "cash",
             "line_description": "Receipt", "debit": "100", "credit": "0"},
            {"journal_entry_id": "entry-a", "entry_number": 1, "entry_date": "2026-01-15",
             "entry_description": "Cash sale", "line_number": 2, "account_id": "sales",
             "line_description": "Sale", "debit": "0", "credit": "100"},
            {"journal_entry_id": "entry-b", "entry_number": 2, "entry_date": "2026-01-15",
             "entry_description": "Cash sale", "line_number": 1, "account_id": "cash",
             "line_description": "Receipt", "debit": "100", "credit": "0"},
            {"journal_entry_id": "entry-b", "entry_number": 2, "entry_date": "2026-01-15",
             "entry_description": "Cash sale", "line_number": 2, "account_id": "sales",
             "line_description": "Sale", "debit": "0", "credit": "100"},
        ])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get(
            "/v1/companies/company-1/controls/anomalies?start_date=2026-01-01&end_date=2026-01-31&scan_limit=100"
        )
    finally:
        app.dependency_overrides.clear()

    assert response.status_code == 200
    body = response.json()
    assert body["scanned_entries"] == 2
    assert body["scanned_lines"] == 4
    assert len(body["findings"]) == 1
    assert body["findings"][0]["type"] == "possible_duplicate_journal"
    assert body["external_model_used"] is False
    assert body["execution_performed"] is False
    assert calls[1][0].endswith("/rest/v1/general_ledger")
    assert calls[1][1]["headers"]["Authorization"] == "Bearer verified-access-token"
    assert calls[1][1]["params"]["company_id"] == "eq.company-1"
    assert calls[1][1]["params"]["and"] == "(entry_date.gte.2026-01-01,entry_date.lte.2026-01-31)"


def test_duplicate_journal_scan_rejects_invalid_date_range_before_database_access(monkeypatch):
    app.dependency_overrides[get_current_user] = lambda: {
        "id": "verified-user-id", "access_token": "verified-access-token"
    }

    def unexpected_get(*args, **kwargs):
        raise AssertionError("Invalid date ranges must be rejected before database access")

    monkeypatch.setattr("app.main.httpx.get", unexpected_get)
    try:
        response = client.get(
            "/v1/companies/company-1/controls/anomalies?start_date=2026-02-01&end_date=2026-01-01"
        )
    finally:
        app.dependency_overrides.clear()
    assert response.status_code == 422



def test_duplicate_journal_scan_returns_safe_error_for_malformed_ledger_rows(monkeypatch):
    app.dependency_overrides[get_current_user] = lambda: {
        "id": "verified-user-id", "access_token": "verified-access-token"
    }
    monkeypatch.setattr("app.main.get_settings", lambda: SimpleNamespace(
        supabase_url="https://example.supabase.co",
        supabase_publishable_key="sb_publishable_test",
    ))

    def fake_get(url, **kwargs):
        if url.endswith("/companies"):
            return SimpleNamespace(status_code=200, json=lambda: [{"id": "company-1"}])
        return SimpleNamespace(status_code=200, json=lambda: [
            {"journal_entry_id": "entry-a", "entry_number": 1, "entry_date": "2026-01-15",
             "entry_description": "Malformed", "line_number": 1, "account_id": "cash",
             "line_description": "Receipt", "debit": "100.00001", "credit": "0"},
        ])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get(
            "/v1/companies/company-1/controls/anomalies?start_date=2026-01-01&end_date=2026-01-31"
        )
    finally:
        app.dependency_overrides.clear()

    assert response.status_code == 502
    assert response.json()["detail"] == "Posted journal data failed anomaly validation"
