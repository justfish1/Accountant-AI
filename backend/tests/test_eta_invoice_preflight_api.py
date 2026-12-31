from datetime import datetime, timezone
from types import SimpleNamespace

from pydantic import SecretStr

import httpx

from fastapi.testclient import TestClient

from app.main import app, get_current_user

client = TestClient(app)

COMPANY = "20000000-0000-4000-8000-000000000071"
INVOICE = "30000000-0000-4000-8000-000000000071"
PARTNER = "40000000-0000-4000-8000-000000000071"
ITEM = "50000000-0000-4000-8000-000000000071"
TAX = "60000000-0000-4000-8000-000000000071"
LINE = "70000000-0000-4000-8000-000000000071"


def setup_user(monkeypatch):
    app.dependency_overrides[get_current_user] = lambda: {
        "id": "verified-user-id", "access_token": "verified-access-token"
    }
    monkeypatch.setattr("app.main.get_settings", lambda: SimpleNamespace(
        supabase_url="https://example.supabase.co",
        supabase_publishable_key="sb_publishable_test",
        supabase_service_role_key=SecretStr("sb_secret_server_only"),
    ))


def teardown_user():
    app.dependency_overrides.clear()


def address(branch=None):
    value = {
        "country": "EG", "governate": "Cairo", "regionCity": "Nasr City",
        "street": "Test Street", "buildingNumber": "10",
    }
    if branch:
        value["branchId"] = branch
    return value


def base_rows():
    return {
        "companies": [{"id": COMPANY, "organization_id": "10000000-0000-4000-8000-000000000071"}],
        "organization_members": [{"role": "accountant"}],
        "commercial_invoices": [{
            "id": INVOICE, "organization_id": "10000000-0000-4000-8000-000000000071",
            "company_id": COMPANY, "partner_id": PARTNER, "document_type": "sales_invoice",
            "document_number": "INV-001", "document_date": "2026-12-16", "currency": "EGP",
            "status": "approved", "subtotal_amount": "100.0000",
            "tax_total_amount": "14.0000", "total_amount": "114.0000",
            "tax_calculated_at": "2026-12-16T10:00:00+00:00",
            "commercial_invoice_lines": [{
                "id": LINE, "line_number": 1, "description": "Test item",
                "quantity": "1.0000", "unit_price": "100.0000", "line_total": "100.0000",
                "tax_code_id": TAX, "tax_code_snapshot": "VAT14",
                "tax_category_snapshot": "vat", "tax_rate_percent": "14.000000",
                "tax_amount": "14.0000",
            }],
        }],
        "inventory_items": [{"id": ITEM, "sku": "SKU-1", "name": "Test item", "unit_of_measure": "each"}],
        "eta_company_profiles": [{
            "id": "81000000-0000-4000-8000-000000000071", "branch_code": "BR1", "issuer_type": "B", "taxpayer_id": "123456789",
            "legal_name": "Example Issuer", "taxpayer_activity_code": "1234",
            "address": address(),
        }],
        "eta_partner_mappings": [{
            "id": "82000000-0000-4000-8000-000000000071", "partner_id": PARTNER, "eta_party_type": "B", "eta_party_id": "987654321",
            "legal_name": "Example Customer", "address": address(),
        }],
        "eta_item_mappings": [{
            "id": "83000000-0000-4000-8000-000000000071", "item_id": ITEM, "eta_item_type": "EGS", "eta_item_code": "EG-ITEM-001",
            "eta_unit_type": "EA",
        }],
        "eta_tax_mappings": [{
            "id": "84000000-0000-4000-8000-000000000071", "tax_code_id": TAX, "eta_tax_type": "T1", "eta_sub_type": "V001",
        }],
        "eta_document_schemas": [{
            "id": "80000000-0000-4000-8000-000000000071", "document_type": "i",
            "document_type_version": "1.0", "schema_sha256": "a" * 64,
            "schema_json_base64": "eyJ0eXBlIjoib2JqZWN0In0=",
            "effective_from": "2026-01-01T00:00:00+00:00", "effective_to": None,
        }],
    }


