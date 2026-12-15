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


def test_list_journal_entries_uses_membership_scoped_table_query(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_get(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [
            {"id": "entry-1", "status": "draft", "description": "Test entry"}
        ])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get("/v1/companies/company-1/journal-entries?status=draft&limit=25")
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["journal_entries"][0]["status"] == "draft"
    assert captured["url"].endswith("/rest/v1/journal_entries")
    assert captured["params"]["company_id"] == "eq.company-1"
    assert captured["params"]["status"] == "eq.draft"
    assert captured["params"]["limit"] == "25"


def test_list_journal_entries_rejects_unknown_status(monkeypatch):
    setup_user(monkeypatch)
    try:
        response = client.get("/v1/companies/company-1/journal-entries?status=unknown")
    finally:
        teardown_user()
    assert response.status_code == 422
