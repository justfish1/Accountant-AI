import base64
import json
from datetime import datetime, timezone

import pytest

from app.integrations.eta.schema_sync import (
    API_BASE,
    IDENTITY_BASE,
    EtaSchemaSyncError,
    fetch_eta_document_schema,
)


class FakeResponse:
    def __init__(self, status_code, payload):
        self.status_code = status_code
        self._payload = payload

    def json(self):
        return self._payload


class FakeClient:
    def __init__(self, responses):
        self.responses = list(responses)
        self.calls = []

    def post(self, url, **kwargs):
        self.calls.append(("POST", url, kwargs))
        return self.responses.pop(0)

    def get(self, url, **kwargs):
        self.calls.append(("GET", url, kwargs))
        return self.responses.pop(0)


def test_fetches_active_published_eta_schema_and_hashes_original_bytes():
    schema_bytes = json.dumps({"type": "object", "properties": {"id": {"type": "string"}}}).encode()
    encoded = base64.b64encode(schema_bytes).decode()
    client = FakeClient([
        FakeResponse(200, {"access_token": "short-lived-token"}),
        FakeResponse(200, {"result": [{
            "id": 45, "name": "i", "activeFrom": "2020-01-01T00:00:00Z",
            "documentTypeVersions": [{
                "id": 41235, "name": "1.0", "versionNumber": "1.0",
                "status": "published", "activeFrom": "2020-01-01T00:00:00Z"
            }]
        }]}),
        FakeResponse(200, {
            "typeName": "i", "name": "1.0", "versionNumber": "1.0",
            "status": "published", "activeFrom": "2020-01-01T00:00:00Z",
            "jsonSchema": encoded
        }),
    ])

    result = fetch_eta_document_schema(
        client_id="client-id", client_secret="secret", document_type="i",
        now=datetime(2026, 12, 17, tzinfo=timezone.utc), http_client=client
    )

    import hashlib
    assert result["document_type"] == "i"
    assert result["document_type_version"] == "1.0"
    assert result["schema_sha256"] == hashlib.sha256(schema_bytes).hexdigest()
    assert result["schema_json"] == {"type": "object", "properties": {"id": {"type": "string"}}}
    assert client.calls[0][1] == f"{IDENTITY_BASE}/connect/token"
    assert client.calls[0][2]["data"]["grant_type"] == "client_credentials"
    assert client.calls[1][1] == f"{API_BASE}/api/v1.0/documenttypes"


def test_intermediary_taxpayer_id_is_forwarded_only_to_eta_calls():
    schema_bytes = b'{"type":"object"}'
    encoded = base64.b64encode(schema_bytes).decode()
    client = FakeClient([
        FakeResponse(200, {"access_token": "token"}),
        FakeResponse(200, {"result": [{
            "id": 45, "name": "i", "activeFrom": "2020-01-01T00:00:00Z",
            "documentTypeVersions": [{
                "id": 10, "name": "1.0", "versionNumber": "1.0",
                "status": "published", "activeFrom": "2020-01-01T00:00:00Z"
            }]
        }]}),
        FakeResponse(200, {
            "typeName": "i", "name": "1.0", "versionNumber": "1.0",
            "status": "published", "activeFrom": "2020-01-01T00:00:00Z",
            "jsonSchema": encoded
        }),
    ])

    fetch_eta_document_schema(
        client_id="client-id", client_secret="secret", document_type="i",
        taxpayer_id="123456789", http_client=client
    )

    assert client.calls[0][2]["headers"]["onbehalfof"] == "123456789"
    assert client.calls[1][2]["headers"]["onbehalfof"] == "123456789"
    assert client.calls[0][2]["auth"] == ("client-id", "secret")
    assert client.calls[1][2]["headers"]["Authorization"] == "Bearer token"
    assert "secret" not in client.calls[1][2]["headers"]["Authorization"]


def test_rejects_eta_authentication_failure():
    client = FakeClient([FakeResponse(401, {"error": "invalid_client"})])
    with pytest.raises(EtaSchemaSyncError, match="authentication failed"):
        fetch_eta_document_schema(
            client_id="client-id", client_secret="secret", document_type="i", http_client=client
        )


def test_rejects_schema_response_with_remote_reference():
    encoded = base64.b64encode(json.dumps({
        "type": "object", "properties": {"line": {"$ref": "https://example.invalid/schema"}}
    }).encode()).decode()
    client = FakeClient([
        FakeResponse(200, {"access_token": "token"}),
        FakeResponse(200, {"result": [{
            "id": 45, "name": "i", "activeFrom": "2020-01-01T00:00:00Z",
            "documentTypeVersions": [{
                "id": 10, "name": "1.0", "versionNumber": "1.0",
                "status": "published", "activeFrom": "2020-01-01T00:00:00Z"
            }]
        }]}),
        FakeResponse(200, {
            "typeName": "i", "name": "1.0", "versionNumber": "1.0",
            "status": "published", "activeFrom": "2020-01-01T00:00:00Z",
            "jsonSchema": encoded
        }),
    ])
    with pytest.raises(EtaSchemaSyncError, match="validate ETA PreProd schema"):
        fetch_eta_document_schema(
            client_id="client-id", client_secret="secret", document_type="i", http_client=client
        )