def test_eta_preflight_builds_valid_unsigned_document_and_persists_audit(monkeypatch):
    setup_user(monkeypatch)
    rows = base_rows()
    calls = []
    writes = []

    def fake_get(url, **kwargs):
        table = url.rsplit("/", 1)[-1]
        calls.append((table, kwargs))
        return SimpleNamespace(status_code=200, json=lambda: rows.get(table, []))

    def fake_post(url, **kwargs):
        writes.append((url, kwargs))
        return SimpleNamespace(status_code=200, json=lambda: [{
            "preflight_run_id": "90000000-0000-4000-8000-000000000071",
            "result_status": "valid",
            "created_at": "2026-12-17T10:00:00+00:00",
        }])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            f"/v1/companies/{COMPANY}/commercial-invoices/{INVOICE}/eta-preflight",
            json={
                "date_time_issued": "2026-12-16T10:00:00Z",
                "line_item_mappings": [{"line_id": LINE, "item_id": ITEM}],
            },
        )
    finally:
        teardown_user()

    assert response.status_code == 200, response.text
    body = response.json()
    assert body["preflight"]["valid"] is True
    assert body["preflight"]["document_type_version"] == "1.0"
    assert body["signed"] is False
    assert body["submitted_to_eta"] is False
    assert body["accounting_journal_created"] is False
    assert body["document"]["issuer"]["id"] == "123456789"
    assert body["document"]["invoiceLines"][0]["itemCode"] == "EG-ITEM-001"
    assert body["document"]["totalAmount"] == "114.0000"
    assert body["preflight"]["preflight_run_id"] == "90000000-0000-4000-8000-000000000071"
    assert len(body["preflight"]["document_sha256"]) == 64
    assert len(calls) == 9
    assert len(writes) == 1
    assert writes[0][0].endswith("/rpc/record_eta_invoice_preflight")
    assert writes[0][1]["json"]["p_result_status"] == "valid"
    assert writes[0][1]["json"]["p_actor_user_id"] == "verified-user-id"
    assert writes[0][1]["headers"]["Authorization"] == "Bearer sb_secret_server_only"
    assert writes[0][1]["headers"]["apikey"] == "sb_secret_server_only"
    assert writes[0][1]["json"]["p_schema_id"] == rows["eta_document_schemas"][0]["id"]
    mapping_snapshot = writes[0][1]["json"]["p_mapping_snapshot"]
    assert mapping_snapshot["issuer_profile_id"] == "81000000-0000-4000-8000-000000000071"
    assert mapping_snapshot["partner_mapping_id"] == "82000000-0000-4000-8000-000000000071"
    assert mapping_snapshot["line_mappings"][0]["eta_item_mapping_id"] == "83000000-0000-4000-8000-000000000071"
    assert mapping_snapshot["line_mappings"][0]["eta_tax_mapping_id"] == "84000000-0000-4000-8000-000000000071"


def test_eta_preflight_requires_approved_invoice_before_loading_mappings(monkeypatch):
    setup_user(monkeypatch)
    rows = base_rows()
    rows["commercial_invoices"][0]["status"] = "draft"
    monkeypatch.setattr(
        "app.main.httpx.get",
        lambda url, **_kwargs: SimpleNamespace(
            status_code=200, json=lambda: rows.get(url.rsplit("/", 1)[-1], [])
        ),
    )
    try:
        response = client.post(
            f"/v1/companies/{COMPANY}/commercial-invoices/{INVOICE}/eta-preflight",
            json={
                "date_time_issued": "2026-12-16T10:00:00Z",
                "line_item_mappings": [{"line_id": LINE, "item_id": ITEM}],
            },
        )
    finally:
        teardown_user()
    assert response.status_code == 409


