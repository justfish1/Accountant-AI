from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.main import app, get_current_user

client = TestClient(app)


def test_create_organization_calls_atomic_rpc(monkeypatch) -> None:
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
                "organization_id": "new-org-id",
                "organization_name": "Demo Org",
                "member_role": "owner",
            }],
        )

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations",
            json={"name": "Demo Org", "default_locale": "ar-EG"},
        )
    finally:
        app.dependency_overrides.clear()

    assert response.status_code == 201
    assert response.json()["organization"]["member_role"] == "owner"
    assert captured["url"].endswith("/rest/v1/rpc/create_organization")
    assert captured["json"] == {"p_name": "Demo Org", "p_default_locale": "ar-EG"}
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_create_organization_rejects_unsupported_locale() -> None:
    app.dependency_overrides[get_current_user] = lambda: {
        "id": "verified-user-id",
        "access_token": "verified-access-token",
    }
    try:
        response = client.post(
            "/v1/organizations",
            json={"name": "Demo Org", "default_locale": "fr-FR"},
        )
    finally:
        app.dependency_overrides.clear()
    assert response.status_code == 422
