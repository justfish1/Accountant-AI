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


def test_create_fixed_asset_requires_existing_acquisition_journal(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "asset_id": "asset-1", "status": "active"
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/fixed-assets",
            json={
                "asset_number": "FA-001",
                "name": "Production machine",
                "acquisition_date": "2026-01-10",
                "placed_in_service_date": "2026-01-15",
                "acquisition_cost": "1000.0000",
                "residual_value": "100.0000",
                "useful_life_months": 10,
                "asset_account_id": "00000000-0000-4000-8000-000000000021",
                "accumulated_depreciation_account_id": "00000000-0000-4000-8000-000000000022",
                "depreciation_expense_account_id": "00000000-0000-4000-8000-000000000023",
                "acquisition_journal_entry_id": "00000000-0000-4000-8000-000000000024",
            },
        )
    finally:
        teardown_user()

    assert response.status_code == 201
    assert response.json()["fixed_asset"]["status"] == "active"
    assert captured["url"].endswith("/rpc/create_fixed_asset")
    assert captured["json"]["p_acquisition_cost"] == "1000.0000"
    assert captured["json"]["p_residual_value"] == "100.0000"
    assert captured["json"]["p_useful_life_months"] == 10
    assert captured["json"]["p_acquisition_journal_entry_id"].endswith("024")


def test_fixed_asset_rejects_invalid_date_and_residual_value_before_rpc(monkeypatch):
    setup_user(monkeypatch)
    calls = []
    monkeypatch.setattr("app.main.httpx.post", lambda *a, **k: calls.append((a, k)))
    base = {
        "asset_number": "FA-002",
        "name": "Invalid machine",
        "acquisition_date": "2026-01-10",
        "placed_in_service_date": "2026-01-15",
        "acquisition_cost": "1000.0000",
        "residual_value": "100.0000",
        "useful_life_months": 10,
        "asset_account_id": "00000000-0000-4000-8000-000000000021",
        "accumulated_depreciation_account_id": "00000000-0000-4000-8000-000000000022",
        "depreciation_expense_account_id": "00000000-0000-4000-8000-000000000023",
        "acquisition_journal_entry_id": "00000000-0000-4000-8000-000000000024",
    }
    try:
        invalid_date = client.post(
            "/v1/organizations/org-1/companies/company-1/fixed-assets",
            json={**base, "placed_in_service_date": "2026-01-01"},
        )
        invalid_residual = client.post(
            "/v1/organizations/org-1/companies/company-1/fixed-assets",
            json={**base, "residual_value": "1000.0000"},
        )
    finally:
        teardown_user()

    assert invalid_date.status_code == 422
    assert invalid_residual.status_code == 422
    assert calls == []


def test_create_depreciation_run_is_draft_and_does_not_update_asset_balances(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "run_id": "run-1", "journal_entry_id": "journal-1",
            "status": "draft", "line_count": 1, "total_depreciation": "90.0000",
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/fixed-asset-depreciation-runs",
            json={"month_start": "2026-02-01"},
        )
    finally:
        teardown_user()

    assert response.status_code == 201
    assert response.json()["journal_posted"] is False
    assert response.json()["asset_balances_updated"] is False
    assert captured["url"].endswith("/rpc/create_fixed_asset_depreciation_run")
    assert captured["json"]["p_month_start"] == "2026-02-01"


def test_depreciation_run_requires_first_day_of_month(monkeypatch):
    setup_user(monkeypatch)
    calls = []
    monkeypatch.setattr("app.main.httpx.post", lambda *a, **k: calls.append((a, k)))
    try:
        response = client.post(
            "/v1/companies/company-1/fixed-asset-depreciation-runs",
            json={"month_start": "2026-02-15"},
        )
    finally:
        teardown_user()

    assert response.status_code == 422
    assert calls == []


def test_post_depreciation_run_requires_linked_journal_action(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "run_id": "run-1", "status": "posted", "posted_line_count": 1,
            "journal_entry_id": "journal-1",
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/companies/company-1/fixed-asset-depreciation-runs/00000000-0000-4000-8000-000000000025/post"
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["asset_balances_updated"] is True
    assert response.json()["journal_posted"] is True
    assert captured["url"].endswith("/rpc/post_fixed_asset_depreciation_run")
