from types import SimpleNamespace

from fastapi.testclient import TestClient
from pydantic import SecretStr

from app.main import app, get_current_user, _supabase_service_headers

client = TestClient(app)


def setup_user():
    app.dependency_overrides[get_current_user] = lambda: {
        "id": "verified-user-id", "access_token": "verified-access-token"
    }


def teardown_user():
    app.dependency_overrides.clear()


def settings(*, intermediary=False):
    return SimpleNamespace(
        supabase_url="https://example.supabase.co",
        supabase_publishable_key="sb_publishable_test",
        supabase_service_role_key=SecretStr("sb_secret_server_only"),
        eta_preprod_client_id="eta-client",
        eta_preprod_client_secret=SecretStr("eta-secret"),
        eta_preprod_intermediary_mode=intermediary,
        eta_preprod_timeout_seconds=10,
    )



def company_access_response(rows=None, status_code=200):
    return SimpleNamespace(status_code=status_code, json=lambda: rows if rows is not None else [{
        "id": "20000000-0000-4000-8000-000000000071",
        "organization_id": "10000000-0000-4000-8000-000000000071"
    }])



def membership_response(role="admin", status_code=200):
    rows = [{"role": role}] if role else []
    return SimpleNamespace(status_code=status_code, json=lambda: rows)


def schema_result():
    return {
        "document_type": "i",
        "document_type_version": "1.0",
        "schema_sha256": "a" * 64,
        "schema_json": {"type": "object"},
        "schema_json_base64": "eyJ0eXBlIjoib2JqZWN0In0=",
        "effective_from": "2026-01-01T00:00:00+00:00",
        "effective_to": None,
    }


def test_eta_schema_sync_requires_server_side_credentials(monkeypatch):
    setup_user()
    monkeypatch.setattr("app.main.get_settings", lambda: SimpleNamespace(
        supabase_url="https://example.supabase.co",
        supabase_publishable_key="sb_publishable_test",
        eta_preprod_client_id=None,
        eta_preprod_client_secret=None,
    ))
    get_responses = iter([company_access_response(), membership_response()])
    monkeypatch.setattr("app.main.httpx.get", lambda *_args, **_kwargs: next(get_responses))
    try:
        response = client.post(
            "/v1/companies/20000000-0000-4000-8000-000000000071/eta/master-data/schemas/sync",
            json={"document_type": "i"},
        )
    finally:
        teardown_user()
    assert response.status_code == 503


def test_eta_schema_sync_persists_only_schema_metadata_and_digest(monkeypatch):
    setup_user()
    monkeypatch.setattr("app.main.get_settings", lambda: settings())
    monkeypatch.setattr("app.main.fetch_eta_document_schema", lambda **kwargs: schema_result())
    get_responses = iter([company_access_response(), membership_response()])
    monkeypatch.setattr("app.main.httpx.get", lambda *_args, **_kwargs: next(get_responses))
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "schema_id": "60000000-0000-4000-8000-000000000071",
            "schema_sha256": "a" * 64,
            "inserted": True,
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/20000000-0000-4000-8000-000000000071/eta/master-data/schemas/sync",
            json={"document_type": "i"},
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["schema"]["document_type_version"] == "1.0"
    assert response.json()["preprod_only"] is True
    assert response.json()["document_submission_performed"] is False
    assert captured["url"].endswith("/rpc/store_eta_document_schema")
    assert captured["json"]["p_schema_sha256"] == "a" * 64
    assert captured["json"]["p_schema_json_base64"] == "eyJ0eXBlIjoib2JqZWN0In0="
    assert "Authorization" not in captured["headers"]
    assert captured["headers"]["apikey"] == "sb_secret_server_only"
    assert captured["json"]["p_actor_user_id"] == "verified-user-id"


def test_eta_schema_sync_requires_one_approved_taxpayer_for_intermediary(monkeypatch):
    setup_user()
    monkeypatch.setattr("app.main.get_settings", lambda: settings(intermediary=True))
    get_responses = iter([company_access_response(), membership_response(), company_access_response(rows=[])])
    monkeypatch.setattr("app.main.httpx.get", lambda *_args, **_kwargs: next(get_responses))
    try:
        response = client.post(
            "/v1/companies/20000000-0000-4000-8000-000000000071/eta/master-data/schemas/sync",
            json={"document_type": "i"},
        )
    finally:
        teardown_user()
    assert response.status_code == 409




def test_eta_schema_sync_denies_auditor_before_eta_request(monkeypatch):
    setup_user()
    monkeypatch.setattr("app.main.get_settings", lambda: settings())
    get_responses = iter([company_access_response(), membership_response(role="auditor")])
    monkeypatch.setattr("app.main.httpx.get", lambda *_args, **_kwargs: next(get_responses))
    eta_calls = []
    monkeypatch.setattr("app.main.fetch_eta_document_schema", lambda **kwargs: eta_calls.append(kwargs))
    try:
        response = client.post(
            "/v1/companies/20000000-0000-4000-8000-000000000071/eta/master-data/schemas/sync",
            json={"document_type": "i"},
        )
    finally:
        teardown_user()
    assert response.status_code == 403
    assert eta_calls == []


def test_eta_schema_sync_denies_inaccessible_company_before_eta_request(monkeypatch):
    setup_user()
    monkeypatch.setattr("app.main.get_settings", lambda: settings())
    monkeypatch.setattr("app.main.httpx.get", lambda *_args, **_kwargs: company_access_response(rows=[]))
    eta_calls = []
    monkeypatch.setattr("app.main.fetch_eta_document_schema", lambda **kwargs: eta_calls.append(kwargs))
    try:
        response = client.post(
            "/v1/companies/20000000-0000-4000-8000-000000000099/eta/master-data/schemas/sync",
            json={"document_type": "i"},
        )
    finally:
        teardown_user()
    assert response.status_code == 404
    assert eta_calls == []


def test_eta_schema_sync_rejects_invalid_document_type(monkeypatch):
    setup_user()
    monkeypatch.setattr("app.main.get_settings", lambda: settings())
    monkeypatch.setattr("app.main.httpx.get", lambda *_args, **_kwargs: company_access_response())
    try:
        response = client.post(
            "/v1/companies/20000000-0000-4000-8000-000000000071/eta/master-data/schemas/sync",
            json={"document_type": "../documents"},
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_supabase_service_headers_supports_legacy_jwt_service_role_key():
    configured = SimpleNamespace(supabase_service_role_key=SecretStr("eyJlegacy.service.role.jwt"))
    headers = _supabase_service_headers(configured)
    assert headers["apikey"] == "eyJlegacy.service.role.jwt"
    assert headers["Authorization"] == "Bearer eyJlegacy.service.role.jwt"


def test_supabase_service_headers_use_apikey_only_for_new_secret_key():
    configured = SimpleNamespace(supabase_service_role_key=SecretStr("sb_secret_server_only"))
    headers = _supabase_service_headers(configured)
    assert headers == {
        "apikey": "sb_secret_server_only",
        "Content-Type": "application/json",
    }
