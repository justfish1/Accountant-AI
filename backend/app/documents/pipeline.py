"""Safe orchestration for invoice extraction after the existing upload verifier.

The provider is deliberately injected: this module does not pretend OCR is
configured. Extracted values remain review-only and are never posted here.
"""
from __future__ import annotations

import hashlib
import hmac
from typing import Protocol

from app.documents.extraction import InvoiceExtraction
from app.documents.verification import verify_document_bytes


class InvoiceExtractionProvider(Protocol):
    """Adapter implemented by a real OCR/vision provider."""

    def extract_invoice(
        self, content: bytes, media_type: str
    ) -> InvoiceExtraction:
        """Return normalized invoice fields with evidence and confidence."""


class InvoiceExtractionNotConfigured(RuntimeError):
    """Raised when no OCR/vision provider has been configured."""


class InvoiceExtractionRejected(ValueError):
    """Raised when a document is not eligible for extraction."""


def extract_invoice_for_review(
    *,
    content: bytes,
    declared_media_type: str,
    expected_sha256: str,
    document_status: str,
    document_category: str,
    provider: InvoiceExtractionProvider | None,
) -> InvoiceExtraction:
    """Verify the uploaded source, then request a review-only extraction.

    The caller must load the document through the existing tenant-authorized
    document access path. This function independently verifies bytes, status,
    category, and the digest recorded by the trusted upload verifier.
    """
    if document_status != "uploaded":
        raise InvoiceExtractionRejected("Only verified uploaded documents can be extracted")
    if document_category != "invoice":
        raise InvoiceExtractionRejected("Only invoice documents can use invoice extraction")
    if not expected_sha256 or len(expected_sha256) != 64:
        raise InvoiceExtractionRejected("A verified SHA-256 digest is required")
    if provider is None:
        raise InvoiceExtractionNotConfigured("No invoice OCR/vision provider is configured")

    verify_document_bytes(content, declared_media_type)
    actual_sha256 = hashlib.sha256(content).hexdigest()
    if not hmac.compare_digest(actual_sha256, expected_sha256.lower()):
        raise InvoiceExtractionRejected("Document digest does not match verified upload metadata")

    result = provider.extract_invoice(content, declared_media_type)
    if not isinstance(result, InvoiceExtraction):
        raise InvoiceExtractionRejected("Extraction provider returned an invalid contract")
    if result.status != "needs_review":
        raise InvoiceExtractionRejected("Extraction result must remain pending human review")
    return result
