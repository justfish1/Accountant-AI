"""ETA document-type catalogue and schema metadata contracts.

The active schema is authority-controlled and must be retrieved for the taxpayer's
current document type/version. This module does not hard-code a statutory schema.
"""
from __future__ import annotations

import base64
import binascii
import json
from datetime import datetime, timezone
from decimal import Decimal
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator


class EtaDocumentTypeVersionSummary(BaseModel):
    model_config = ConfigDict(extra="allow")

    id: int = Field(gt=0)
    name: str = Field(min_length=1, max_length=40)
    versionNumber: Decimal
    status: Literal["published", "deactivated"]
    activeFrom: datetime
    activeTo: datetime | None = None


class EtaDocumentType(BaseModel):
    model_config = ConfigDict(extra="allow")

    id: int = Field(gt=0)
    name: str = Field(min_length=1, max_length=40)
    description: str | None = Field(default=None, max_length=500)
    activeFrom: datetime
    activeTo: datetime | None = None
    documentTypeVersions: list[EtaDocumentTypeVersionSummary] = Field(min_length=1, max_length=100)


class EtaDocumentTypeVersion(BaseModel):
    """Full response from GET /documenttypes/{id}/versions/{vid}."""

    model_config = ConfigDict(extra="allow")

    typeName: str = Field(min_length=1, max_length=40)
    name: str = Field(min_length=1, max_length=40)
    versionNumber: Decimal
    status: Literal["published", "deactivated"]
    activeFrom: datetime
    activeTo: datetime | None = None
    description: str | None = Field(default=None, max_length=500)
    jsonSchema: str = Field(min_length=1, max_length=2_000_000)
    xmlSchema: str | None = Field(default=None, max_length=2_000_000)

    @field_validator("activeFrom", "activeTo")
    @classmethod
    def validate_effective_date_timezone(cls, value: datetime | None) -> datetime | None:
        return _ensure_timezone(value)


def _ensure_timezone(value: datetime | None) -> datetime | None:
    if value is not None and value.tzinfo is None:
        raise ValueError("ETA effective dates must include a timezone")
    return value


class EtaDocumentTypeVersionWindow(BaseModel):
    """Validated time window used for version selection."""

    activeFrom: datetime
    activeTo: datetime | None = None

    @field_validator("activeFrom", "activeTo")
    @classmethod
    def validate_effective_date_timezone(cls, value: datetime | None) -> datetime | None:
        return _ensure_timezone(value)


def decode_eta_json_schema(encoded_schema: str) -> dict[str, Any]:
    """Decode ETA's Base64 JSON Schema without executing or fetching anything."""
    try:
        raw = base64.b64decode(encoded_schema, validate=True)
        schema = json.loads(raw.decode("utf-8"))
    except (binascii.Error, UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise ValueError("ETA jsonSchema must be valid Base64-encoded UTF-8 JSON") from exc
    if not isinstance(schema, dict) or schema.get("type") not in (None, "object"):
        raise ValueError("ETA document JSON Schema must describe an object")
    if "$ref" in schema and not isinstance(schema["$ref"], str):
        raise ValueError("ETA JSON Schema $ref must be a string")
    return schema


def select_published_version(
    document_type: EtaDocumentType, *, at: datetime | None = None
) -> EtaDocumentTypeVersionSummary:
    """Select the highest published version active at the supplied UTC instant."""
    instant = at or datetime.now(timezone.utc)
    if instant.tzinfo is None or instant.utcoffset() is None:
        raise ValueError("Version selection requires a timezone-aware datetime")

    type_window = EtaDocumentTypeVersionWindow(
        activeFrom=document_type.activeFrom, activeTo=document_type.activeTo
    )
    if instant < type_window.activeFrom or (
        type_window.activeTo is not None and instant >= type_window.activeTo
    ):
        raise ValueError("ETA document type is not active at this instant")

    candidates = []
    for version in document_type.documentTypeVersions:
        window = EtaDocumentTypeVersionWindow(
            activeFrom=version.activeFrom, activeTo=version.activeTo
        )
        if (
            version.status == "published"
            and window.activeFrom <= instant
            and (window.activeTo is None or instant < window.activeTo)
        ):
            candidates.append(version)

    if not candidates:
        raise ValueError("ETA has no published document version active at this instant")
    return max(candidates, key=lambda version: (version.versionNumber, version.activeFrom))
