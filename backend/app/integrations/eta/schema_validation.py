"""Offline validation of ETA invoice JSON documents against authority schemas.

Only self-contained JSON Schema references are allowed. Validation never fetches
remote resources, executes code, signs documents, or contacts the ETA.
"""
from __future__ import annotations

from typing import Any

from jsonschema import FormatChecker
from jsonschema.validators import validator_for

from app.integrations.eta.document_types import decode_eta_json_schema


_LOCAL_REF_PREFIX = "#"
_REMOTE_REFERENCE_KEYWORDS = ("$ref", "$dynamicRef", "$recursiveRef")


def _reject_remote_references(value: Any, *, path: str = "$") -> None:
    """Reject remote references anywhere in a schema before validator creation."""
    if isinstance(value, dict):
        for keyword in _REMOTE_REFERENCE_KEYWORDS:
            reference = value.get(keyword)
            if reference is not None:
                if not isinstance(reference, str) or not reference.startswith(_LOCAL_REF_PREFIX):
                    raise ValueError(
                        f"ETA JSON Schema contains a non-local {keyword} at {path}"
                    )
        for key, child in value.items():
            _reject_remote_references(child, path=f"{path}.{key}")
    elif isinstance(value, list):
        for index, child in enumerate(value):
            _reject_remote_references(child, path=f"{path}[{index}]")


def validate_eta_document(
    document: dict[str, Any], encoded_schema: str
) -> list[dict[str, Any]]:
    """Return deterministic validation errors; an empty list means schema-valid.

    Malformed/unsupported schemas raise ValueError. Error paths are returned as
    JSON Pointer-like component arrays so callers can map them to invoice fields.
    """
    if not isinstance(document, dict):
        raise ValueError("ETA document must be a JSON object")

    schema = decode_eta_json_schema(encoded_schema)
    _reject_remote_references(schema)

    validator_class = validator_for(schema)
    try:
        validator_class.check_schema(schema)
    except Exception as exc:
        # Keep schema errors distinct from document validation failures.
        raise ValueError(f"ETA JSON Schema is invalid: {exc.message}") from exc

    validator = validator_class(schema, format_checker=FormatChecker())
    errors = sorted(
        validator.iter_errors(document),
        key=lambda error: (
            tuple(str(part) for part in error.absolute_path),
            error.validator or "",
            error.message,
        ),
    )
    return [
        {
            "path": list(error.absolute_path),
            "schema_path": list(error.absolute_schema_path),
            "keyword": error.validator,
            "message": error.message,
        }
        for error in errors
    ]