def test_eta_preflight_rejects_incomplete_explicit_line_item_mapping(monkeypatch):
    setup_user(monkeypatch)
    rows = base_rows()
    monkeypatch.setattr(
        "app.main.httpx.get",
        lambda url, **_kwargs: SimpleNamespace(
            status_code=200, json=lambda: rows.get(url.rsplit("/", 1)[-1], [])
        ),
    )
    try:
        response = client.post(
            f"/v1/companies/{COMPANY}/commercial-invoices/{INVOICE}/eta-preflight",
            json={
                "date_time_issued": "2026-12-16T10:00:00Z",
                "line_item_mappings": [],
            },
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_eta_preflight_rejects_missing_approved_item_mapping(monkeypatch):
    setup_user(monkeypatch)
    rows = base_rows()
    rows["eta_item_mappings"] = []
    monkeypatch.setattr(
        "app.main.httpx.get",
        lambda url, **_kwargs: SimpleNamespace(
            status_code=200, json=lambda: rows.get(url.rsplit("/", 1)[-1], [])
        ),
    )
    try:
        response = client.post(
            f"/v1/companies/{COMPANY}/commercial-invoices/{INVOICE}/eta-preflight",
            json={
                "date_time_issued": "2026-12-16T10:00:00Z",
                "line_item_mappings": [{"line_id": LINE, "item_id": ITEM}],
            },
        )
    finally:
        teardown_user()
    assert response.status_code == 409


def test_eta_preflight_rejects_foreign_currency_and_unapproved_roles(monkeypatch):
    setup_user(monkeypatch)
    rows = base_rows()
    rows["commercial_invoices"][0]["currency"] = "USD"
    monkeypatch.setattr(
        "app.main.httpx.get",
        lambda url, **_kwargs: SimpleNamespace(
            status_code=200, json=lambda: rows.get(url.rsplit("/", 1)[-1], [])
        ),
    )
    try:
        response = client.post(
            f"/v1/companies/{COMPANY}/commercial-invoices/{INVOICE}/eta-preflight",
            json={
                "date_time_issued": "2026-12-16T10:00:00Z",
                "line_item_mappings": [{"line_id": LINE, "item_id": ITEM}],
            },
        )
    finally:
        teardown_user()
    assert response.status_code == 422



def test_eta_preflight_fails_closed_when_audit_evidence_cannot_be_saved(monkeypatch):
    setup_user(monkeypatch)
    rows = base_rows()
    monkeypatch.setattr(
        "app.main.httpx.get",
        lambda url, **_kwargs: SimpleNamespace(
            status_code=200, json=lambda: rows.get(url.rsplit("/", 1)[-1], [])
        ),
    )
    monkeypatch.setattr(
        "app.main.httpx.post",
        lambda *_args, **_kwargs: SimpleNamespace(status_code=503, json=lambda: {}),
    )
    try:
        response = client.post(
            f"/v1/companies/{COMPANY}/commercial-invoices/{INVOICE}/eta-preflight",
            json={
                "date_time_issued": "2026-12-16T10:00:00Z",
                "line_item_mappings": [{"line_id": LINE, "item_id": ITEM}],
            },
        )
    finally:
        teardown_user()
    assert response.status_code == 502
    assert response.json()["detail"] == "Unable to save ETA preflight audit evidence"


def test_eta_preflight_history_is_read_only_and_company_invoice_scoped(monkeypatch):
    setup_user(monkeypatch)
    history = [{
        "id": "91000000-0000-4000-8000-000000000071",
        "schema_id": "80000000-0000-4000-8000-000000000071",
        "schema_sha256": "a" * 64,
        "issue_time": "2026-12-16T10:00:00+00:00",
        "result_status": "valid",
        "document_sha256": "b" * 64,
        "validation_errors": [],
        "created_at": "2026-12-17T10:00:00+00:00",
    }]
    calls = []

    def fake_get(url, **kwargs):
        table = url.rsplit("/", 1)[-1]
        calls.append((table, kwargs))
        rows = {
            "companies": [{"id": COMPANY}],
            "commercial_invoices": [{"id": INVOICE}],
            "eta_invoice_preflight_runs": history,
        }
        return SimpleNamespace(status_code=200, json=lambda: rows.get(table, []))

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get(
            f"/v1/companies/{COMPANY}/commercial-invoices/{INVOICE}/eta-preflight-runs?limit=2"
        )
    finally:
        teardown_user()

    assert response.status_code == 200, response.text
    body = response.json()
    assert body["read_only"] is True
    assert body["limit"] == 2
    assert body["preflight_runs"] == history
    assert [call[0] for call in calls] == [
        "companies", "commercial_invoices", "eta_invoice_preflight_runs"
    ]
    history_params = calls[-1][1]["params"]
    assert history_params["company_id"] == f"eq.{COMPANY}"
    assert history_params["invoice_id"] == f"eq.{INVOICE}"
    assert history_params["limit"] == "2"


def test_eta_preflight_history_does_not_query_runs_for_another_company_invoice(monkeypatch):
    setup_user(monkeypatch)
    calls = []

    def fake_get(url, **kwargs):
        table = url.rsplit("/", 1)[-1]
        calls.append(table)
        rows = {"companies": [{"id": COMPANY}], "commercial_invoices": []}
        return SimpleNamespace(status_code=200, json=lambda: rows.get(table, []))

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get(
            f"/v1/companies/{COMPANY}/commercial-invoices/{INVOICE}/eta-preflight-runs"
        )
    finally:
        teardown_user()

    assert response.status_code == 404
    assert calls == ["companies", "commercial_invoices"]


def test_eta_preflight_history_rejects_limits_outside_supported_range(monkeypatch):
    setup_user(monkeypatch)
    calls = []
    monkeypatch.setattr("app.main.httpx.get", lambda *args, **kwargs: calls.append(args))
    try:
        too_small = client.get(
            f"/v1/companies/{COMPANY}/commercial-invoices/{INVOICE}/eta-preflight-runs?limit=0"
        )
        too_large = client.get(
            f"/v1/companies/{COMPANY}/commercial-invoices/{INVOICE}/eta-preflight-runs?limit=101"
        )
    finally:
        teardown_user()
    assert too_small.status_code == 422
    assert too_large.status_code == 422
    assert calls == []


def test_eta_preflight_history_stops_when_company_access_is_denied(monkeypatch):
    setup_user(monkeypatch)
    calls = []

    def fake_get(url, **kwargs):
        calls.append(url.rsplit("/", 1)[-1])
        return SimpleNamespace(status_code=403, json=lambda: [])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get(
            f"/v1/companies/{COMPANY}/commercial-invoices/{INVOICE}/eta-preflight-runs"
        )
    finally:
        teardown_user()
    assert response.status_code == 403
    assert calls == ["companies"]


def test_eta_preflight_history_fails_closed_when_history_service_is_unavailable(monkeypatch):
    setup_user(monkeypatch)

    def fake_get(url, **kwargs):
        table = url.rsplit("/", 1)[-1]
        if table == "eta_invoice_preflight_runs":
            return SimpleNamespace(status_code=503, json=lambda: [])
        rows = {"companies": [{"id": COMPANY}], "commercial_invoices": [{"id": INVOICE}]}
        return SimpleNamespace(status_code=200, json=lambda: rows[table])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get(
            f"/v1/companies/{COMPANY}/commercial-invoices/{INVOICE}/eta-preflight-runs"
        )
    finally:
        teardown_user()
    assert response.status_code == 502
    assert response.json()["detail"] == "Unable to retrieve ETA preflight history"


def test_eta_preflight_history_rejects_malformed_history_payload(monkeypatch):
    setup_user(monkeypatch)

    def fake_get(url, **kwargs):
        table = url.rsplit("/", 1)[-1]
        if table == "eta_invoice_preflight_runs":
            return SimpleNamespace(status_code=200, json=lambda: {"unexpected": "object"})
        rows = {"companies": [{"id": COMPANY}], "commercial_invoices": [{"id": INVOICE}]}
        return SimpleNamespace(status_code=200, json=lambda: rows[table])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get(
            f"/v1/companies/{COMPANY}/commercial-invoices/{INVOICE}/eta-preflight-runs"
        )
    finally:
        teardown_user()
    assert response.status_code == 502
    assert response.json()["detail"] == "Invalid ETA preflight history response"


def test_eta_preflight_history_returns_service_unavailable_on_network_failure(monkeypatch):
    setup_user(monkeypatch)

    def fail_get(url, **kwargs):
        raise httpx.ConnectError("synthetic connection failure", request=httpx.Request("GET", url))

    monkeypatch.setattr("app.main.httpx.get", fail_get)
    try:
        response = client.get(
            f"/v1/companies/{COMPANY}/commercial-invoices/{INVOICE}/eta-preflight-runs"
        )
    finally:
        teardown_user()
    assert response.status_code == 503
    assert response.json()["detail"] == "ETA preflight history service temporarily unavailable"
