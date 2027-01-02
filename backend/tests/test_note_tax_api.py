from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.main import app, get_current_user

client = TestClient(app)
URL = "/v1/companies/company-1/commercial-credit-debit-notes/00000000-0000-4000-8000-000000000001/tax"


def test_note_tax_rejection_is_reported(monkeypatch):
    app.dependency_overrides[get_current_user] = lambda: {"id": "user", "access_token": "caller-token"}
    monkeypatch.setattr("app.main.get_settings", lambda: SimpleNamespace(
        supabase_url="https://example.supabase.co", supabase_publishable_key="sb_publishable_test",
    ))
    monkeypatch.setattr("app.main.httpx.post", lambda *a, **k: SimpleNamespace(status_code=400))
    try:
        response = client.post(URL, json={"tax_code_id": "00000000-0000-4000-8000-000000000002"})
    finally:
        app.dependency_overrides.clear()

    assert response.status_code == 422
