import asyncio
from decimal import Decimal

import httpx
import pytest
from pydantic import SecretStr

from app.agents.journal_suggestions import (
    JournalProposalValidationError,
    validate_journal_proposal,
)
from app.agents.provider import AIProviderError, AIProviderNotConfigured, generate_json
from app.core.config import Settings
from app.main import app, get_current_user
from fastapi.testclient import TestClient

client = TestClient(app)

ACCOUNTS = [
    {"id": "cash-id", "code": "1000", "name": "Cash", "account_type": "asset", "is_active": True},
    {"id": "revenue-id", "code": "4000", "name": "Revenue", "account_type": "revenue", "is_active": True},
]

BALANCED_PROPOSAL = {
    "summary": "Record cash sale",
    "assumptions": [],
    "warnings": [],
    "confidence": 0.82,
    "lines": [
        {"account_id": "cash-id", "debit": "125.50", "credit": "0", "evidence": "cash received"},
        {"account_id": "revenue-id", "debit": "0", "credit": "125.50", "evidence": "sale amount"},
    ],
}


def test_journal_proposal_requires_balanced_active_company_accounts():
    result = validate_journal_proposal(BALANCED_PROPOSAL, ACCOUNTS)
    assert result["total_debit"] == "125.50"
    assert result["total_credit"] == "125.50"
    assert result["lines"][0]["account_code"] == "1000"
    assert result["human_review_required"] is True
    assert result["execution_performed"] is False


def test_journal_proposal_returns_needs_input_when_evidence_is_insufficient():
    result = validate_journal_proposal({
        "summary": "Insufficient evidence",
        "assumptions": [],
        "warnings": ["Invoice total is not visible"],
        "confidence": 0.2,
        "lines": [],
    }, ACCOUNTS)
    assert result["status"] == "needs_input"
    assert result["lines"] == []
    assert result["execution_performed"] is False


def test_journal_proposal_rejects_evidence_not_present_in_source_text():
    with pytest.raises(JournalProposalValidationError):
        validate_journal_proposal(
            BALANCED_PROPOSAL,
            ACCOUNTS,
            source_text="Only the amount 125.50 EGP appears in this synthetic source.",
        )


def test_journal_proposal_rejects_unbalanced_amounts():
    proposal = {**BALANCED_PROPOSAL, "lines": [
        BALANCED_PROPOSAL["lines"][0],
        {**BALANCED_PROPOSAL["lines"][1], "credit": "125.49"},
    ]}
    with pytest.raises(JournalProposalValidationError):
        validate_journal_proposal(proposal, ACCOUNTS)


def test_journal_proposal_rejects_unknown_or_inactive_account():
    proposal = {**BALANCED_PROPOSAL, "lines": [
        {**BALANCED_PROPOSAL["lines"][0], "account_id": "other-company-account"},
        BALANCED_PROPOSAL["lines"][1],
    ]}
    with pytest.raises(JournalProposalValidationError):
        validate_journal_proposal(proposal, ACCOUNTS)


def test_journal_proposal_rejects_more_than_four_decimal_places():
    proposal = {**BALANCED_PROPOSAL, "lines": [
        {**BALANCED_PROPOSAL["lines"][0], "debit": "125.50001"},
        {**BALANCED_PROPOSAL["lines"][1], "credit": "125.50001"},
    ]}
    with pytest.raises(JournalProposalValidationError):
        validate_journal_proposal(proposal, ACCOUNTS)


def test_external_model_is_not_called_when_disabled():
    called = False

    def handler(request):
        nonlocal called
        called = True
        return httpx.Response(200, json={"choices": [{"message": {"content": '{"ok": true}'}}]})

    settings = Settings(ai_enabled=False, ai_data_processing_approved=False)
    with pytest.raises(AIProviderNotConfigured):
        asyncio.run(generate_json(
            system_prompt="test",
            user_payload={"source_text": "synthetic"},
            settings=settings,
            transport=httpx.MockTransport(handler),
        ))
    assert called is False


def test_provider_returns_structured_json_when_explicitly_enabled():
    def handler(request):
        assert str(request.url) == "https://provider.example/v1/chat/completions"
        assert request.headers["Authorization"] == "Bearer test-secret"
        return httpx.Response(200, json={
            "choices": [{"message": {"content": '{"ok": true, "count": 2}'}}]
        })

    settings = Settings(
        supabase_url="https://project.supabase.co",
        supabase_publishable_key="sb_publishable_test",
        ai_enabled=True,
        ai_data_processing_approved=True,
        ai_base_url="https://provider.example/v1",
        ai_api_key=SecretStr("test-secret"),
        ai_model="test-model",
    )
    result = asyncio.run(generate_json(
        system_prompt="return json",
        user_payload={"source_text": "synthetic"},
        settings=settings,
        transport=httpx.MockTransport(handler),
    ))
    assert result == {"ok": True, "count": 2}


