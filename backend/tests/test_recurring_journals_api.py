from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.main import app, get_current_user

client = TestClient(app)
ORG = "10000000-0000-4000-8000-000000000001"
COMPANY = "20000000-0000-4000-8000-000000000001"
TEMPLATE = "30000000-0000-4000-8000-000000000001"


def setup_user(monkeypatch):
    app.dependency_overrides[get_current_user] = lambda: {"id": "user", "access_token": "user-token"}
    monkeypatch.setattr("app.main.get_settings", lambda: SimpleNamespace(
        supabase_url="https://example.supabase.co", supabase_publishable_key="sb_publishable_test"))


def payload(**changes):
    return {"name": "Rent", "description": "Monthly rent", "frequency": "monthly", "start_date": "2027-01-31",
            "lines": [{"account_id": "a", "debit": "100.0000"}, {"account_id": "b", "credit": "100.0000"}], **changes}


def test_create_and_generate_use_the_callers_token(monkeypatch):
    setup_user(monkeypatch)
    calls = []

    def fake_post(url, **kwargs):
        calls.append((url, kwargs))
        body = TEMPLATE if url.endswith("create_recurring_journal") else [{"entry_id": "e"}]
        return SimpleNamespace(status_code=200, json=lambda: body)

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        created = client.post(f"/v1/organizations/{ORG}/companies/{COMPANY}/recurring-journals", json=payload())
        generated = client.post(f"/v1/companies/{COMPANY}/recurring-journals/{TEMPLATE}/generate")
    finally:
        app.dependency_overrides.clear()

    assert created.status_code == 201
    assert created.json()["recurring_journal_id"] == TEMPLATE
    assert generated.json()["journal_posted"] is False
    assert calls[0][1]["json"]["p_lines"][0]["debit"] == "100.0000"
    assert all(call[1]["headers"]["Authorization"] == "Bearer user-token" for call in calls)


def test_invalid_dates_and_database_denial_are_reported(monkeypatch):
    setup_user(monkeypatch)
    monkeypatch.setattr("app.main.httpx.post", lambda url, **kwargs: SimpleNamespace(
        status_code=403, json=lambda: {}))
    try:
        bad_dates = client.post(f"/v1/organizations/{ORG}/companies/{COMPANY}/recurring-journals",
                                json=payload(end_date="2026-01-01"))
        denied = client.post(f"/v1/companies/{COMPANY}/recurring-journals/{TEMPLATE}/status",
                             json={"is_active": False})
    finally:
        app.dependency_overrides.clear()

    assert bad_dates.status_code == 422
    assert denied.status_code == 403
