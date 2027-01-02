from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.main import app, get_current_user

client = TestClient(app)
URL = "/v1/companies/company-1/fixed-assets/00000000-0000-4000-8000-000000000001/disposal"
BODY = {
    "disposal_date": "2026-12-31",
    "proceeds": "500.00",
    "asset_account_id": "00000000-0000-4000-8000-000000000002",
}


def call(monkeypatch, reply, url=URL, body=BODY):
    captured = {}

    def fake_post(target, **kwargs):
        captured.update(kwargs, url=target)
        return reply

    app.dependency_overrides[get_current_user] = lambda: {"id": "user", "access_token": "caller-token"}
    monkeypatch.setattr("app.main.get_settings", lambda: SimpleNamespace(
        supabase_url="https://example.supabase.co", supabase_publishable_key="sb_publishable_test",
    ))
    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        return client.post(url, json=body), captured
    finally:
        app.dependency_overrides.clear()


def test_disposal_is_created_as_a_draft_with_the_caller_token(monkeypatch):
    response, captured = call(monkeypatch, SimpleNamespace(status_code=200, json=lambda: "disposal-1"))

    assert response.status_code == 201
    assert response.json() == {"disposal_id": "disposal-1", "draft_only": True}
    assert captured["url"].endswith("/rpc/create_fixed_asset_disposal")
    assert captured["json"]["p_proceeds"] == "500.00"
    assert captured["json"]["p_proceeds_account_id"] is None
    assert captured["headers"]["Authorization"] == "Bearer caller-token"


def test_known_business_rule_message_is_returned(monkeypatch):
    reply = SimpleNamespace(status_code=400, json=lambda: {"message": "Post the disposal journal first"})
    response, _ = call(
        monkeypatch, reply,
        url="/v1/companies/company-1/fixed-asset-disposals/00000000-0000-4000-8000-000000000003/complete",
        body=None,
    )

    assert response.status_code == 422
    assert response.json()["detail"] == "Post the disposal journal first"


def test_unknown_action_is_rejected_before_the_database(monkeypatch):
    response, captured = call(
        monkeypatch, None,
        url="/v1/companies/company-1/fixed-asset-disposals/00000000-0000-4000-8000-000000000003/delete",
        body=None,
    )

    assert response.status_code == 422
    assert captured == {}
