"""Egyptian Tax Authority eInvoicing API contracts."""

from app.integrations.eta.schema_validation import validate_eta_document
from app.integrations.eta.master_data import (
    EtaItemReference,
    EtaMasterDataMapping,
    EtaTaxReference,
    build_eta_invoice_from_snapshot,
)
from app.integrations.eta.invoice_v1 import (
    EtaInvoiceSchemaValidationError,
    EtaInvoiceV1Document,
    build_and_validate_eta_invoice_v1_document,
    build_eta_invoice_v1_document,
)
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
    "EtaInvoiceSchemaValidationError",
    "EtaInvoiceV1Document",
    "EtaItemReference",
    "EtaMasterDataMapping",
    "EtaTaxReference",
    "EtaSubmissionAccepted",
    "EtaSubmissionStatus",
    "EtaSubmissionStatusResponse",
    "build_and_validate_eta_invoice_v1_document",
    "build_eta_invoice_v1_document",
    "build_eta_invoice_from_snapshot",
    "parse_submission_response",
    "parse_submission_status",
    "validate_eta_document",
]
