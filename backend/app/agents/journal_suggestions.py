from decimal import Decimal, InvalidOperation
import re
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, ValidationError, field_validator

from app.agents.contracts import ActionRisk


class JournalProposalLine(BaseModel):
    model_config = ConfigDict(extra="forbid")

    account_id: str = Field(min_length=1, max_length=100)
    debit: Decimal = Decimal("0")
    credit: Decimal = Decimal("0")
    evidence: str = Field(min_length=1, max_length=1000)

    @field_validator("debit", "credit")
    @classmethod
    def validate_amount(cls, value: Decimal) -> Decimal:
        if not value.is_finite() or value < 0:
            raise ValueError("Journal amounts must be finite and non-negative")
        try:
            if value.quantize(Decimal("0.0001")) != value:
                raise ValueError("Journal amounts may have at most four decimal places")
        except InvalidOperation as exc:
            raise ValueError("Invalid journal amount precision") from exc
        return value


class JournalProposalModel(BaseModel):
    model_config = ConfigDict(extra="forbid")

    summary: str = Field(min_length=1, max_length=2000)
    assumptions: list[str] = Field(default_factory=list, max_length=30)
    warnings: list[str] = Field(default_factory=list, max_length=30)
    confidence: float = Field(ge=0, le=1)
    lines: list[JournalProposalLine] = Field(default_factory=list, max_length=500)


class JournalProposalValidationError(ValueError):
    pass


def validate_journal_proposal(
    raw: dict[str, Any],
    accounts: list[dict[str, Any]],
    source_text: str | None = None,
) -> dict[str, Any]:
    try:
        proposal = JournalProposalModel.model_validate(raw)
    except ValidationError as exc:
        raise JournalProposalValidationError("AI output does not match the journal proposal contract") from exc

    account_index = {
        str(account["id"]): account
        for account in accounts
        if account.get("id") is not None and account.get("is_active", True)
    }
    total_debit = Decimal("0")
    total_credit = Decimal("0")
    normalized_lines: list[dict[str, Any]] = []

    if not proposal.lines:
        return {
            "summary": proposal.summary,
            "assumptions": proposal.assumptions,
            "warnings": proposal.warnings or ["المستند لا يحتوي على أدلة كافية لاقتراح قيد."],
            "confidence": proposal.confidence,
            "lines": [],
            "total_debit": "0",
            "total_credit": "0",
            "risk": ActionRisk.draft_only.value,
            "status": "needs_input",
            "human_review_required": True,
            "external_model_used": True,
            "execution_performed": False,
        }
    if len(proposal.lines) < 2:
        raise JournalProposalValidationError("A journal proposal must contain at least two lines")

    normalized_source = " ".join(source_text.casefold().split()) if source_text else None
    for line in proposal.lines:
        if normalized_source is not None:
            normalized_evidence = " ".join(line.evidence.casefold().split())
            if normalized_evidence not in normalized_source:
                raise JournalProposalValidationError("Evidence must be an exact excerpt from the supplied source text")
        account = account_index.get(line.account_id)
        if account is None:
            raise JournalProposalValidationError("AI proposed an account outside the active company chart")
        if (line.debit > 0) == (line.credit > 0):
            raise JournalProposalValidationError("Each proposal line must contain exactly one positive side")
        total_debit += line.debit
        total_credit += line.credit
        normalized_lines.append({
            "account_id": line.account_id,
            "account_code": str(account["code"]),
            "account_name": str(account["name"]),
            "account_type": str(account["account_type"]),
            "debit": format(line.debit, "f"),
            "credit": format(line.credit, "f"),
            "evidence": line.evidence,
        })

    if total_debit <= 0 or total_debit != total_credit:
        raise JournalProposalValidationError("AI proposal must be non-zero and exactly balanced")

    return {
        "summary": proposal.summary,
        "assumptions": proposal.assumptions,
        "warnings": proposal.warnings,
        "confidence": proposal.confidence,
        "lines": normalized_lines,
        "total_debit": format(total_debit, "f"),
        "total_credit": format(total_credit, "f"),
        "risk": ActionRisk.draft_only.value,
        "status": "proposal",
        "human_review_required": True,
        "external_model_used": True,
        "execution_performed": False,
    }


class FinancialInsight(BaseModel):
    model_config = ConfigDict(extra="forbid")

    title: str = Field(min_length=1, max_length=120)
    explanation: str = Field(min_length=1, max_length=1200)
    metric_keys: list[str] = Field(min_length=1, max_length=8)
    priority: Literal["low", "medium", "high"]
    confidence: float = Field(ge=0, le=1)


class FinancialAnalysisModel(BaseModel):
    model_config = ConfigDict(extra="forbid")

    summary: str = Field(min_length=1, max_length=2000)
    insights: list[FinancialInsight] = Field(default_factory=list, max_length=10)
    warnings: list[str] = Field(default_factory=list, max_length=20)
    follow_up_questions: list[str] = Field(default_factory=list, max_length=10)
    confidence: float = Field(ge=0, le=1)


class FinancialAnalysisValidationError(ValueError):
    pass


def validate_financial_analysis(
    raw: dict[str, Any],
    metrics: dict[str, str | None],
) -> dict[str, Any]:
    """Validate a read-only narrative against server-computed metric identifiers."""
    try:
        analysis = FinancialAnalysisModel.model_validate(raw)
    except ValidationError as exc:
        raise FinancialAnalysisValidationError("AI output does not match the financial analysis contract") from exc

    available_metrics = {key for key, value in metrics.items() if value is not None}
    narrative = [
        analysis.summary,
        *[item.title for item in analysis.insights],
        *[item.explanation for item in analysis.insights],
        *analysis.warnings,
        *analysis.follow_up_questions,
    ]
    if any(re.search(r"[0-9٠-٩]", value) for value in narrative):
        raise FinancialAnalysisValidationError("Narrative text must not introduce numeric values; use server-computed metrics")
    for insight in analysis.insights:
        if len(set(insight.metric_keys)) != len(insight.metric_keys):
            raise FinancialAnalysisValidationError("Insight metric keys must be unique")
        if any(key not in available_metrics for key in insight.metric_keys):
            raise FinancialAnalysisValidationError("Insight references an unavailable financial metric")

    return analysis.model_dump(mode="json")
