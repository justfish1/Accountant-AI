import base64
import json
from datetime import datetime, timezone

import pytest
from app.integrations.eta.document_types import (
    EtaDocumentType,
    EtaDocumentTypeVersion,
    decode_eta_json_schema,
    select_published_version,
)


def test_decodes_eta_base64_json_schema():
    encoded = base64.b64encode(
        json.dumps({"type": "object", "properties": {"invoiceLines": {"type": "array"}}}).encode()
    ).decode()

    schema = decode_eta_json_schema(encoded)

    assert schema["properties"]["invoiceLines"]["type"] == "array"


@pytest.mark.parametrize("encoded", ["not-base64!", base64.b64encode(b"not json").decode()])
def test_rejects_invalid_eta_schema(encoded):
    with pytest.raises(ValueError):
        decode_eta_json_schema(encoded)


def test_rejects_non_object_document_schema():
    encoded = base64.b64encode(json.dumps({"type": "array"}).encode()).decode()

    with pytest.raises(ValueError, match="must describe an object"):
        decode_eta_json_schema(encoded)


def test_selects_latest_published_version_active_at_instant():
    document_type = EtaDocumentType.model_validate(
        {
            "id": 45,
            "name": "i",
            "activeFrom": "2020-01-01T00:00:00Z",
            "documentTypeVersions": [
                {
                    "id": 10,
                    "name": "1.0",
                    "versionNumber": 1.0,
                    "status": "published",
                    "activeFrom": "2020-01-01T00:00:00Z",
                },
                {
                    "id": 11,
                    "name": "1.1",
                    "versionNumber": 1.1,
                    "status": "published",
                    "activeFrom": "2026-01-01T00:00:00Z",
                },
                {
                    "id": 12,
                    "name": "2.0",
                    "versionNumber": 2.0,
                    "status": "deactivated",
                    "activeFrom": "2026-06-01T00:00:00Z",
                },
            ],
        }
    )

    selected = select_published_version(
        document_type, at=datetime(2026, 12, 1, tzinfo=timezone.utc)
    )

    assert selected.id == 11
    assert selected.name == "1.1"


def test_does_not_select_future_or_expired_versions():
    document_type = EtaDocumentType.model_validate(
        {
            "id": 45,
            "name": "i",
            "activeFrom": "2020-01-01T00:00:00Z",
            "documentTypeVersions": [
                {
                    "id": 10,
                    "name": "1.0",
                    "versionNumber": 1.0,
                    "status": "published",
                    "activeFrom": "2020-01-01T00:00:00Z",
                    "activeTo": "2026-01-01T00:00:00Z",
                },
                {
                    "id": 11,
                    "name": "1.1",
                    "versionNumber": 1.1,
                    "status": "published",
                    "activeFrom": "2027-01-01T00:00:00Z",
                },
            ],
        }
    )

    with pytest.raises(ValueError, match="no published document version"):
        select_published_version(
            document_type, at=datetime(2026, 12, 1, tzinfo=timezone.utc)
        )


def test_rejects_naive_version_selection_datetime():
    document_type = EtaDocumentType.model_validate(
        {
            "id": 45,
            "name": "i",
            "activeFrom": "2020-01-01T00:00:00Z",
            "documentTypeVersions": [
                {
                    "id": 10,
                    "name": "1.0",
                    "versionNumber": 1.0,
                    "status": "published",
                    "activeFrom": "2020-01-01T00:00:00Z",
                }
            ],
        }
    )

    with pytest.raises(ValueError, match="timezone-aware"):
        select_published_version(document_type, at=datetime(2026, 12, 1))


def test_parses_official_full_document_type_version_response_without_summary_id():
    encoded = base64.b64encode(json.dumps({"type": "object"}).encode()).decode()
    version = EtaDocumentTypeVersion.model_validate(
        {
            "typeName": "i",
            "name": "1.0",
            "versionNumber": "1.0",
            "status": "published",
            "activeFrom": "2026-01-01T00:00:00Z",
            "jsonSchema": encoded,
            "xmlSchema": "encoded-xml-schema",
        }
    )

    assert version.typeName == "i"
    assert version.name == "1.0"
    assert decode_eta_json_schema(version.jsonSchema) == {"type": "object"}


def test_rejects_document_type_outside_its_active_window():
    document_type = EtaDocumentType.model_validate(
        {
            "id": 45,
            "name": "i",
            "activeFrom": "2020-01-01T00:00:00Z",
            "activeTo": "2026-01-01T00:00:00Z",
            "documentTypeVersions": [
                {
                    "id": 10,
                    "name": "1.0",
                    "versionNumber": "1.0",
                    "status": "published",
                    "activeFrom": "2020-01-01T00:00:00Z",
                }
            ],
        }
    )

    with pytest.raises(ValueError, match="document type is not active"):
        select_published_version(
            document_type, at=datetime(2026, 12, 1, tzinfo=timezone.utc)
        )
