from enum import Enum
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field


class AgentName(str, Enum):
    orchestrator = "orchestrator"
    financial_accounting = "financial_accounting"
    cost_accounting = "cost_accounting"
    tax = "tax"
    audit_controls = "audit_controls"
    inventory_procurement = "inventory_procurement"
    sales_receivables = "sales_receivables"
    payroll = "payroll"
    fixed_assets = "fixed_assets"
    treasury_banking = "treasury_banking"
    management_reporting = "management_reporting"
    independent_reviewer = "independent_reviewer"


class ActionRisk(str, Enum):
    read_only = "read_only"
    draft_only = "draft_only"
    human_approval_required = "human_approval_required"


class AgentRouteRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    message: str = Field(min_length=3, max_length=4000)
    locale: Literal["ar-EG", "en-US"] = "ar-EG"


class AgentRouteResponse(BaseModel):
    agent: AgentName
    risk: ActionRisk
    status: Literal["routed_for_review"] = "routed_for_review"
    matched_topics: list[str] = Field(default_factory=list)
    explanation: str
    external_model_used: Literal[False] = False
    execution_performed: Literal[False] = False