def test_ai_journal_proposal_route_stays_disabled_without_operator_approval(monkeypatch):
    app.dependency_overrides[get_current_user] = lambda: {
        "id": "verified-user-id", "access_token": "verified-access-token"
    }
    monkeypatch.setattr("app.main.get_settings", lambda: Settings(ai_enabled=False))
    def unexpected_get(*args, **kwargs):
        raise AssertionError("Database context must not be loaded while AI is disabled")
    monkeypatch.setattr("app.main.httpx.get", unexpected_get)
    try:
        response = client.post(
            "/v1/companies/company-1/ai/journal-proposal",
            json={"source_text": "Synthetic cash received; sale amount 125.50 EGP", "locale": "en-US"},
        )
    finally:
        app.dependency_overrides.clear()
    assert response.status_code == 503
    assert "disabled" in response.json()["detail"].lower()


def test_ai_status_does_not_expose_provider_secrets_and_is_disabled_by_default(monkeypatch):
    app.dependency_overrides[get_current_user] = lambda: {
        "id": "verified-user-id", "access_token": "verified-access-token"
    }
    monkeypatch.setattr("app.main.get_settings", lambda: Settings(ai_enabled=False))
    try:
        response = client.get("/v1/ai/status")
    finally:
        app.dependency_overrides.clear()
    assert response.status_code == 200
    assert response.json() == {
        "journal_proposal_enabled": False,
        "external_model_used": False,
        "execution_performed": False,
    }


def test_ai_status_requires_explicit_provider_and_data_approval(monkeypatch):
    app.dependency_overrides[get_current_user] = lambda: {
        "id": "verified-user-id", "access_token": "verified-access-token"
    }
    settings = Settings(
        ai_enabled=True,
        ai_data_processing_approved=True,
        ai_base_url="https://provider.example/v1",
        ai_api_key=SecretStr("test-secret"),
        ai_model="test-model",
    )
    monkeypatch.setattr("app.main.get_settings", lambda: settings)
    try:
        response = client.get("/v1/ai/status")
    finally:
        app.dependency_overrides.clear()
    assert response.status_code == 200
    assert response.json()["journal_proposal_enabled"] is True
    assert "test-secret" not in response.text
    assert "test-model" not in response.text

def test_ai_journal_proposal_returns_only_validated_draft_suggestion(monkeypatch):
    from types import SimpleNamespace

    app.dependency_overrides[get_current_user] = lambda: {
        "id": "verified-user-id", "access_token": "verified-access-token"
    }
    settings = Settings(
        ai_enabled=True,
        ai_data_processing_approved=True,
        ai_base_url="https://provider.example/v1",
        ai_api_key=SecretStr("test-secret"),
        ai_model="test-model",
    )
    monkeypatch.setattr("app.main.get_settings", lambda: settings)
    responses = [
        [{"organization_id": "org-1"}],
        [{"role": "accountant"}],
        ACCOUNTS,
    ]

    def fake_get(url, **kwargs):
        return SimpleNamespace(status_code=200, json=lambda: responses.pop(0))

    async def fake_generate_json(**kwargs):
        return BALANCED_PROPOSAL

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    monkeypatch.setattr("app.main.generate_json", fake_generate_json)
    try:
        response = client.post(
            "/v1/companies/company-1/ai/journal-proposal",
            json={"source_text": "Synthetic cash received; sale amount 125.50 EGP", "locale": "en-US"},
        )
    finally:
        app.dependency_overrides.clear()

    assert response.status_code == 200
    body = response.json()
    assert body["status"] == "proposal"
    assert body["total_debit"] == body["total_credit"] == "125.50"
    assert body["lines"][0]["account_code"] == "1000"
    assert body["human_review_required"] is True
    assert body["execution_performed"] is False


def test_ai_journal_proposal_denies_non_accounting_role_before_model_call(monkeypatch):
    from types import SimpleNamespace

    app.dependency_overrides[get_current_user] = lambda: {
        "id": "verified-user-id", "access_token": "verified-access-token"
    }
    settings = Settings(
        ai_enabled=True,
        ai_data_processing_approved=True,
        ai_base_url="https://provider.example/v1",
        ai_api_key=SecretStr("test-secret"),
        ai_model="test-model",
    )
    monkeypatch.setattr("app.main.get_settings", lambda: settings)
    responses = [[{"organization_id": "org-1"}], [{"role": "auditor"}]]

    def fake_get(url, **kwargs):
        return SimpleNamespace(status_code=200, json=lambda: responses.pop(0))

    async def unexpected_generate(**kwargs):
        raise AssertionError("AI provider must not be called for an auditor")

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    monkeypatch.setattr("app.main.generate_json", unexpected_generate)
    try:
        response = client.post(
            "/v1/companies/company-1/ai/journal-proposal",
            json={"source_text": "Synthetic cash sale for 125.50 EGP", "locale": "en-US"},
        )
    finally:
        app.dependency_overrides.clear()

    assert response.status_code == 403
