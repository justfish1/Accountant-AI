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


def payment_payload():
    return {
        "partner_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c1",
        "payment_type": "customer_receipt",
        "payment_number": "RCT-2026-001",
        "payment_date": "2026-12-10",
        "currency": "egp",
        "amount": "75.0000",
        "cash_account_id": "30000000-0000-4000-8000-000000000010",
        "allocations": [{
            "invoice_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c2",
            "amount": "75.0000",
        }],
    }



def test_set_cash_bank_account_calls_audited_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "account_id": "30000000-0000-4000-8000-000000000010",
            "is_cash_bank": True,
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/accounts/30000000-0000-4000-8000-000000000010/cash-bank",
            json={"enabled": True},
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["account"]["is_cash_bank"] is True
    assert captured["url"].endswith("/rpc/set_cash_bank_account")
    assert captured["json"]["p_enabled"] is True
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"

def test_create_commercial_payment_calls_rpc_and_keeps_it_draft(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "payment_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3",
            "status": "draft",
            "amount": "75.0000",
            "allocated_amount": "75.0000",
            "unapplied_amount": "0.0000",
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/commercial-payments",
            json=payment_payload(),
        )
    finally:
        teardown_user()

    assert response.status_code == 201
    assert response.json()["draft_only"] is True
    assert response.json()["journal_created"] is False
    assert response.json()["journal_posted"] is False
    assert captured["url"].endswith("/rpc/create_commercial_payment")
    assert captured["json"]["p_currency"] == "EGP"
    assert captured["json"]["p_amount"] == "75.0000"
    assert captured["json"]["p_allocations"][0]["amount"] == "75.0000"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_create_commercial_payment_rejects_overallocation_before_rpc(monkeypatch):
    setup_user(monkeypatch)
    payload = payment_payload()
    payload["amount"] = "50.0000"
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/commercial-payments",
            json=payload,
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_create_commercial_payment_rejects_duplicate_invoice_allocations(monkeypatch):
    setup_user(monkeypatch)
    payload = payment_payload()
    payload["allocations"].append(dict(payload["allocations"][0]))
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/commercial-payments",
            json=payload,
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_create_commercial_payment_maps_permission_denial_to_403(monkeypatch):
    setup_user(monkeypatch)

    def fake_post(url, **kwargs):
        return SimpleNamespace(status_code=403, json=lambda: {"message": "permission denied"})

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/commercial-payments",
            json=payment_payload(),
        )
    finally:
        teardown_user()
    assert response.status_code == 403


def test_list_commercial_payments_filters_payment_type(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_get(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "payment_number": "RCT-1",
            "payment_type": "customer_receipt",
            "status": "draft",
            "status": "reversed",
            "reversal_journal_entry_id": "90000000-0000-4000-8000-000000000041",
        }])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get(
            "/v1/companies/company-1/commercial-payments?payment_type=customer_receipt&limit=25"
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["commercial_payments"][0]["payment_type"] == "customer_receipt"
    assert response.json()["commercial_payments"][0]["status"] == "reversed"
    assert response.json()["commercial_payments"][0]["reversal_journal_entry_id"]
    assert "reversal_journal_entry_id" in captured["params"]["select"]
    assert captured["params"]["payment_type"] == "eq.customer_receipt"
    assert captured["params"]["limit"] == "25"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_invoice_balances_read_posted_payment_only_view(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_get(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "invoice_id": "invoice-1",
            "outstanding_amount": "25.0000",
            "settled_amount": "75.0000",
        }])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get("/v1/companies/company-1/invoice-balances")
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["invoice_balances"][0]["outstanding_amount"] == "25.0000"
    assert captured["url"].endswith("/rest/v1/commercial_invoice_balances")
    assert captured["params"]["outstanding_amount"] == "gt.0"
    assert "reserved_amount,available_to_allocate" in captured["params"]["select"]


