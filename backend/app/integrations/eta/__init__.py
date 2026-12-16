"""Egyptian Tax Authority eInvoicing API contracts."""

from app.integrations.eta.schema_validation import validate_eta_document

from app.integrations.eta.contracts import (
    EtaDocumentStatus,
    EtaSubmissionAccepted,
    EtaSubmissionStatus,
    EtaSubmissionStatusResponse,
    parse_submission_response,
    parse_submission_status,
)

__all__ = [
    "EtaDocumentStatus",
    "EtaSubmissionAccepted",
    "EtaSubmissionStatus",
    "EtaSubmissionStatusResponse",
    "parse_submission_response",
    "parse_submission_status",
    "validate_eta_document",
]
