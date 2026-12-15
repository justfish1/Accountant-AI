from decimal import Decimal
from typing import Any

import httpx
from fastapi import Depends, FastAPI, HTTPException
from pydantic import BaseModel, ConfigDict, Field

from app.core.config import get_settings
from app.core.security import get_current_user
from app.domain.journal import JournalLine, validate_journal_lines

app = FastAPI(
    title="ACCOUNTANT AI API",
    version="0.5.0",
    description="API foundation, authenticated organization management, and deterministic accounting validation.",
)


class CreateCompanyRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    legal_name: str = Field(min_length=2, max_length=200)
    country_code: str = Field(default="EG", pattern=r"^[A-Za-z]{2}$")
    base_currency: str = Field(default="EGP", pattern=r"^[A-Za-z]{3}$")
    fiscal_year_start_month: int = Field(default=1, ge=1, le=12)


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


class CreateOrganizationRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    name: str = Field(min_length=2, max_length=160)
    default_locale: str = Field(default="ar-EG", pattern=r"^(ar-EG|en-US)$")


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


@app.get("/v1/organizations", tags=["organizations"])
def list_my_organizations(user: dict = Depends(get_current_user)) -> dict[str, Any]:
    """List only memberships visible to the verified user through database RLS."""
    settings = get_settings()
    url = f"{str(settings.supabase_url).rstrip('/')}/rest/v1/organization_members"
    try:
        response = httpx.get(
            url,
            params={
                "select": "organization_id,role,organizations(name,default_locale)",
                "user_id": f"eq.{user['id']}",
                "order": "created_at.asc",
            },
            headers={
                "apikey": settings.supabase_publishable_key,
                "Authorization": f"Bearer {user['access_token']}",
            },
            timeout=8.0,
        )
    except httpx.RequestError as exc:
        raise HTTPException(status_code=503, detail="Organization service temporarily unavailable") from exc

    if response.status_code != 200:
        raise HTTPException(status_code=502, detail="Unable to retrieve organization memberships")
    try:
        memberships = response.json()
    except ValueError as exc:
        raise HTTPException(status_code=502, detail="Invalid organization service response") from exc
    if not isinstance(memberships, list):
        raise HTTPException(status_code=502, detail="Invalid organization service response")

    return {"organizations": memberships}


@app.post("/v1/organizations", tags=["organizations"], status_code=201)
def create_organization(
    payload: CreateOrganizationRequest,
    user: dict = Depends(get_current_user),
) -> dict[str, Any]:
    """Atomically create an organization and assign its verified caller as owner."""
    settings = get_settings()
    url = f"{str(settings.supabase_url).rstrip('/')}/rest/v1/rpc/create_organization"
    try:
        response = httpx.post(
            url,
            json={"p_name": payload.name, "p_default_locale": payload.default_locale},
            headers={
                "apikey": settings.supabase_publishable_key,
                "Authorization": f"Bearer {user['access_token']}",
                "Content-Type": "application/json",
            },
            timeout=8.0,
        )
    except httpx.RequestError as exc:
        raise HTTPException(status_code=503, detail="Organization service temporarily unavailable") from exc

    if response.status_code == 400:
        raise HTTPException(status_code=422, detail="Organization details were rejected")
    if response.status_code not in (200, 201):
        raise HTTPException(status_code=502, detail="Unable to create organization")
    try:
        result = response.json()
    except ValueError as exc:
        raise HTTPException(status_code=502, detail="Invalid organization service response") from exc
    if not isinstance(result, list) or len(result) != 1:
        raise HTTPException(status_code=502, detail="Invalid organization service response")

    return {"organization": result[0]}



@app.post("/v1/organizations/{organization_id}/companies", tags=["companies"], status_code=201)
def create_company(
    organization_id: str,
    payload: CreateCompanyRequest,
    user: dict = Depends(get_current_user),
) -> dict[str, Any]:
    """Create a company only when the verified user is an organization owner/admin."""
    settings = get_settings()
    url = f"{str(settings.supabase_url).rstrip('/')}/rest/v1/rpc/create_company"
    try:
        response = httpx.post(
            url,
            json={
                "p_organization_id": organization_id,
                "p_legal_name": payload.legal_name,
                "p_country_code": payload.country_code.upper(),
                "p_base_currency": payload.base_currency.upper(),
                "p_fiscal_year_start_month": payload.fiscal_year_start_month,
            },
            headers={
                "apikey": settings.supabase_publishable_key,
                "Authorization": f"Bearer {user['access_token']}",
                "Content-Type": "application/json",
            },
            timeout=8.0,
        )
    except httpx.RequestError as exc:
        raise HTTPException(status_code=503, detail="Company service temporarily unavailable") from exc

    if response.status_code == 400:
        raise HTTPException(status_code=422, detail="Company details were rejected")
    if response.status_code not in (200, 201):
        raise HTTPException(status_code=502, detail="Unable to create company")
    try:
        result = response.json()
    except ValueError as exc:
        raise HTTPException(status_code=502, detail="Invalid company service response") from exc
    if not isinstance(result, list) or len(result) != 1:
        raise HTTPException(status_code=502, detail="Invalid company service response")
    return {"company": result[0]}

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
