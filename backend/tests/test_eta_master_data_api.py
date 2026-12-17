from types import SimpleNamespace

import httpx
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


def test_list_eta_master_data_reads_all_company_scoped_resources(monkeypatch):
    setup_user(monkeypatch)
    calls = []

    def fake_get(url, **kwargs):
        calls.append((url, kwargs))
        return SimpleNamespace(status_code=200, json=lambda: [{"id": "row-1"}])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get("/v1/companies/company-1/eta/master-data")
    finally:
        teardown_user()

    assert response.status_code == 200
    payload = response.json()
    assert payload["read_only"] is True
    assert set(payload["eta_master_data"]) == {
        "company_profiles", "partner_mappings", "item_mappings", "tax_mappings", "document_schemas"
    }
    assert len(calls) == 5
    assert all(call[1]["params"]["company_id"] == "eq.company-1" for call in calls)
    assert all(call[1]["headers"]["Authorization"] == "Bearer verified-access-token" for call in calls)


def test_list_eta_master_data_maps_rls_denial_to_403(monkeypatch):
    setup_user(monkeypatch)
    monkeypatch.setattr("app.main.httpx.get", lambda *_args, **_kwargs: SimpleNamespace(status_code=403))
    try:
        response = client.get("/v1/companies/company-1/eta/master-data")
    finally:
        teardown_user()
    assert response.status_code == 403


