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


def invoice_payload():
    return {
        "partner_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1",
        "document_type": "sales_invoice",
        "document_number": "INV-2026-001",
        "document_date": "2026-12-01",
        "due_date": "2026-12-31",
        "currency": "egp",
        "lines": [{
            "account_id": "revenue-account-id",
            "description": "Consulting services",
            "quantity": "1.2345",
            "unit_price": "10.1111",
        }],
    }


def test_create_commercial_invoice_draft_calls_rpc_and_calculates_line_total(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "invoice_id": "invoice-1",
            "status": "draft",
            "total_amount": "12.4822",
            "line_count": 1,
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/commercial-invoices",
            json=invoice_payload(),
        )
    finally:
        teardown_user()

    assert response.status_code == 201
    assert response.json()["draft_only"] is True
    assert response.json()["journal_created"] is False
    assert response.json()["journal_posted"] is False
    assert captured["url"].endswith("/rest/v1/rpc/create_commercial_invoice_draft")
    assert captured["json"]["p_currency"] == "EGP"
    assert captured["json"]["p_lines"][0]["line_total"] == "12.4822"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_create_commercial_invoice_rejects_invalid_document_type(monkeypatch):
    setup_user(monkeypatch)
    payload = invoice_payload()
    payload["document_type"] = "credit_note"
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/commercial-invoices",
            json=payload,
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_create_commercial_invoice_rejects_due_date_before_document_date(monkeypatch):
    setup_user(monkeypatch)
    payload = invoice_payload()
    payload["due_date"] = "2026-11-30"
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/commercial-invoices",
            json=payload,
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_list_commercial_invoices_filters_document_type(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_get(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "document_number": "BILL-1",
            "document_type": "purchase_bill",
            "status": "draft",
        }])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get(
            "/v1/companies/company-1/commercial-invoices?document_type=purchase_bill&limit=25"
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["commercial_invoices"][0]["document_type"] == "purchase_bill"
    assert captured["params"]["document_type"] == "eq.purchase_bill"
    assert captured["params"]["limit"] == "25"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_create_commercial_invoice_maps_rpc_permission_denial_to_403(monkeypatch):
    setup_user(monkeypatch)

    def fake_post(url, **kwargs):
        return SimpleNamespace(status_code=403, json=lambda: {"message": "permission denied"})

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/commercial-invoices",
            json=invoice_payload(),
        )
    finally:
        teardown_user()

    assert response.status_code == 403
