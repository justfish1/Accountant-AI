import base64
import json

import pytest

from app.integrations.eta.schema_validation import validate_eta_document


def encoded(schema):
    return base64.b64encode(json.dumps(schema).encode("utf-8")).decode("ascii")


def test_validates_document_against_eta_schema():
    schema = {
        "$schema": "https://json-schema.org/draft/2020-12/schema",
        "type": "object",
        "required": ["issuer", "total"],
        "properties": {
            "issuer": {"type": "string", "minLength": 1},
            "total": {"type": "number", "minimum": 0},
        },
        "additionalProperties": False,
    }

    assert validate_eta_document({"issuer": "Company A", "total": 125.5}, encoded(schema)) == []


def test_returns_structured_errors_for_invalid_document():
    schema = {
        "type": "object",
        "required": ["issuer", "total"],
        "properties": {"issuer": {"type": "string"}, "total": {"type": "number"}},
    }

    errors = validate_eta_document({"issuer": 123, "extra": True}, encoded(schema))

    assert errors
    assert all(set(error) == {"path", "schema_path", "keyword", "message"} for error in errors)
    assert any(error["keyword"] == "required" for error in errors)
    assert any(error["keyword"] == "type" and error["path"] == ["issuer"] for error in errors)


def test_supports_local_json_schema_references_without_network_access():
    schema = {
        "$schema": "https://json-schema.org/draft/2020-12/schema",
        "$defs": {"money": {"type": "number", "minimum": 0}},
        "type": "object",
        "properties": {"amount": {"$ref": "#/$defs/money"}},
        "required": ["amount"],
    }

    assert validate_eta_document({"amount": 10}, encoded(schema)) == []
    errors = validate_eta_document({"amount": -1}, encoded(schema))
    assert errors[0]["path"] == ["amount"]


@pytest.mark.parametrize(
    "reference",
    [
        "https://example.com/schema.json",
        "//example.com/schema.json",
        "urn:example:remote-schema",
    ],
)
def test_rejects_remote_schema_references(reference):
    schema = {"type": "object", "properties": {"line": {"$ref": reference}}}

    with pytest.raises(ValueError, match="non-local"):
        validate_eta_document({"line": {}}, encoded(schema))


def test_rejects_malformed_json_schema():
    schema = {"type": "object", "required": "not-an-array"}

    with pytest.raises(ValueError, match="JSON Schema is invalid"):
        validate_eta_document({}, encoded(schema))


def test_rejects_non_object_eta_document():
    with pytest.raises(ValueError, match="must be a JSON object"):
        validate_eta_document([], encoded({"type": "object"}))


def test_enforces_standard_json_schema_formats():
    schema = {
        "$schema": "https://json-schema.org/draft/2020-12/schema",
        "type": "object",
        "properties": {"issueDate": {"type": "string", "format": "date"}},
        "required": ["issueDate"],
    }

    assert validate_eta_document({"issueDate": "2026-12-17"}, encoded(schema)) == []
    errors = validate_eta_document({"issueDate": "not-a-date"}, encoded(schema))
    assert errors[0]["keyword"] == "format"
    assert errors[0]["path"] == ["issueDate"]


@pytest.mark.parametrize("keyword", ["$dynamicRef", "$recursiveRef"])
def test_rejects_remote_dynamic_schema_references(keyword):
    schema = {"type": "object", "properties": {"line": {keyword: "https://example.com/schema.json"}}}

    with pytest.raises(ValueError, match="non-local"):
        validate_eta_document({"line": {}}, encoded(schema))