def test_invoice_aging_returns_currency_scoped_buckets(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_get(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "partner_id": "partner-1",
            "document_type": "sales_invoice",
            "currency": "EGP",
            "invoice_count": 2,
            "current_amount": "10.0000",
            "overdue_1_30": "20.0000",
            "overdue_31_60": "30.0000",
            "overdue_61_90": "40.0000",
            "overdue_over_90": "50.0000",
            "total_outstanding": "150.0000",
        }])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get("/v1/companies/company-1/invoice-aging")
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["invoice_aging"][0]["overdue_over_90"] == "50.0000"
    assert captured["url"].endswith("/rest/v1/commercial_invoice_aging")
    assert captured["params"]["company_id"] == "eq.company-1"
    assert "overdue_1_30" in captured["params"]["select"]
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_approve_commercial_payment_calls_independent_approval_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "payment_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3", "status": "approved", "approved_by": "approver-id"
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post("/v1/companies/company-1/commercial-payments/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3/approve")
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["journal_posted"] is False
    assert captured["url"].endswith("/rpc/approve_commercial_payment")
    assert captured["json"]["p_payment_id"] == "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3"


def test_create_payment_journal_draft_never_posts(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "payment_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3",
            "journal_entry_id": "journal-1",
            "status": "journal_draft_created",
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/commercial-payments/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3/journal-draft"
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["journal_posted"] is False
    assert captured["url"].endswith("/rpc/create_commercial_payment_journal_draft")
    assert captured["json"]["p_payment_id"] == "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3"


def test_void_payment_draft_requires_audit_reason(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "payment_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3", "status": "voided"
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/commercial-payments/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3/void",
            json={"reason": "Duplicate receipt entry"},
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert captured["url"].endswith("/rpc/void_commercial_payment_draft")
    assert captured["json"]["p_reason"] == "Duplicate receipt entry"

def test_create_commercial_payment_rejects_unconfirmed_rpc_result(monkeypatch):
    setup_user(monkeypatch)

    def fake_post(url, **kwargs):
        return SimpleNamespace(status_code=200, json=lambda: [])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/commercial-payments",
            json=payment_payload(),
        )
    finally:
        teardown_user()

    assert response.status_code == 502
    assert response.json()["detail"] == "Commercial payment save could not be confirmed"


def test_list_commercial_payments_rejects_non_list_upstream_payload(monkeypatch):
    setup_user(monkeypatch)

    def fake_get(url, **kwargs):
        return SimpleNamespace(status_code=200, json=lambda: {"unexpected": "object"})

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get("/v1/companies/company-1/commercial-payments")
    finally:
        teardown_user()

    assert response.status_code == 502
    assert response.json()["detail"] == "Invalid commercial payment response"

def test_approve_commercial_payment_rejects_unconfirmed_rpc_result(monkeypatch):
    setup_user(monkeypatch)

    def fake_post(url, **kwargs):
        return SimpleNamespace(status_code=200, json=lambda: [])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/commercial-payments/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3/approve"
        )
    finally:
        teardown_user()

    assert response.status_code == 502
    assert response.json()["detail"] == "Payment approval could not be confirmed"


def test_void_commercial_payment_rejects_unconfirmed_rpc_result(monkeypatch):
    setup_user(monkeypatch)

    def fake_post(url, **kwargs):
        return SimpleNamespace(status_code=200, json=lambda: [])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/commercial-payments/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3/void",
            json={"reason": "Duplicate receipt entry"},
        )
    finally:
        teardown_user()

    assert response.status_code == 502
    assert response.json()["detail"] == "Payment void could not be confirmed"


def test_create_payment_journal_draft_rejects_unconfirmed_rpc_result(monkeypatch):
    setup_user(monkeypatch)

    def fake_post(url, **kwargs):
        return SimpleNamespace(status_code=200, json=lambda: [])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/commercial-payments/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3/journal-draft"
        )
    finally:
        teardown_user()

    assert response.status_code == 502
    assert response.json()["detail"] == "Payment journal draft could not be confirmed"

def test_invoice_balances_rejects_non_list_upstream_payload(monkeypatch):
    setup_user(monkeypatch)

    def fake_get(url, **kwargs):
        return SimpleNamespace(status_code=200, json=lambda: {"unexpected": "object"})

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get("/v1/companies/company-1/invoice-balances")
    finally:
        teardown_user()

    assert response.status_code == 502
    assert response.json()["detail"] == "Invalid invoice balance response"


def test_invoice_aging_rejects_non_list_upstream_payload(monkeypatch):
    setup_user(monkeypatch)

    def fake_get(url, **kwargs):
        return SimpleNamespace(status_code=200, json=lambda: {"unexpected": "object"})

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get("/v1/companies/company-1/invoice-aging")
    finally:
        teardown_user()

    assert response.status_code == 502
    assert response.json()["detail"] == "Invalid invoice aging response"

