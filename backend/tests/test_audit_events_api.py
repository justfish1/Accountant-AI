from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.main import app, get_current_user

client = TestClient(app)


def test_organization_audit_history_uses_verified_token_and_pagination(monkeypatch):
    app.dependency_overrides[get_current_user] = lambda: {
        "id": "verified-user-id", "access_token": "verified-access-token"
    }
    monkeypatch.setattr("app.main.get_settings", lambda: SimpleNamespace(
        supabase_url="https://example.supabase.co",
        supabase_publishable_key="sb_publishable_test",
    ))
    captured = {}

    def fake_get(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "id": 7,
            "event_type": "journal_entry.posted",
            "entity_type": "journal_entry",
            "details": {"entry_number": 12},
        }])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get(
            "/v1/organizations/org-1/audit-events?company_id=company-1&limit=25&offset=10"
        )
    finally:
        app.dependency_overrides.clear()

    assert response.status_code == 200
    assert response.json()["audit_events"][0]["event_type"] == "journal_entry.posted"
    assert captured["url"].endswith("/rest/v1/audit_events")
    assert captured["params"]["organization_id"] == "eq.org-1"
    assert captured["params"]["company_id"] == "eq.company-1"
    assert captured["params"]["limit"] == "25"
    assert captured["params"]["offset"] == "10"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"
