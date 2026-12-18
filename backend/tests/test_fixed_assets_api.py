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


def test_create_fixed_asset_uses_validated_audited_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{"asset_id": "asset-1", "status": "draft"}])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/fixed-assets",
            json={
                "asset_number": " FA-01 ", "name": "Computer",
                "acquisition_date": "2026-01-01", "in_service_date": "2026-01-05",
                "acquisition_cost": "12000.0000", "salvage_value": "1200.0000",
                "useful_life_months": 12,
                "depreciation_expense_account_id": "00000000-0000-4000-8000-000000000091",
                "accumulated_depreciation_account_id": "00000000-0000-4000-8000-000000000092",
            },
        )
    finally:
        teardown_user()

    assert response.status_code == 201
    assert response.json()["draft_only"] is True
    assert captured["url"].endswith("/rpc/create_fixed_asset")
    assert captured["json"]["p_asset_number"] == "FA-01"
    assert captured["json"]["p_acquisition_cost"] == "12000.0000"
    assert captured["json"]["p_depreciation_expense_account_id"] == "00000000-0000-4000-8000-000000000091"
    assert captured["json"]["p_accumulated_depreciation_account_id"] == "00000000-0000-4000-8000-000000000092"


def test_fixed_asset_rejects_invalid_dates_and_salvage_before_rpc(monkeypatch):
    setup_user(monkeypatch)
    calls = []
    monkeypatch.setattr("app.main.httpx.post", lambda *a, **k: calls.append((a, k)))
    try:
        bad_date = client.post(
            "/v1/organizations/org-1/companies/company-1/fixed-assets",
            json={
                "asset_number": "FA-02", "name": "Machine",
                "acquisition_date": "2026-02-01", "in_service_date": "2026-01-01",
                "acquisition_cost": "1000", "salvage_value": "100", "useful_life_months": 10,
            },
        )
        bad_salvage = client.post(
            "/v1/organizations/org-1/companies/company-1/fixed-assets",
            json={
                "asset_number": "FA-03", "name": "Machine",
                "acquisition_date": "2026-01-01", "in_service_date": "2026-01-01",
                "acquisition_cost": "1000", "salvage_value": "1100", "useful_life_months": 10,
            },
        )
    finally:
        teardown_user()
    assert bad_date.status_code == 422
    assert bad_salvage.status_code == 422
    assert calls == []


def test_create_depreciation_run_calls_rpc_and_keeps_balances_unchanged(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{"run_id": "run-1", "status": "draft", "line_count": 2}])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/fixed-asset-depreciation-runs",
            json={
                "period_id": "00000000-0000-4000-8000-000000000010",
                "run_number": "DEP-2026-12", "depreciation_date": "2026-12-31",
            },
        )
    finally:
        teardown_user()

    assert response.status_code == 201
    assert response.json()["draft_only"] is True
    assert response.json()["asset_balances_updated"] is False
    assert response.json()["journal_created"] is False
    assert captured["url"].endswith("/rpc/create_fixed_asset_depreciation_run")


def test_depreciation_approval_and_posting_are_separate(monkeypatch):
    setup_user(monkeypatch)
    calls = []

    def fake_post(url, **kwargs):
        calls.append(url)
        return SimpleNamespace(status_code=200, json=lambda: [{"run_id": "run-1", "status": "approved" if "approve" in url else "posted"}])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        approved = client.post("/v1/companies/company-1/fixed-asset-depreciation-runs/00000000-0000-4000-8000-000000000010/approve")
        posted = client.post("/v1/companies/company-1/fixed-asset-depreciation-runs/00000000-0000-4000-8000-000000000010/post")
    finally:
        teardown_user()

    assert approved.status_code == 200
    assert approved.json()["asset_balances_updated"] is False
    assert posted.status_code == 200
    assert posted.json()["asset_balances_updated"] is True
    assert posted.json()["journal_created"] is False
    assert posted.json()["journal_required"] is True
    assert posted.json()["journal_posted"] is True
    assert calls[0].endswith("/rpc/approve_fixed_asset_depreciation_run")
    assert calls[1].endswith("/rpc/post_fixed_asset_depreciation_run")



def test_create_depreciation_journal_links_balanced_draft_without_posting(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "run_id": "run-1", "journal_entry_id": "journal-1",
            "journal_status": "draft", "line_count": 2,
            "total_debit": "900", "total_credit": "900",
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/fixed-asset-depreciation-runs/00000000-0000-4000-8000-000000000010/journal"
        )
    finally:
        teardown_user()

    assert response.status_code == 201
    assert response.json()["journal_created"] is True
    assert response.json()["journal_posted"] is False
    assert response.json()["asset_balances_updated"] is False
    assert captured["url"].endswith("/rpc/create_fixed_asset_depreciation_journal")
