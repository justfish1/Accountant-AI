from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.main import app, get_current_user

client = TestClient(app)


def test_create_company_calls_role_checked_rpc(monkeypatch) -> None:
    app.dependency_overrides[get_current_user] = lambda: {
        "id": "verified-user-id",
        "access_token": "verified-access-token",
    }
    monkeypatch.setattr(
        "app.main.get_settings",
        lambda: SimpleNamespace(
            supabase_url="https://example.supabase.co",
            supabase_publishable_key="sb_publishable_test",
        ),
    )
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(
            status_code=200,
            json=lambda: [{
                "company_id": "company-id",
                "organization_id": "org-id",
                "legal_name": "Demo Company",
                "country_code": "EG",
                "base_currency": "EGP",
            }],
        )

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-id/companies",
            json={"legal_name": "Demo Company", "country_code": "eg", "base_currency": "egp"},
        )
    finally:
        app.dependency_overrides.clear()

    assert response.status_code == 201
    assert response.json()["company"]["company_id"] == "company-id"
    assert captured["url"].endswith("/rest/v1/rpc/create_company")
    assert captured["json"]["p_organization_id"] == "org-id"
    assert captured["json"]["p_country_code"] == "EG"
    assert captured["json"]["p_base_currency"] == "EGP"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_create_company_rejects_invalid_fiscal_month() -> None:
    app.dependency_overrides[get_current_user] = lambda: {
        "id": "verified-user-id",
        "access_token": "verified-access-token",
    }
    try:
        response = client.post(
            "/v1/organizations/org-id/companies",
            json={"legal_name": "Demo Company", "fiscal_year_start_month": 13},
        )
    finally:
        app.dependency_overrides.clear()
    assert response.status_code == 422
