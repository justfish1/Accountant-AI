from datetime import date
from decimal import Decimal

import pytest
from pydantic import ValidationError

from app.documents.extraction import InvoiceExtraction


def test_invoice_extraction_is_review_only_and_preserves_evidence():
    invoice = InvoiceExtraction(
        document_language="ar",
        supplier_name="شركة تجريبية",
        invoice_number="INV-100",
        issue_date=date(2026, 12, 1),
        currency="EGP",
        subtotal=Decimal("100.00"),
        tax_total=Decimal("14.00"),
        grand_total=Decimal("114.00"),
        confidence=Decimal("0.920"),
        evidence=[
            {
                "field_path": "invoice_number",
                "excerpt": "رقم الفاتورة: INV-100",
                "page_number": 1,
            }
        ],
    )

    assert invoice.status == "needs_review"
    assert invoice.evidence[0].excerpt == "رقم الفاتورة: INV-100"
    assert invoice.grand_total == Decimal("114.00")


def test_invoice_rejects_invalid_currency():
    with pytest.raises(ValidationError):
        InvoiceExtraction(currency="EGP1", confidence=Decimal("0.8"))


def test_invoice_rejects_due_date_before_issue_date():
    with pytest.raises(ValidationError):
        InvoiceExtraction(
            issue_date=date(2026, 12, 10),
            due_date=date(2026, 12, 1),
            confidence=Decimal("0.8"),
        )


def test_invoice_rejects_confidence_outside_unit_interval():
    with pytest.raises(ValidationError):
        InvoiceExtraction(confidence=Decimal("1.1"))


def test_invoice_rejects_unknown_fields():
    with pytest.raises(ValidationError):
        InvoiceExtraction(confidence=Decimal("0.8"), auto_post=True)
