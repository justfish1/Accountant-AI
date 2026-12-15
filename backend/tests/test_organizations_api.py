from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.core import security
from app.main import app, get_current_user

client = TestClient(app)


def test_organization_list_uses_verified_user_token_and_rls(monkeypatch) -> None:
    app.dependency_overrides[get_current_user] = lambda: {
        "id": "user-123",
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

    def fake_get(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(
            status_code=200,
            json=lambda: [{
                "organization_id": "org-123",
                "role": "owner",
                "organizations": {"name": "Demo Org", "default_locale": "ar-EG"},
            }],
        )

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get("/v1/organizations")
    finally:
        app.dependency_overrides.clear()

    assert response.status_code == 200
    assert response.json()["organizations"][0]["organization_id"] == "org-123"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"
    assert captured["params"]["user_id"] == "eq.user-123"
    assert "access_token" not in response.text


def test_organization_list_fails_closed_on_postgrest_error(monkeypatch) -> None:
    app.dependency_overrides[get_current_user] = lambda: {
        "id": "user-123",
        "access_token": "verified-access-token",
    }
    monkeypatch.setattr(
        "app.main.get_settings",
        lambda: SimpleNamespace(
            supabase_url="https://example.supabase.co",
            supabase_publishable_key="sb_publishable_test",
        ),
    )
    monkeypatch.setattr(
        "app.main.httpx.get",
        lambda *args, **kwargs: SimpleNamespace(status_code=403),
    )
    try:
        response = client.get("/v1/organizations")
    finally:
        app.dependency_overrides.clear()

    assert response.status_code == 502
