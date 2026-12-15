from fastapi.testclient import TestClient

from app.agents.contracts import ActionRisk, AgentName
from app.agents.routing import route_request
from app.main import app, get_current_user

client = TestClient(app)


def test_tax_request_routes_to_tax_specialist():
    result = route_request("راجع ضريبة القيمة المضافة VAT")
    assert result.agent == AgentName.tax
    assert result.risk == ActionRisk.draft_only
    assert result.external_model_used is False


def test_bank_transfer_requires_human_approval():
    result = route_request("نفذ تحويل بنكي للمورد")
    assert result.agent == AgentName.orchestrator
    assert result.risk == ActionRisk.human_approval_required
    assert result.execution_performed is False


def test_ambiguous_request_stays_with_orchestrator():
    result = route_request("محتاج مساعدة في الشغل")
    assert result.agent == AgentName.orchestrator
    assert result.matched_topics == []


def test_multi_specialty_tie_requires_clarification():
    result = route_request("راجع ضريبة ومخزون ومشتريات")
    assert result.agent == AgentName.orchestrator
    assert len(result.matched_topics) >= 2


def test_agent_route_api_requires_authentication():
    app.dependency_overrides.clear()
    response = client.post("/v1/ai/route", json={"message": "حلل ميزان المراجعة"})
    assert response.status_code == 401


def test_agent_route_api_does_not_call_external_model():
    app.dependency_overrides[get_current_user] = lambda: {
        "id": "synthetic-user-id", "access_token": "synthetic-token"
    }
    try:
        response = client.post("/v1/ai/route", json={"message": "حلل ميزان المراجعة"})
    finally:
        app.dependency_overrides.clear()
    assert response.status_code == 200
    assert response.json()["agent"] == "financial_accounting"
    assert response.json()["external_model_used"] is False
    assert response.json()["execution_performed"] is False
