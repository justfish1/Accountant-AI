from decimal import Decimal

from fastapi import Depends, FastAPI, HTTPException
from pydantic import BaseModel, ConfigDict, Field

from app.core.security import get_current_user
from app.domain.journal import JournalLine, validate_journal_lines

app = FastAPI(
    title="ACCOUNTANT AI API",
    version="0.3.0",
    description="API foundation, authentication, and deterministic accounting validation.",
)


class JournalLineInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    account_id: str = Field(min_length=1, max_length=100)
    debit: Decimal = Field(default=Decimal("0"), ge=0, max_digits=20, decimal_places=4)
    credit: Decimal = Field(default=Decimal("0"), ge=0, max_digits=20, decimal_places=4)


class JournalValidationRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    currency: str = Field(default="EGP", min_length=3, max_length=3, pattern=r"^[A-Z]{3}$")
    decimal_places: int = Field(default=2, ge=0, le=4)
    lines: list[JournalLineInput] = Field(min_length=2, max_length=500)


@app.get("/health", tags=["system"])
def health_check() -> dict[str, str]:
    """Minimal liveness response without exposing infrastructure details."""
    return {"status": "ok", "service": "accountant-ai-api"}


@app.get("/", tags=["system"])
def root() -> dict[str, str]:
    return {
        "name": "ACCOUNTANT AI",
        "status": "foundation",
        "message": "Accounting functionality is not yet enabled.",
    }


@app.get("/v1/auth/me", tags=["identity"])
def read_current_user(user: dict = Depends(get_current_user)) -> dict[str, str]:
    """Return the authenticated Supabase user ID; no profile metadata is trusted."""
    return {"user_id": user["id"]}


@app.post("/v1/journal-entries/validate", tags=["accounting"])
def validate_journal_entry(payload: JournalValidationRequest) -> dict:
    """Validate a proposed entry only; this endpoint never saves or posts it."""
    try:
        debit, credit = validate_journal_lines(
            [
                JournalLine(account_id=line.account_id, debit=line.debit, credit=line.credit)
                for line in payload.lines
            ],
            decimal_places=payload.decimal_places,
        )
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc

    return {
        "valid": True,
        "status": "validated_not_posted",
        "currency": payload.currency,
        "total_debit": str(debit),
        "total_credit": str(credit),
        "line_count": len(payload.lines),
    }
