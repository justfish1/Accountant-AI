from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.core import security
from app.main import app

client = TestClient(app)


def test_identity_requires_bearer_token() -> None:
    response = client.get("/v1/auth/me")
    assert response.status_code == 401


def test_identity_returns_verified_user_id(monkeypatch) -> None:
    monkeypatch.setattr(
        security,
        "get_settings",
        lambda: SimpleNamespace(
            supabase_url="https://example.supabase.co",
            supabase_publishable_key="sb_publishable_test",
        ),
    )
    monkeypatch.setattr(
        security.httpx,
        "get",
        lambda *args, **kwargs: SimpleNamespace(
            status_code=200,
            json=lambda: {"id": "user-123", "user_metadata": {"role": "owner"}},
        ),
    )

    response = client.get(
        "/v1/auth/me",
        headers={"Authorization": "Bearer valid-test-token"},
    )
    assert response.status_code == 200
    assert response.json() == {"user_id": "user-123"}


def test_invalid_token_is_rejected(monkeypatch) -> None:
    monkeypatch.setattr(
        security,
        "get_settings",
        lambda: SimpleNamespace(
            supabase_url="https://example.supabase.co",
            supabase_publishable_key="sb_publishable_test",
        ),
    )
    monkeypatch.setattr(
        security.httpx,
        "get",
        lambda *args, **kwargs: SimpleNamespace(status_code=401),
    )

    response = client.get(
        "/v1/auth/me",
        headers={"Authorization": "Bearer expired-test-token"},
    )
    assert response.status_code == 401
