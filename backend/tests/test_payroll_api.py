from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.main import app, get_current_user

client = TestClient(app)
BASE = "/v1/companies/company-1/payroll"


def call(monkeypatch, reply, url, body=None):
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


def test_run_is_created_with_the_caller_token(monkeypatch):
    reply = SimpleNamespace(status_code=200, json=lambda: "run-1")
    response, captured = call(monkeypatch, reply, BASE + "/runs", {"payroll_month": "2026-06-01"})

    assert response.status_code == 201
    assert captured["url"].endswith("/rpc/create_payroll_run")
    assert captured["headers"]["Authorization"] == "Bearer caller-token"


def test_self_approval_message_is_returned(monkeypatch):
    message = "Creator cannot approve their own payroll run"
    reply = SimpleNamespace(status_code=403, json=lambda: {"message": message})
    response, _ = call(monkeypatch, reply, BASE + "/runs/00000000-0000-4000-8000-000000000001/approve")

    assert response.status_code == 403
    assert response.json()["detail"] == message


def test_unknown_field_is_rejected_before_the_database(monkeypatch):
    response, captured = call(monkeypatch, None, BASE + "/employees", {
        "employee_code": "E1", "full_name": "First", "monthly_salary": "1000", "net_pay": "5",
    })

    assert response.status_code == 422
    assert captured == {}


def test_salary_payment_route_is_not_taken_for_a_run_action(monkeypatch):
    reply = SimpleNamespace(status_code=200, json=lambda: "entry-1")
    response, captured = call(monkeypatch, reply, BASE + "/runs/00000000-0000-4000-8000-000000000001/payment", {
        "account_id": "00000000-0000-4000-8000-000000000002", "payment_date": "2026-06-30",
    })

    assert response.status_code == 201
    assert captured["url"].endswith("/rpc/pay_payroll_run")
