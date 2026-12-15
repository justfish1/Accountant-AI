from typing import Annotated, Any

import httpx
from fastapi import Depends, HTTPException
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from app.core.config import get_settings

bearer_scheme = HTTPBearer(auto_error=False)


def get_current_user(
    credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(bearer_scheme)],
) -> dict[str, Any]:
    """Delegate Supabase JWT signature and expiry verification to Supabase Auth."""
    if credentials is None or credentials.scheme.lower() != "bearer":
        raise HTTPException(status_code=401, detail="Authentication required",
                            headers={"WWW-Authenticate": "Bearer"})

    settings = get_settings()
    if not settings.supabase_url or not settings.supabase_publishable_key:
        raise HTTPException(status_code=503, detail="Authentication service is not configured")

    token = credentials.credentials
    try:
        response = httpx.get(
            f"{str(settings.supabase_url).rstrip('/')}/auth/v1/user",
            headers={"apikey": settings.supabase_publishable_key, "Authorization": f"Bearer {token}"},
            timeout=5.0,
        )
    except httpx.RequestError as exc:
        raise HTTPException(status_code=503, detail="Authentication service temporarily unavailable") from exc

    if response.status_code != 200:
        raise HTTPException(status_code=401, detail="Invalid or expired access token",
                            headers={"WWW-Authenticate": "Bearer"})
    try:
        user = response.json()
    except ValueError as exc:
        raise HTTPException(status_code=503, detail="Invalid authentication service response") from exc
    if not isinstance(user, dict) or not isinstance(user.get("id"), str):
        raise HTTPException(status_code=503, detail="Invalid authentication service response")

    # Keep the verified token internal to the request; never return it in API payloads.
    return {"id": user["id"], "access_token": token}
