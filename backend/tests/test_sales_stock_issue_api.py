from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.main import app, get_current_user

client = TestClient(app)
COMPANY = "20000000-0000-4000-8000-000000000001"
INVOICE = "30000000-0000-4000-8000-000000000001"
URL = f"/v1/companies/{COMPANY}/commercial-invoices/{INVOICE}/stock-issue"
BODY = {"warehouse_id": INVOICE, "issue_number": "ISS-1", "issue_date": "2027-01-01",
        "lines": [{"item_id": INVOICE, "quantity": "2.5000"}]}


def run(monkeypatch, status, body=BODY):
    app.dependency_overrides[get_current_user] = lambda: {"id": "user", "access_token": "user-token"}
    monkeypatch.setattr("app.main.get_settings", lambda: SimpleNamespace(
        supabase_url="https://example.supabase.co", supabase_publishable_key="sb_publishable_test"))
    seen = {}

    def fake_post(url, **kwargs):
        seen.update(kwargs)
        return SimpleNamespace(status_code=status, json=lambda: "adjustment-1")

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        return client.post(URL, json=body), seen
    finally:
        app.dependency_overrides.clear()


def test_stock_issue_uses_caller_token_and_posts_nothing(monkeypatch):
    response, seen = run(monkeypatch, 200)
    assert response.status_code == 201
    assert response.json() == {"adjustment_id": "adjustment-1", "stock_posted": False}
    assert seen["headers"]["Authorization"] == "Bearer user-token"
    assert seen["json"]["p_lines"] == [{"item_id": INVOICE, "quantity": "2.5000"}]


def test_stock_issue_rejects_zero_quantity_and_maps_denial(monkeypatch):
    bad = {**BODY, "lines": [{"item_id": INVOICE, "quantity": "0"}]}
    assert run(monkeypatch, 200, bad)[0].status_code == 422
    assert run(monkeypatch, 403)[0].status_code == 403
