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
