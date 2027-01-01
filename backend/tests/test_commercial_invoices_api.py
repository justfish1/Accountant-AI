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


def test_set_business_partner_control_accounts_calls_audited_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "partner_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1",
            "receivable_account_id": "30000000-0000-4000-8000-000000000001",
            "payable_account_id": None,
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/business-partners/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1/control-accounts",
            json={"receivable_account_id": "30000000-0000-4000-8000-000000000001"},
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert captured["url"].endswith("/rpc/set_business_partner_control_accounts")
    assert captured["json"]["p_receivable_account_id"] == "30000000-0000-4000-8000-000000000001"
    assert captured["json"]["p_payable_account_id"] is None
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_approve_commercial_invoice_calls_independent_approval_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "invoice_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1",
            "status": "approved",
            "approved_by": "approver-id",
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/commercial-invoices/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1/approve"
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["journal_created"] is False
    assert response.json()["journal_posted"] is False
    assert captured["url"].endswith("/rpc/approve_commercial_invoice")
    assert captured["json"]["p_invoice_id"] == "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1"


def test_create_commercial_invoice_journal_draft_calls_rpc_without_posting(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "invoice_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1",
            "journal_entry_id": "journal-id",
            "status": "journal_draft_created",
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/commercial-invoices/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1/journal-draft"
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["journal_posted"] is False
    assert captured["url"].endswith("/rpc/create_commercial_invoice_journal_draft")
    assert captured["json"]["p_invoice_id"] == "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1"


def test_approve_commercial_invoice_maps_permission_denial_to_403(monkeypatch):
    setup_user(monkeypatch)

    def fake_post(url, **kwargs):
        return SimpleNamespace(status_code=403, json=lambda: {"message": "permission denied"})

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/commercial-invoices/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1/approve"
        )
    finally:
        teardown_user()

    assert response.status_code == 403


def test_update_commercial_invoice_draft_calls_audited_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "invoice_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1",
            "status": "draft",
            "total_amount": "12.4822",
            "line_count": 1,
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.put(
            "/v1/organizations/org-1/companies/company-1/commercial-invoices/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1",
            json={
                "partner_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1",
                "document_number": "INV-2026-001-REV",
                "document_date": "2026-12-02",
                "due_date": "2026-12-31",
                "currency": "egp",
                "notes": "Corrected draft",
                "lines": [{
                    "account_id": "revenue-account-id",
                    "description": "Consulting services",
                    "quantity": "1.2345",
                    "unit_price": "10.1111",
                }],
            },
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["draft_only"] is True
    assert response.json()["journal_created"] is False
    assert response.json()["journal_posted"] is False
    assert captured["url"].endswith("/rpc/update_commercial_invoice_draft")
    assert captured["json"]["p_document_number"] == "INV-2026-001-REV"
    assert captured["json"]["p_lines"][0]["line_total"] == "12.4822"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_update_commercial_invoice_draft_maps_permission_denial_to_403(monkeypatch):
    setup_user(monkeypatch)

    def fake_post(url, **kwargs):
        return SimpleNamespace(status_code=403, json=lambda: {"message": "permission denied"})

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.put(
            "/v1/organizations/org-1/companies/company-1/commercial-invoices/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1",
            json={
                "partner_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1",
                "document_number": "INV-2026-001",
                "document_date": "2026-12-02",
                "currency": "EGP",
                "lines": [{
                    "account_id": "revenue-account-id",
                    "description": "Consulting services",
                    "quantity": "1",
                    "unit_price": "10",
                }],
            },
        )
    finally:
        teardown_user()

    assert response.status_code == 403


def test_void_commercial_invoice_draft_calls_audited_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "invoice_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1",
            "status": "voided",
            "void_reason": "Duplicate source document",
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/commercial-invoices/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1/void",
            json={"reason": "Duplicate source document"},
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["commercial_invoice"]["status"] == "voided"
    assert response.json()["journal_created"] is False
    assert response.json()["journal_posted"] is False
    assert captured["url"].endswith("/rpc/void_commercial_invoice_draft")
    assert captured["json"]["p_reason"] == "Duplicate source document"


def test_void_commercial_invoice_requires_a_reason(monkeypatch):
    setup_user(monkeypatch)
    try:
        response = client.post(
            "/v1/companies/company-1/commercial-invoices/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1/void",
            json={"reason": "bad"},
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_void_commercial_invoice_maps_permission_denial_to_403(monkeypatch):
    setup_user(monkeypatch)

    def fake_post(url, **kwargs):
        return SimpleNamespace(status_code=403, json=lambda: {"message": "permission denied"})

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/commercial-invoices/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1/void",
            json={"reason": "Duplicate source document"},
        )
    finally:
        teardown_user()
    assert response.status_code == 403


def test_approve_commercial_invoice_reports_credit_limit_and_hides_other_errors(monkeypatch):
    setup_user(monkeypatch)
    message = {"value": "Customer credit limit exceeded"}
    monkeypatch.setattr("app.main.httpx.post", lambda url, **kwargs: SimpleNamespace(
        status_code=400, json=lambda: {"message": message["value"]}))
    url = "/v1/companies/company-1/commercial-invoices/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1/approve"
    try:
        limited = client.post(url)
        message["value"] = "internal database detail"
        other = client.post(url)
    finally:
        teardown_user()

    assert limited.status_code == 422
    assert limited.json()["detail"] == "Customer credit limit exceeded"
    assert other.json()["detail"] == "Invoice approval was rejected"
