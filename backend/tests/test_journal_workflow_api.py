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


def test_create_journal_draft_calls_atomic_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}
    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "entry_id": "entry-1", "status": "draft", "line_count": 2,
            "total_debit": 125, "total_credit": 125,
        }])
    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/journal-entries",
            json={"period_id":"period-1","entry_date":"2026-01-15","description":"Opening entry",
                  "lines":[{"account_id":"cash-id","debit":"125","credit":"0"},
                           {"account_id":"capital-id","debit":"0","credit":"125"}]},
        )
    finally:
        teardown_user()
    assert response.status_code == 201
    assert captured["url"].endswith("/rest/v1/rpc/create_journal_draft")
    assert captured["json"]["p_lines"][0]["debit"] == "125"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_create_journal_draft_rejects_single_line(monkeypatch):
    setup_user(monkeypatch)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/journal-entries",
            json={"period_id":"period-1","entry_date":"2026-01-15","description":"Bad",
                  "lines":[{"account_id":"cash-id","debit":"1","credit":"0"}]},
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_approve_journal_entry_calls_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}
    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "entry_id":"entry-1","status":"approved","approved_by":"approver-1","approved_at":"2026-01-15T00:00:00Z"
        }])
    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response=client.post("/v1/companies/company-1/journal-entries/entry-1/approve")
    finally:
        teardown_user()
    assert response.status_code==200
    assert captured["url"].endswith("/rest/v1/rpc/approve_journal_entry")


def test_post_journal_entry_calls_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured={}
    def fake_post(url,**kwargs):
        captured["url"]=url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200,json=lambda:[{
            "entry_id":"entry-1","status":"posted","entry_number":1,"posted_at":"2026-01-15T00:00:00Z"
        }])
    monkeypatch.setattr("app.main.httpx.post",fake_post)
    try:
        response=client.post("/v1/companies/company-1/journal-entries/entry-1/post")
    finally:
        teardown_user()
    assert response.status_code==200
    assert captured["url"].endswith("/rest/v1/rpc/post_journal_entry")