def test_approve_eta_mapping_calls_authorized_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "mapping_kind": "item", "mapping_id": "50000000-0000-4000-8000-000000000041",
            "status": "approved", "approved_by": "verified-user-id"
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/eta/master-data/approve",
            json={"mapping_kind": "item", "mapping_id": "50000000-0000-4000-8000-000000000041"},
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["approval"]["status"] == "approved"
    assert captured["url"].endswith("/rpc/approve_eta_master_data_mapping")
    assert captured["json"] == {
        "p_company_id": "company-1",
        "p_mapping_kind": "item",
        "p_mapping_id": "50000000-0000-4000-8000-000000000041",
    }
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_approve_eta_mapping_rejects_unknown_mapping_kind(monkeypatch):
    setup_user(monkeypatch)
    try:
        response = client.post(
            "/v1/companies/company-1/eta/master-data/approve",
            json={"mapping_kind": "unknown", "mapping_id": "50000000-0000-4000-8000-000000000041"},
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_approve_eta_mapping_maps_permission_denial_to_403(monkeypatch):
    setup_user(monkeypatch)
    monkeypatch.setattr("app.main.httpx.post", lambda *_args, **_kwargs: SimpleNamespace(status_code=403))
    try:
        response = client.post(
            "/v1/companies/company-1/eta/master-data/approve",
            json={"mapping_kind": "partner", "mapping_id": "50000000-0000-4000-8000-000000000041"},
        )
    finally:
        teardown_user()
    assert response.status_code == 403


def test_list_eta_master_data_handles_transport_failure(monkeypatch):
    setup_user(monkeypatch)

    def fail(*_args, **_kwargs):
        raise httpx.ConnectError("network unavailable")

    monkeypatch.setattr("app.main.httpx.get", fail)
    try:
        response = client.get("/v1/companies/company-1/eta/master-data")
    finally:
        teardown_user()
    assert response.status_code == 503



def test_save_eta_mapping_creates_pending_mapping_through_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "mapping_kind": "item", "mapping_id": "50000000-0000-4000-8000-000000000051", "status": "pending"
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/20000000-0000-4000-8000-000000000051/eta/master-data/save",
            json={
                "mapping_kind": "item",
                "payload": {
                    "item_id": "50000000-0000-4000-8000-000000000052",
                    "eta_item_type": "EGS",
                    "eta_item_code": "TAXPAYER-VERIFIED-CODE",
                    "eta_unit_type": "EA",
                },
            },
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["requires_independent_approval"] is True
    assert response.json()["mapping"]["status"] == "pending"
    assert captured["url"].endswith("/rpc/save_eta_master_data_mapping")
    assert captured["json"]["p_mapping_kind"] == "item"
    assert captured["json"]["p_mapping_id"] is None
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_save_eta_mapping_edits_only_with_mapping_id(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "mapping_kind": "company_profile", "mapping_id": "50000000-0000-4000-8000-000000000053", "status": "pending"
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/20000000-0000-4000-8000-000000000051/eta/master-data/save",
            json={
                "mapping_kind": "company_profile",
                "mapping_id": "50000000-0000-4000-8000-000000000053",
                "payload": {
                    "branch_code": "BR-01", "issuer_type": "B", "taxpayer_id": "123456789",
                    "legal_name": "Verified Taxpayer", "taxpayer_activity_code": "6201",
                    "address": {"country": "EG", "street": "Example"},
                },
            },
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert captured["json"]["p_mapping_id"] == "50000000-0000-4000-8000-000000000053"


def test_save_eta_mapping_rejects_unknown_fields_and_invalid_item_type(monkeypatch):
    setup_user(monkeypatch)
    try:
        unknown = client.post(
            "/v1/companies/company-1/eta/master-data/save",
            json={"mapping_kind": "tax", "payload": {
                "tax_code_id": "50000000-0000-4000-8000-000000000054",
                "eta_tax_type": "T1", "eta_sub_type": "V001", "rate": 14
            }},
        )
        invalid = client.post(
            "/v1/companies/company-1/eta/master-data/save",
            json={"mapping_kind": "item", "payload": {
                "item_id": "50000000-0000-4000-8000-000000000055",
                "eta_item_type": "guess", "eta_item_code": "CODE", "eta_unit_type": "EA"
            }},
        )
    finally:
        teardown_user()
    assert unknown.status_code == 422
    assert invalid.status_code == 422


def test_save_eta_mapping_maps_database_permission_denial(monkeypatch):
    setup_user(monkeypatch)
    monkeypatch.setattr("app.main.httpx.post", lambda *_args, **_kwargs: SimpleNamespace(status_code=403))
    try:
        response = client.post(
            "/v1/companies/company-1/eta/master-data/save",
            json={"mapping_kind": "tax", "payload": {
                "tax_code_id": "50000000-0000-4000-8000-000000000056",
                "eta_tax_type": "T1", "eta_sub_type": "V001"
            }},
        )
    finally:
        teardown_user()
    assert response.status_code == 403



def test_eta_master_data_options_are_company_scoped(monkeypatch):
    setup_user(monkeypatch)
    calls = []

    def fake_get(url, **kwargs):
        calls.append((url, kwargs))
        return SimpleNamespace(status_code=200, json=lambda: [{"id": "row-1"}])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get("/v1/companies/company-1/eta/master-data/options")
    finally:
        teardown_user()
    assert response.status_code == 200
    assert set(response.json()["options"]) == {"partners", "items", "tax_codes"}
    assert len(calls) == 3
    assert all(call[1]["params"]["company_id"] == "eq.company-1" for call in calls)
    assert all(call[1]["headers"]["Authorization"] == "Bearer verified-access-token" for call in calls)


def test_save_eta_mapping_returns_not_found_for_missing_pending_draft(monkeypatch):
    setup_user(monkeypatch)
    monkeypatch.setattr("app.main.httpx.post", lambda *_args, **_kwargs: SimpleNamespace(status_code=404))
    try:
        response = client.post(
            "/v1/companies/20000000-0000-4000-8000-000000000051/eta/master-data/save",
            json={"mapping_kind": "tax", "mapping_id": "50000000-0000-4000-8000-000000000057",
                  "payload": {"tax_code_id": "50000000-0000-4000-8000-000000000056",
                              "eta_tax_type": "T1", "eta_sub_type": "V001"}},
        )
    finally:
        teardown_user()
    assert response.status_code == 404


def test_save_eta_mapping_rejects_invalid_party_types_and_unsafe_address(monkeypatch):
    setup_user(monkeypatch)
    try:
        issuer = client.post(
            "/v1/companies/company-1/eta/master-data/save",
            json={"mapping_kind": "company_profile", "payload": {
                "branch_code": "BR-01", "issuer_type": "X", "taxpayer_id": "123456789",
                "legal_name": "Example Taxpayer", "taxpayer_activity_code": "6201",
                "address": {"country": "EG"}
            }},
        )
        address = client.post(
            "/v1/companies/company-1/eta/master-data/save",
            json={"mapping_kind": "company_profile", "payload": {
                "branch_code": "BR-01", "issuer_type": "B", "taxpayer_id": "123456789",
                "legal_name": "Example Taxpayer", "taxpayer_activity_code": "6201",
                "address": {"country": "EG", "unexpected": {"nested": "value"}}
            }},
        )
    finally:
        teardown_user()
    assert issuer.status_code == 422
    assert address.status_code == 422
