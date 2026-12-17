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


def tax_payload():
    return {
        "code": "VAT_STD",
        "name": "Standard VAT",
        "tax_type": "both",
        "tax_category": "standard",
        "rate_percent": "14.000000",
        "output_tax_account_id": "30000000-0000-4000-8000-000000000201",
        "input_tax_account_id": "30000000-0000-4000-8000-000000000202",
        "effective_from": "2026-01-01",
        "effective_to": None,
        "is_active": True,
    }


def test_set_company_tax_code_calls_audited_rpc_and_normalizes_code(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "tax_code_id": "tax-code-1",
            "code": "VAT_STD",
            "tax_type": "both",
            "tax_category": "standard",
            "rate_percent": "14.000000",
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        payload = tax_payload()
        payload["code"] = "vat_std"
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/tax-codes",
            json=payload,
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["rates_are_company_configured"] is True
    assert captured["url"].endswith("/rpc/set_company_tax_code")
    assert captured["json"]["p_code"] == "VAT_STD"
    assert captured["json"]["p_rate_percent"] == "14.000000"
    assert captured["json"]["p_output_tax_account_id"] == "30000000-0000-4000-8000-000000000201"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_list_company_tax_codes_returns_configured_rates(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_get(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "code": "VAT_STD", "rate_percent": "14.000000", "tax_category": "standard"
        }])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get("/v1/companies/company-1/tax-codes")
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["tax_codes"][0]["code"] == "VAT_STD"
    assert response.json()["rates_are_company_configured"] is True
    assert captured["params"]["company_id"] == "eq.company-1"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_tax_code_rejects_zero_rate_category_with_nonzero_rate(monkeypatch):
    setup_user(monkeypatch)
    payload = tax_payload()
    payload["tax_category"] = "zero_rated"
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/tax-codes",
            json=payload,
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_tax_code_rejects_missing_output_tax_account(monkeypatch):
    setup_user(monkeypatch)
    payload = tax_payload()
    payload["output_tax_account_id"] = None
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/tax-codes",
            json=payload,
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_tax_code_rejects_end_date_before_start_date(monkeypatch):
    setup_user(monkeypatch)
    payload = tax_payload()
    payload["effective_to"] = "2025-12-31"
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/tax-codes",
            json=payload,
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_tax_code_maps_permission_denial_to_403(monkeypatch):
    setup_user(monkeypatch)

    def fake_post(url, **kwargs):
        return SimpleNamespace(status_code=403, json=lambda: {"message": "permission denied"})

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/tax-codes",
            json=tax_payload(),
        )
    finally:
        teardown_user()
    assert response.status_code == 403


def test_apply_invoice_tax_calls_audited_rpc_with_line_mappings(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "invoice_id": "invoice-1",
            "subtotal_amount": "100.0000",
            "tax_total_amount": "14.0000",
            "total_amount": "114.0000",
            "line_count": 1,
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/commercial-invoices/30000000-0000-4000-8000-000000000304/tax",
            json={"lines": [{
                "line_id": "30000000-0000-4000-8000-000000000301",
                "tax_code_id": "30000000-0000-4000-8000-000000000302",
            }]},
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["tax_calculation"]["total_amount"] == "114.0000"
    assert captured["url"].endswith("/rpc/apply_commercial_invoice_tax")
    assert captured["json"]["p_company_id"] == "company-1"
    assert captured["json"]["p_line_tax"] == [{
        "line_id": "30000000-0000-4000-8000-000000000301",
        "tax_code_id": "30000000-0000-4000-8000-000000000302",
    }]
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_apply_invoice_tax_rejects_duplicate_line_mappings(monkeypatch):
    setup_user(monkeypatch)
    try:
        response = client.post(
        "/v1/companies/company-1/commercial-invoices/30000000-0000-4000-8000-000000000304/tax",
        json={"lines": [
            {"line_id": "30000000-0000-4000-8000-000000000301", "tax_code_id": "30000000-0000-4000-8000-000000000302"},
            {"line_id": "30000000-0000-4000-8000-000000000301", "tax_code_id": "30000000-0000-4000-8000-000000000303"},
        ]},
        )
    finally:
        teardown_user()
    assert response.status_code == 422
