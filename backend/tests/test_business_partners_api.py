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


def test_create_business_partner_calls_audited_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{
            "partner_id": "partner-1",
            "company_id": "company-1",
            "partner_code": "CUST-001",
            "partner_type": "customer",
            "legal_name": "Example Customer LLC",
        }])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/business-partners",
            json={
                "partner_code": "cust-001",
                "partner_type": "customer",
                "legal_name": "Example Customer LLC",
                "currency": "egp",
                "payment_terms_days": 30,
                "credit_limit": "15000.2500",
            },
        )
    finally:
        teardown_user()

    assert response.status_code == 201
    assert captured["url"].endswith("/rest/v1/rpc/create_business_partner")
    assert captured["json"]["p_partner_code"] == "cust-001"
    assert captured["json"]["p_currency"] == "EGP"
    assert captured["json"]["p_credit_limit"] == "15000.2500"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_create_business_partner_rejects_invalid_type(monkeypatch):
    setup_user(monkeypatch)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/business-partners",
            json={
                "partner_code": "C-1",
                "partner_type": "employee",
                "legal_name": "Invalid Partner",
            },
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_create_business_partner_rejects_negative_credit_limit(monkeypatch):
    setup_user(monkeypatch)
    try:
        response = client.post(
            "/v1/organizations/org-1/companies/company-1/business-partners",
            json={
                "partner_code": "C-1",
                "partner_type": "customer",
                "legal_name": "Invalid Partner",
                "credit_limit": "-1",
            },
        )
    finally:
        teardown_user()
    assert response.status_code == 422


def test_list_business_partners_filters_customers_and_both(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_get(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [{"partner_code": "C-1"}])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get(
            "/v1/companies/company-1/business-partners?partner_type=customer&active_only=true"
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["business_partners"] == [{"partner_code": "C-1"}]
    assert captured["params"]["partner_type"] == "in.(customer,both)"
    assert captured["params"]["is_active"] == "eq.true"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"
