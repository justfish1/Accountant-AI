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


def test_create_inventory_item_uses_audited_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{"item_id": "item-1", "sku": "SKU-1"}])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/inventory-items",
            json={"sku": " SKU-1 ", "name": " Widget ", "unit_of_measure": " pcs ", "inventory_asset_account_id": "00000000-0000-4000-8000-000000000021", "cogs_account_id": "00000000-0000-4000-8000-000000000022", "receipt_clearing_account_id": "00000000-0000-4000-8000-000000000023"},
        )
    finally:
        teardown_user()

    assert response.status_code == 201
    assert response.json()["inventory_item"]["item_id"] == "item-1"
    assert captured["url"].endswith("/rpc/create_inventory_item")
    assert captured["json"]["p_sku"] == "SKU-1"
    assert captured["json"]["p_unit_of_measure"] == "pcs"
    assert captured["json"]["p_inventory_asset_account_id"].endswith("021")
    assert captured["json"]["p_cogs_account_id"].endswith("022")
    assert captured["json"]["p_receipt_clearing_account_id"].endswith("023")
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_create_inventory_adjustment_is_draft_and_sends_lines(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{"adjustment_id": "adjustment-1", "status": "draft", "line_count": 1}])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/inventory-adjustments",
            json={
                "warehouse_id": "00000000-0000-4000-8000-000000000010",
                "adjustment_number": "ADJ-1",
                "adjustment_date": "2026-12-01",
                "reason": "Initial stock receipt",
                "lines": [{
                    "item_id": "00000000-0000-4000-8000-000000000011",
                    "movement_type": "receipt",
                    "quantity": "12.5000",
                    "unit_cost": "4.2500",
                }],
            },
        )
    finally:
        teardown_user()

    assert response.status_code == 201
    assert response.json()["draft_only"] is True
    assert response.json()["stock_updated"] is False
    assert captured["url"].endswith("/rpc/create_inventory_adjustment")
    assert captured["json"]["p_lines"][0]["quantity"] == "12.5000"
    assert captured["json"]["p_lines"][0]["unit_cost"] == "4.2500"


def test_inventory_adjustment_rejects_duplicate_item_lines_before_rpc(monkeypatch):
    setup_user(monkeypatch)
    calls = []
    monkeypatch.setattr("app.main.httpx.post", lambda *a, **k: calls.append((a, k)))
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/inventory-adjustments",
            json={
                "warehouse_id": "00000000-0000-4000-8000-000000000010",
                "adjustment_number": "ADJ-2",
                "adjustment_date": "2026-12-01",
                "reason": "Duplicate line test",
                "lines": [
                    {"item_id": "00000000-0000-4000-8000-000000000011", "movement_type": "receipt", "quantity": "2", "unit_cost": "3"},
                    {"item_id": "00000000-0000-4000-8000-000000000011", "movement_type": "issue", "quantity": "1"},
                ],
            },
        )
    finally:
        teardown_user()
    assert response.status_code == 422
    assert calls == []


def test_approve_and_post_inventory_are_distinct_rpcs(monkeypatch):
    setup_user(monkeypatch)
    calls = []

    def fake_post(url, **kwargs):
        calls.append((url, kwargs))
        return SimpleNamespace(status_code=200, json=lambda: [{"adjustment_id": "adjustment-1", "status": "approved" if "approve" in url else "posted", "journal_entry_id": "journal-1"}])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        approved = client.post("/v1/companies/company-1/inventory-adjustments/00000000-0000-4000-8000-000000000010/approve")
        posted = client.post("/v1/companies/company-1/inventory-adjustments/00000000-0000-4000-8000-000000000010/post")
    finally:
        teardown_user()

    assert approved.status_code == 200
    assert approved.json()["stock_updated"] is False
    assert posted.status_code == 200
    assert posted.json()["stock_updated"] is True
    assert posted.json()["journal_required"] is True
    assert posted.json()["journal_posted"] is True
    assert calls[0][0].endswith("/rpc/approve_inventory_adjustment")
    assert calls[1][0].endswith("/rpc/post_inventory_adjustment")


def test_inventory_on_hand_reads_company_scoped_view(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_get(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{"quantity_on_hand": "12.5000"}])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get("/v1/companies/company-1/inventory-on-hand")
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["inventory_on_hand"][0]["quantity_on_hand"] == "12.5000"
    assert captured["url"].endswith("/rest/v1/inventory_on_hand")
    assert captured["params"]["company_id"] == "eq.company-1"



def test_receipt_requires_unit_cost_and_issue_rejects_explicit_cost(monkeypatch):
    setup_user(monkeypatch)
    calls = []
    monkeypatch.setattr("app.main.httpx.post", lambda *a, **k: calls.append((a, k)))
    base = {
        "warehouse_id": "00000000-0000-4000-8000-000000000010",
        "adjustment_number": "ADJ-COST",
        "adjustment_date": "2026-12-01",
        "reason": "Cost validation",
    }
    try:
        missing = client.post("/v1/organizations/org-1/companies/company-1/inventory-adjustments",
            json={**base, "lines": [{"item_id": "00000000-0000-4000-8000-000000000011", "movement_type": "receipt", "quantity": "2"}]})
        issue_cost = client.post("/v1/organizations/org-1/companies/company-1/inventory-adjustments",
            json={**base, "lines": [{"item_id": "00000000-0000-4000-8000-000000000011", "movement_type": "issue", "quantity": "2", "unit_cost": "3"}]})
    finally:
        teardown_user()
    assert missing.status_code == 422
    assert issue_cost.status_code == 422
    assert calls == []


def test_create_inventory_journal_is_a_separate_action(monkeypatch):
    setup_user(monkeypatch)
    captured = {}
    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{"adjustment_id": "adjustment-1", "journal_entry_id": "journal-1", "journal_status": "draft", "total_cost": "53.1250"}])
    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post("/v1/companies/company-1/inventory-adjustments/00000000-0000-4000-8000-000000000010/journal")
    finally:
        teardown_user()
    assert response.status_code == 200
    assert response.json()["journal_created"] is True
    assert response.json()["journal_posted"] is False
    assert response.json()["stock_updated"] is False
    assert captured["url"].endswith("/rpc/create_inventory_adjustment_journal")


def test_inventory_adjustment_list_includes_linked_journal_status(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_get(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{"id": "adjustment-1", "journal_entries": {"status": "draft"}}])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get("/v1/companies/company-1/inventory-adjustments")
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["inventory_adjustments"][0]["journal_entries"]["status"] == "draft"
    assert captured["url"].endswith("/rest/v1/inventory_adjustments")
    assert "journal_entries(status)" in captured["params"]["select"]
