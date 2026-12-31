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


def test_set_cash_flow_account_mapping_uses_controlled_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "mapping_id": "mapping-1", "account_id": "account-1", "activity": "cash"
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/cash-flow-account-mappings",
            json={"account_id": "00000000-0000-4000-8000-000000000031", "activity": "cash"},
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["cash_flow_account_mapping"]["activity"] == "cash"
    assert captured["url"].endswith("/rpc/set_cash_flow_account_mapping")
    assert captured["json"]["p_activity"] == "cash"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_cash_flow_mapping_rejects_unknown_activity(monkeypatch):
    setup_user(monkeypatch)
    calls = []
    monkeypatch.setattr("app.main.httpx.post", lambda *a, **k: calls.append((a, k)))
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/cash-flow-account-mappings",
            json={"account_id": "00000000-0000-4000-8000-000000000031", "activity": "speculative"},
        )
    finally:
        teardown_user()

    assert response.status_code == 422
    assert calls == []


def test_cash_flow_report_combines_month_range_filters(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_get(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "month_start": "2026-01-01", "activity": "operating",
            "cash_inflows": "1000.0000", "cash_outflows": "250.0000",
            "net_cash_flow": "750.0000", "journal_count": 3,
        }])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get(
            "/v1/companies/company-1/cash-flow-statement?from_month=2026-01-01&to_month=2026-12-01"
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["cash_flow_statement"][0]["net_cash_flow"] == "750.0000"
    assert captured["url"].endswith("/rest/v1/cash_flow_statement")
    assert captured["params"]["and"] == "(month_start.gte.2026-01-01,month_start.lte.2026-12-01)"


def test_cash_flow_report_rejects_invalid_month_range(monkeypatch):
    setup_user(monkeypatch)
    calls = []
    monkeypatch.setattr("app.main.httpx.get", lambda *a, **k: calls.append((a, k)))
    try:
        response = client.get(
            "/v1/companies/company-1/cash-flow-statement?from_month=2026-02-01&to_month=2026-01-01"
        )
    finally:
        teardown_user()

    assert response.status_code == 422
    assert calls == []


def test_cash_flow_report_fetches_all_pages_beyond_postgrest_default_limit(monkeypatch):
    setup_user(monkeypatch)
    ranges = []

    def fake_get(url, **kwargs):
        current = kwargs["headers"]["Range"]
        ranges.append(current)
        start, end = [int(value) for value in current.split("-")]
        if start == 0:
            return SimpleNamespace(status_code=200, json=lambda: [
                {"month_start": f"2026-{(index % 12) + 1:02d}-01", "activity": "operating",
                 "cash_inflows": "1.0000", "cash_outflows": "0.0000",
                 "net_cash_flow": "1.0000", "journal_count": 1}
                for index in range(1000)
            ])
        return SimpleNamespace(status_code=200, json=lambda: [
            {"month_start": "2026-12-01", "activity": "investing",
             "cash_inflows": "0.0000", "cash_outflows": "2.0000",
             "net_cash_flow": "-2.0000", "journal_count": 1},
            {"month_start": "2026-12-01", "activity": "financing",
             "cash_inflows": "3.0000", "cash_outflows": "0.0000",
             "net_cash_flow": "3.0000", "journal_count": 1},
        ])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get("/v1/companies/company-1/cash-flow-statement")
    finally:
        teardown_user()

    assert response.status_code == 200
    assert len(response.json()["cash_flow_statement"]) == 1002
    assert ranges == ["0-999", "1000-1999"]


def test_cash_flow_report_does_not_return_partial_data_when_later_page_fails(monkeypatch):
    setup_user(monkeypatch)
    calls = []

    def fake_get(url, **kwargs):
        calls.append(kwargs["headers"]["Range"])
        if len(calls) == 1:
            return SimpleNamespace(status_code=200, json=lambda: [
                {"month_start": "2026-01-01", "activity": "operating",
                 "cash_inflows": "1.0000", "cash_outflows": "0.0000",
                 "net_cash_flow": "1.0000", "journal_count": 1}
                for _ in range(1000)
            ])
        return SimpleNamespace(status_code=503, json=lambda: {"message": "unavailable"})

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get("/v1/companies/company-1/cash-flow-statement")
    finally:
        teardown_user()

    assert response.status_code == 502
    assert calls == ["0-999", "1000-1999"]
    assert "cash_flow_statement" not in response.json()
