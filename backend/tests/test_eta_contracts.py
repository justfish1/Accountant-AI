import pytest
from pydantic import ValidationError

from app.integrations.eta.contracts import (
    parse_submission_response,
    parse_submission_status,
)


def test_submission_acknowledgement_is_accepted_only_for_http_202():
    response = parse_submission_response(202, {
        "submissionUUID": "A" * 26,
        "acceptedDocuments": [{"uuid": "B" * 26, "internalId": "INV-100"}],
        "rejectedDocuments": [],
    })
    assert response.submissionUUID == "A" * 26
    assert response.acceptedDocuments[0].internalId == "INV-100"

    with pytest.raises(ValueError, match="HTTP 202"):
        parse_submission_response(200, {"submissionUUID": "A" * 26})


def test_submission_response_rejects_duplicate_internal_ids():
    with pytest.raises(ValidationError, match="duplicate internal document IDs"):
        parse_submission_response(202, {
            "submissionUUID": "A" * 26,
            "acceptedDocuments": [{"uuid": "B" * 26, "internalId": "INV-100"}],
            "rejectedDocuments": [{
                "internalId": "INV-100",
                "error": {"code": "BadArgument", "message": "Invalid invoice"},
            }],
        })


def test_submission_status_distinguishes_processing_from_final_validity():
    response = parse_submission_status({
        "uuid": "A" * 26,
        "documentCount": 1,
        "overallStatus": "in progress",
        "documentSummary": [{
            "uuid": "B" * 26,
            "internalId": "INV-100",
            "status": "submitted",
        }],
    })
    assert response.overallStatus == "in progress"
    assert response.documentSummary[0].status == "submitted"

    valid = parse_submission_status({
        "uuid": "A" * 26,
        "documentCount": 1,
        "overallStatus": "valid",
        "documentSummary": [{
            "uuid": "B" * 26,
            "internalId": "INV-100",
            "status": "valid",
        }],
    })
    assert valid.overallStatus == "valid"


def test_submission_status_rejects_unknown_authority_state():
    with pytest.raises(ValidationError):
        parse_submission_status({
            "uuid": "A" * 26,
            "documentCount": 0,
            "overallStatus": "accepted",
            "documentSummary": [],
        })


def test_submission_contract_rejects_malformed_authority_identifiers():
    with pytest.raises(ValidationError):
        parse_submission_response(202, {
            "submissionUUID": "not-an-eta-id",
            "acceptedDocuments": [],
            "rejectedDocuments": [],
        })
