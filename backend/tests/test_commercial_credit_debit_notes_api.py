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


def note_payload():
    return {
        "source_invoice_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c2",
        "note_type": "sales_credit_note",
        "note_number": "SCN-2026-001",
        "note_date": "2026-12-12",
        "reason": "Returned services under customer agreement",
        "lines": [{
            "account_id": "30000000-0000-4000-8000-000000000043",
            "description": "Returned services",
            "quantity": "1.5",
            "unit_price": "20",
        }],
    }


def test_create_commercial_note_calls_audited_rpc_and_keeps_it_draft(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "note_id": "note-1", "status": "draft", "total_amount": "30.0000", "line_count": 1,
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/commercial-credit-debit-notes",
            json=note_payload(),
        )
    finally:
        teardown_user()

    assert response.status_code == 201
    assert response.json()["draft_only"] is True
    assert response.json()["journal_created"] is False
    assert response.json()["journal_posted"] is False
    assert captured["url"].endswith("/rpc/create_commercial_credit_debit_note")
    assert captured["json"]["p_note_type"] == "sales_credit_note"
    assert captured["json"]["p_lines"][0]["line_total"] == "30.0000"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_create_commercial_note_rejects_unknown_type_before_rpc(monkeypatch):
    setup_user(monkeypatch)
    payload = note_payload()
    payload["note_type"] = "unsupported_note"
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/commercial-credit-debit-notes",
            json=payload,
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_create_commercial_note_rejects_missing_reason_before_rpc(monkeypatch):
    setup_user(monkeypatch)
    payload = note_payload()
    payload["reason"] = "bad"
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/commercial-credit-debit-notes",
            json=payload,
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_list_commercial_notes_filters_note_type(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_get(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "note_number": "SCN-1", "note_type": "sales_credit_note", "status": "draft",
        }])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get(
            "/v1/companies/company-1/commercial-credit-debit-notes?note_type=sales_credit_note&limit=25"
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["commercial_credit_debit_notes"][0]["note_number"] == "SCN-1"
    assert captured["params"]["note_type"] == "eq.sales_credit_note"
    assert captured["params"]["limit"] == "25"
    assert captured["url"].endswith("/rest/v1/commercial_credit_debit_notes")


def test_approve_note_uses_independent_approval_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "note_id": "note-1", "status": "approved", "approved_by": "approver-id",
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/commercial-credit-debit-notes/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3/approve"
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["journal_posted"] is False
    assert captured["url"].endswith("/rpc/approve_commercial_credit_debit_note")
    assert captured["json"]["p_note_id"] == "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3"