def test_approve_commercial_payment_rejects_wrong_identity_or_state(monkeypatch):
    setup_user(monkeypatch)

    def fake_post(url, **kwargs):
        return SimpleNamespace(status_code=200, json=lambda: [{
            "payment_id": "different-payment",
            "status": "draft",
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/commercial-payments/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3/approve"
        )
    finally:
        teardown_user()

    assert response.status_code == 502
    assert response.json()["detail"] == "Payment approval could not be confirmed"


def test_void_commercial_payment_rejects_wrong_identity_or_state(monkeypatch):
    setup_user(monkeypatch)

    def fake_post(url, **kwargs):
        return SimpleNamespace(status_code=200, json=lambda: [{
            "payment_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3",
            "status": "approved",
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/commercial-payments/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3/void",
            json={"reason": "Duplicate receipt entry"},
        )
    finally:
        teardown_user()

    assert response.status_code == 502
    assert response.json()["detail"] == "Payment void could not be confirmed"


def test_payment_journal_draft_rejects_wrong_identity_or_missing_journal(monkeypatch):
    setup_user(monkeypatch)

    def fake_post(url, **kwargs):
        return SimpleNamespace(status_code=200, json=lambda: [{
            "payment_id": "different-payment",
            "status": "journal_draft_created",
            "journal_entry_id": "journal-1",
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/commercial-payments/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3/journal-draft"
        )
    finally:
        teardown_user()

    assert response.status_code == 502
    assert response.json()["detail"] == "Payment journal draft could not be confirmed"

def test_create_commercial_payment_rejects_missing_payment_identity(monkeypatch):
    setup_user(monkeypatch)

    def fake_post(url, **kwargs):
        return SimpleNamespace(status_code=200, json=lambda: [{
            "status": "draft",
            "amount": "75.0000",
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/commercial-payments",
            json=payment_payload(),
        )
    finally:
        teardown_user()

    assert response.status_code == 502
    assert response.json()["detail"] == "Commercial payment save could not be confirmed"

def test_create_commercial_payment_reversal_uses_module_specific_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured["json"] = kwargs["json"]
        return SimpleNamespace(status_code=200, json=lambda: [{
            "payment_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3",
            "status": "reversal_draft_created",
            "reversal_journal_entry_id": "90000000-0000-4000-8000-000000000041",
            "journal_status": "draft",
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/commercial-payments/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3/reverse",
            json={
                "period_id": "25000000-0000-4000-8000-000000000041",
                "reversal_date": "2026-12-15",
                "description": "Reverse duplicate supplier payment",
            },
        )
    finally:
        teardown_user()

    assert response.status_code == 201
    assert captured["url"].endswith("/rpc/create_commercial_payment_reversal")
    assert captured["json"] == {
        "p_company_id": "company-1",
        "p_payment_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3",
        "p_period_id": "25000000-0000-4000-8000-000000000041",
        "p_reversal_date": "2026-12-15",
        "p_description": "Reverse duplicate supplier payment",
    }
    assert response.json()["commercial_payment_reversal"]["status"] == "reversal_draft_created"

def test_cancel_commercial_payment_reversal_uses_module_specific_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured["json"] = kwargs["json"]
        return SimpleNamespace(status_code=200, json=lambda: [{
            "payment_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3",
            "status": "cancelled",
            "cancelled_journal_entry_id": "90000000-0000-4000-8000-000000000041",
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/commercial-payments/9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3/cancel-reversal"
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert captured["url"].endswith("/rpc/cancel_commercial_payment_reversal")
    assert captured["json"] == {
        "p_company_id": "company-1",
        "p_payment_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3",
    }
    assert response.json()["commercial_payment_reversal"]["status"] == "cancelled"

def test_list_pending_commercial_payment_reversals_uses_tenant_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured["json"] = kwargs["json"]
        return SimpleNamespace(status_code=200, json=lambda: [{
            "payment_id": "9a7c32a8-5ef3-45ef-8d74-9a6b15d0d0c3",
            "reversal_journal_entry_id": "90000000-0000-4000-8000-000000000041",
            "requested_at": "2026-12-15T10:00:00Z",
            "journal_status": "draft",
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.get("/v1/companies/company-1/commercial-payment-reversals")
    finally:
        teardown_user()

    assert response.status_code == 200
    assert captured["url"].endswith("/rpc/list_commercial_payment_reversal_requests")
    assert captured["json"] == {"p_company_id": "company-1"}
    assert response.json()["payment_reversals"][0]["journal_status"] == "draft"
