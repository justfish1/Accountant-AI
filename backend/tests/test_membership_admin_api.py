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


def test_list_organization_members_uses_authorized_rpc(monkeypatch):
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [
            {"user_id": "user-1", "role": "owner", "created_at": "2026-01-01T00:00:00Z"}
        ])

    setup_user(monkeypatch)
    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.get("/v1/organizations/org-1/members")
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["members"][0]["role"] == "owner"
    assert captured["url"].endswith("/rest/v1/rpc/list_organization_members")


def test_update_member_role_calls_rpc(monkeypatch):
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [
            {"user_id": "user-2", "role": "approver"}
        ])

    setup_user(monkeypatch)
    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.patch(
            "/v1/organizations/org-1/members/user-2/role",
            json={"role": "approver"},
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert captured["url"].endswith("/rest/v1/rpc/update_member_role")
    assert captured["json"]["p_new_role"] == "approver"


def test_update_member_role_rejects_owner_assignment_from_api(monkeypatch):
    setup_user(monkeypatch)
    try:
        response = client.patch(
            "/v1/organizations/org-1/members/user-2/role",
            json={"role": "owner"},
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_remove_member_calls_rpc(monkeypatch):
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [
            {"user_id": "user-2", "removed": True}
        ])

    setup_user(monkeypatch)
    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.delete("/v1/organizations/org-1/members/user-2")
    finally:
        teardown_user()

    assert response.status_code == 200
    assert captured["url"].endswith("/rest/v1/rpc/remove_organization_member")
