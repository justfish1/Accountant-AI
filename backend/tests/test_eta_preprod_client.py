import base64
import json

import pytest

from app.integrations.eta.client import API_URL, IDENTITY_URL, EtaClientError, EtaPreprodClient
from app.integrations.eta.invoice_v1 import build_eta_invoice_v1_document
from test_eta_invoice_v1 import source_document

SUBMISSION = "S" * 26


class FakeEta:
    """A stand-in for the pre-production environment, following the published API shapes."""

    def __init__(self):
        self.calls = []
        self.documents = []
        self.status_checks = 0
        self.duplicate = False

    def __call__(self, method, url, headers, body):
        self.calls.append((method, url))
        if url == IDENTITY_URL:
            expected = "Basic " + base64.b64encode(b"fake-id:fake-secret").decode()
            if headers["Authorization"] != expected:
                return 400, {}, b'{"error": "invalid_client"}'
            return 200, {}, b'{"access_token": "fake-token", "token_type": "Bearer", "expires_in": 3600}'
        assert headers["Authorization"] == "Bearer fake-token"
        if method == "POST":
            if self.duplicate:
                return 422, {"Retry-After": "600"}, b"{}"
            accepted, rejected = [], []
            for number, document in enumerate(json.loads(body)["documents"]):
                tax = sum(item["amount"] for item in document["taxTotals"])
                if abs(document["netAmount"] + tax - document["totalAmount"]) > 0.00001:
                    rejected.append({"internalId": document["internalId"],
                                     "error": {"code": "TotalMismatch", "message": "Totals do not add up"}})
                    continue
                uuid = f"{number:026d}"
                self.documents.append({"uuid": uuid, "internalId": document["internalId"]})
                accepted.append({"uuid": uuid, "longId": "L" * 42, "internalId": document["internalId"]})
            return 202, {}, json.dumps({"submissionUUID": SUBMISSION, "acceptedDocuments": accepted,
                                        "rejectedDocuments": rejected}).encode()
        self.status_checks += 1
        done = self.status_checks > 1
        return 200, {}, json.dumps({
            "uuid": SUBMISSION, "documentCount": len(self.documents),
            "overallStatus": "valid" if done else "in progress",
            "documentSummary": [{**item, "status": "valid" if done else "submitted"} for item in self.documents],
        }).encode()


def client(fake, secret="fake-secret"):
    return EtaPreprodClient("fake-id", secret, transport=fake)


def invoice(**changes):
    return build_eta_invoice_v1_document({**source_document(), **changes})


def test_fake_invoice_goes_from_login_to_valid():
    fake = FakeEta()
    eta = client(fake)

    accepted = eta.submit([invoice()])
    first = eta.submission_status(accepted.submissionUUID)
    second = eta.submission_status(accepted.submissionUUID)

    assert [item.internalId for item in accepted.acceptedDocuments] == ["ERP-INV-1001"]
    assert (first.overallStatus, second.overallStatus) == ("in progress", "valid")
    assert [url for _, url in fake.calls].count(IDENTITY_URL) == 1
    assert all(url == IDENTITY_URL or url.startswith(API_URL) for _, url in fake.calls)
    assert ".preprod." in IDENTITY_URL and ".preprod." in API_URL


def test_rejected_invoice_is_reported_with_its_reason():
    document = invoice(internalId="ERP-INV-BAD")
    document["totalAmount"] = 999

    result = client(FakeEta()).submit([document])

    assert result.acceptedDocuments == []
    assert result.rejectedDocuments[0].error.code == "TotalMismatch"


def test_wrong_secret_stops_before_any_document_is_sent():
    fake = FakeEta()
    with pytest.raises(EtaClientError, match="login was refused"):
        client(fake, secret="wrong").submit([invoice()])
    assert [url for _, url in fake.calls] == [IDENTITY_URL]


def test_duplicate_submission_returns_the_waiting_time():
    fake = FakeEta()
    fake.duplicate = True
    with pytest.raises(EtaClientError) as error:
        client(fake).submit([invoice()])
    assert error.value.retry_after == 600


def test_missing_credentials_are_refused():
    with pytest.raises(EtaClientError):
        EtaPreprodClient("", "")
