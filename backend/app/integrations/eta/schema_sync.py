"""Authenticated retrieval of active ETA PreProd document JSON Schemas.

TLS verification stays enabled. This module never submits taxpayer documents.
"""
from __future__ import annotations

import base64
import hashlib
from datetime import datetime, timezone
from typing import Any

import httpx
from pydantic import ValidationError

from app.integrations.eta.document_types import (
    EtaDocumentType,
    EtaDocumentTypeVersion,
    decode_eta_json_schema,
    select_published_version,
)
from app.integrations.eta.schema_validation import validate_eta_document


IDENTITY_BASE = "https://id.preprod.eta.gov.eg"
API_BASE = "https://api.preprod.invoicing.eta.gov.eg"


class EtaSchemaSyncError(RuntimeError):
    def __init__(self, message: str, *, upstream_status: int | None = None):
        super().__init__(message)
        self.upstream_status = upstream_status


def fetch_eta_document_schema(
    *,
    client_id: str,
    client_secret: str,
    document_type: str,
    taxpayer_id: str | None = None,
    now: datetime | None = None,
    timeout_seconds: int = 20,
    http_client: Any | None = None,
) -> dict[str, Any]:
    """Fetch one active published version and return validated schema metadata."""
    if not client_id.strip() or not client_secret:
        raise EtaSchemaSyncError("ETA PreProd credentials are not configured")
    if not document_type.strip() or len(document_type) > 20:
        raise EtaSchemaSyncError("Invalid ETA document type")
    instant = now or datetime.now(timezone.utc)
    if instant.tzinfo is None or instant.utcoffset() is None:
        raise EtaSchemaSyncError("Schema retrieval requires a timezone-aware instant")

    owns_client = http_client is None
    client = http_client or httpx.Client(timeout=timeout_seconds, verify=True)
    headers = {"Accept": "application/json"}
    if taxpayer_id:
        headers["onbehalfof"] = taxpayer_id

    try:
        token_response = client.post(
            f"{IDENTITY_BASE}/connect/token",
            auth=(client_id, client_secret),
            data={"grant_type": "client_credentials", "scope": "InvoicingAPI"},
            headers=headers,
        )
        if token_response.status_code != 200:
            raise EtaSchemaSyncError("ETA PreProd authentication failed", upstream_status=token_response.status_code)
        token_payload = token_response.json()
        access_token = token_payload.get("access_token") if isinstance(token_payload, dict) else None
        if not isinstance(access_token, str) or not access_token:
            raise EtaSchemaSyncError("ETA returned an invalid access-token response")
        api_headers = {"Authorization": f"Bearer {access_token}", "Accept": "application/json"}
        if taxpayer_id:
            api_headers["onbehalfof"] = taxpayer_id

        catalogue_response = client.get(f"{API_BASE}/api/v1.0/documenttypes", headers=api_headers)
        if catalogue_response.status_code != 200:
            raise EtaSchemaSyncError("ETA document-type catalogue request failed", upstream_status=catalogue_response.status_code)
        catalogue = catalogue_response.json()
        rows = catalogue.get("result") if isinstance(catalogue, dict) else None
        if not isinstance(rows, list):
            raise EtaSchemaSyncError("ETA returned an invalid document-type catalogue")
        matches = [row for row in rows if isinstance(row, dict) and row.get("name") == document_type]
        if len(matches) != 1:
            raise EtaSchemaSyncError("Requested ETA document type was not found uniquely")
        document = EtaDocumentType.model_validate(matches[0])
        selected = select_published_version(document, at=instant)

        detail_response = client.get(
            f"{API_BASE}/api/v1.0/documenttypes/{document.id}/versions/{selected.id}",
            headers=api_headers,
        )
        if detail_response.status_code != 200:
            raise EtaSchemaSyncError("ETA document-schema request failed", upstream_status=detail_response.status_code)
        detail = EtaDocumentTypeVersion.model_validate(detail_response.json())
        if detail.typeName != document_type or detail.name != selected.name or detail.status != "published":
            raise EtaSchemaSyncError("ETA schema response does not match the selected published version")
        if detail.activeFrom > instant or (detail.activeTo is not None and instant >= detail.activeTo):
            raise EtaSchemaSyncError("ETA returned a schema outside its active period")

        schema = decode_eta_json_schema(detail.jsonSchema)
        # Also checks the JSON Schema meta-schema and rejects remote references.
        validate_eta_document({}, detail.jsonSchema)
        raw_schema = base64.b64decode(detail.jsonSchema, validate=True)
        return {
            "document_type": detail.typeName,
            "document_type_version": detail.name,
            "schema_sha256": hashlib.sha256(raw_schema).hexdigest(),
            "schema_json": schema,
            "schema_json_base64": detail.jsonSchema,
            "effective_from": detail.activeFrom.isoformat(),
            "effective_to": detail.activeTo.isoformat() if detail.activeTo else None,
        }
    except httpx.RequestError as exc:
        raise EtaSchemaSyncError("ETA PreProd is temporarily unavailable", upstream_status=503) from exc
    except (ValueError, ValidationError) as exc:
        raise EtaSchemaSyncError("Unable to validate ETA PreProd schema response") from exc
    finally:
        if owns_client:
            client.close()
