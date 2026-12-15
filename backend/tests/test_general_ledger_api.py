from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.main import app, get_current_user

client = TestClient(app)


def test_general_ledger_reads_posted_view_with_pagination_and_account_filter(monkeypatch):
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
            "journal_entry_id":"entry-1","entry_number":1,"account_code":"1000",
            "debit":"50.00","credit":"0.00",
        }])
    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get(
            "/v1/companies/company-1/general-ledger?account_id=account-1&limit=25&offset=10"
        )
    finally:
        app.dependency_overrides.clear()
    assert response.status_code == 200
    assert response.json()["general_ledger"][0]["entry_number"] == 1
    assert captured["url"].endswith("/rest/v1/general_ledger")
    assert captured["params"]["account_id"] == "eq.account-1"
    assert captured["params"]["limit"] == "25"
    assert captured["params"]["offset"] == "10"
