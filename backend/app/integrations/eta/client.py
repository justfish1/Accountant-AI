"""Client for the ETA eInvoicing pre-production (test) environment.

Only the pre-production hosts are reachable by design. Documents are sent as
given: CADES-BES signing is not implemented, so this client is not evidence that
the tax authority would accept them. Credentials are passed in by the caller and
are never stored or logged.
"""

import base64
import json
import time
import urllib.error
import urllib.parse
import urllib.request
from collections.abc import Callable, Mapping
from datetime import datetime, timezone
from decimal import Decimal
from typing import Any

from .contracts import (
    EtaSubmissionAccepted,
    EtaSubmissionStatusResponse,
    parse_submission_response,
    parse_submission_status,
)

IDENTITY_URL = "https://id.preprod.eta.gov.eg/connect/token"
API_URL = "https://api.preprod.invoicing.eta.gov.eg/api/v1.0"

# (method, url, headers, body) -> (status, response headers, response body)
Transport = Callable[[str, str, Mapping[str, str], bytes | None], tuple[int, Mapping[str, str], bytes]]


class EtaClientError(RuntimeError):
    def __init__(self, message: str, status: int | None = None, retry_after: int | None = None):
        super().__init__(message)
        self.status = status
        self.retry_after = retry_after


def _urllib_transport(method: str, url: str, headers: Mapping[str, str], body: bytes | None):
    request = urllib.request.Request(url, data=body, headers=dict(headers), method=method)
    try:
        with urllib.request.urlopen(request, timeout=20) as response:
            return response.status, dict(response.headers), response.read()
    except urllib.error.HTTPError as exc:
        return exc.code, dict(exc.headers), exc.read()
    except urllib.error.URLError as exc:
        raise EtaClientError("ETA is unreachable") from exc


def _encode(value: Any) -> Any:
    if isinstance(value, Decimal):
        return float(value)
    if isinstance(value, datetime):
        return value.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    raise TypeError(f"Unsupported value in ETA document: {type(value).__name__}")


def _json(status: int, body: bytes) -> dict[str, Any]:
    try:
        payload = json.loads(body)
    except ValueError as exc:
        raise EtaClientError("ETA returned an unreadable response", status) from exc
    if not isinstance(payload, dict):
        raise EtaClientError("ETA returned an unexpected response", status)
    return payload


class EtaPreprodClient:
    def __init__(self, client_id: str, client_secret: str, transport: Transport = _urllib_transport,
                 clock: Callable[[], float] = time.monotonic):
        if not client_id or not client_secret:
            raise EtaClientError("ETA pre-production credentials are not configured")
        self._basic = base64.b64encode(f"{client_id}:{client_secret}".encode()).decode()
        self._transport = transport
        self._clock = clock
        self._token: str | None = None
        self._expires_at = 0.0

    def _access_token(self) -> str:
        if self._token and self._clock() < self._expires_at:
            return self._token
        status, _, body = self._transport(
            "POST", IDENTITY_URL,
            {"Authorization": f"Basic {self._basic}", "Content-Type": "application/x-www-form-urlencoded"},
            urllib.parse.urlencode({"grant_type": "client_credentials", "scope": "InvoicingAPI"}).encode(),
        )
        if status != 200:
            raise EtaClientError("ETA login was refused", status)
        payload = _json(status, body)
        token, lifetime = payload.get("access_token"), payload.get("expires_in")
        if not isinstance(token, str) or not token or not isinstance(lifetime, int):
            raise EtaClientError("ETA login response is incomplete", status)
        self._token = token
        self._expires_at = self._clock() + max(lifetime - 60, 0)
        return token

    def submit(self, documents: list[dict[str, Any]]) -> EtaSubmissionAccepted:
        """Send documents. Acceptance here still needs a later status check."""
        if not documents:
            raise EtaClientError("There are no documents to submit")
        status, headers, body = self._transport(
            "POST", f"{API_URL}/documentsubmissions/",
            {"Authorization": f"Bearer {self._access_token()}", "Content-Type": "application/json"},
            json.dumps({"documents": documents}, default=_encode, ensure_ascii=False).encode(),
        )
        if status == 422:
            retry = {k.lower(): v for k, v in headers.items()}.get("retry-after", "")
            raise EtaClientError("ETA treats this as a duplicate submission", status,
                                 int(retry) if retry.isdigit() else None)
        if status != 202:
            raise EtaClientError("ETA did not accept the submission", status)
        return parse_submission_response(status, _json(status, body))

    def submission_status(self, submission_uuid: str) -> EtaSubmissionStatusResponse:
        if not (len(submission_uuid) == 26 and submission_uuid.isalnum()):
            raise EtaClientError("Invalid ETA submission identifier")
        status, _, body = self._transport(
            "GET", f"{API_URL}/documentsubmissions/{submission_uuid}",
            {"Authorization": f"Bearer {self._access_token()}"}, None,
        )
        if status != 200:
            raise EtaClientError("ETA submission status is unavailable", status)
        return parse_submission_status(_json(status, body))
