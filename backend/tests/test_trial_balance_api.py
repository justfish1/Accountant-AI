from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.main import app, get_current_user

client = TestClient(app)


def test_trial_balance_reads_invoker_secured_view(monkeypatch):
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
            "account_id": "a1", "account_code": "1000", "account_name": "Cash",
            "account_type": "asset", "total_debit": "100.00", "total_credit": "0.00",
            "debit_balance": "100.00", "credit_balance": "0.00",
        }])
    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get("/v1/companies/company-1/trial-balance")
    finally:
        app.dependency_overrides.clear()
    assert response.status_code == 200
    assert response.json()["trial_balance"][0]["debit_balance"] == "100.00"
    assert captured["url"].endswith("/rest/v1/trial_balance")
    assert captured["params"]["company_id"] == "eq.company-1"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"
