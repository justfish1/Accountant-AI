import hashlib
from decimal import Decimal

import pytest

from app.documents.extraction import InvoiceExtraction
from app.documents.pipeline import (
    InvoiceExtractionNotConfigured,
    InvoiceExtractionRejected,
    extract_invoice_for_review,
)


PDF = b"%PDF-1.7\nexample invoice bytes"


class FakeProvider:
    def __init__(self):
        self.calls = 0

    def extract_invoice(self, content: bytes, media_type: str) -> InvoiceExtraction:
        self.calls += 1
        assert content == PDF
        assert media_type == "application/pdf"
        return InvoiceExtraction(
            invoice_number="INV-1",
            currency="EGP",
            grand_total=Decimal("114.00"),
            confidence=Decimal("0.95"),
            evidence=[{
                "field_path": "invoice_number",
                "excerpt": "Invoice no: INV-1",
                "page_number": 1,
            }],
        )


def _extract(**overrides):
    values = {
        "content": PDF,
        "declared_media_type": "application/pdf",
        "expected_sha256": hashlib.sha256(PDF).hexdigest(),
        "document_status": "uploaded",
        "document_category": "invoice",
        "provider": FakeProvider(),
    }
    values.update(overrides)
    return extract_invoice_for_review(**values)


def test_verified_invoice_is_extracted_as_review_only():
    result = _extract()
    assert result.status == "needs_review"
    assert result.invoice_number == "INV-1"
    assert result.evidence[0].page_number == 1


def test_unverified_document_is_rejected_before_provider_call():
    provider = FakeProvider()
    with pytest.raises(InvoiceExtractionRejected):
        _extract(document_status="pending_upload", provider=provider)
    assert provider.calls == 0


def test_non_invoice_document_is_rejected():
    with pytest.raises(InvoiceExtractionRejected):
        _extract(document_category="bank_statement")


def test_digest_mismatch_is_rejected_before_provider_call():
    provider = FakeProvider()
    with pytest.raises(InvoiceExtractionRejected):
        _extract(expected_sha256="0" * 64, provider=provider)
    assert provider.calls == 0


def test_missing_provider_is_explicitly_not_configured():
    with pytest.raises(InvoiceExtractionNotConfigured):
        _extract(provider=None)
