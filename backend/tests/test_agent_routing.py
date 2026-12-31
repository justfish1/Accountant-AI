import pytest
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


@pytest.mark.parametrize(
    "message",
    [
        "نفذ تحويل بنكي للمورد",
        "حول للمورد الآن",
        "ابعت تحويل للمورد",
        "اصرف المرتبات",
        "ارسل الاقرار الضريبي",
        "اعتمد الاقرار",
        "اغلق الفترة المحاسبية",
        "رحل القيد",
        "ادفع للمورد",
        "اعتمد الدفع للمورد",
        "Pay supplier invoice",
        "Approve payment to supplier",
        "Initiate transfer to vendor",
        "Wire the supplier today",
        "Submit the return now",
        "Close the books",
        "Finalize payroll",
        "اعتمد الرواتب",
        "قدم الإقرار الضريبي النهائي",
        "اقفل الفترة المحاسبية",
        "رحّل القيد",
        "Send payment to the supplier",
        "Approve payroll now",
        "Submit tax return",
        "Close books for year-end",
        "Post journal entry",
    ],
)
def test_high_impact_actions_require_human_approval(message):
    result = route_request(message)
    assert result.agent == AgentName.orchestrator
    assert result.risk == ActionRisk.human_approval_required
    assert result.matched_topics == ["high_impact_action"]
    assert result.execution_performed is False


def test_ordinary_bank_analysis_is_not_misclassified_as_payment():
    result = route_request("حلل كشف البنك")
    assert result.agent == AgentName.treasury_banking
    assert result.risk == ActionRisk.draft_only


def test_ambiguous_request_stays_with_orchestrator():
    result = route_request("محتاج مساعدة في الشغل")
    assert result.agent == AgentName.orchestrator
    assert result.matched_topics == []


def test_multi_specialty_tie_requires_clarification():
    result = route_request("ضريبة وتدقيق")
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


@pytest.mark.parametrize(
    "message",
    [
        "حلل التدفقات النقدية",
        "حلل التدفق النقدي",
        "حلل التدفقات النقدية المتوقعة",
        "Prepare a cash flow analysis",
        "Review the cash flow forecast",
    ],
)
def test_cash_flow_routes_to_management_reporting_not_treasury(message):
    result = route_request(message)
    assert result.agent == AgentName.management_reporting
    assert result.risk == ActionRisk.draft_only


def test_high_impact_gate_takes_priority_over_specialist_routing():
    result = route_request("حلل الضرائب ثم قدم الإقرار الضريبي النهائي")
    assert result.agent == AgentName.orchestrator
    assert result.risk == ActionRisk.human_approval_required
    assert result.matched_topics == ["high_impact_action"]
    assert result.execution_performed is False
