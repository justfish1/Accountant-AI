"""Typed, review-first invoice extraction contracts.

These models describe OCR/AI output only. They do not create accounting entries,
approve documents, or post transactions.
"""
from datetime import date
from decimal import Decimal
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator


class ExtractionEvidence(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    field_path: str = Field(min_length=1, max_length=120)
    excerpt: str = Field(min_length=1, max_length=1200)
    page_number: int | None = Field(default=None, ge=1)


class ExtractedInvoiceLine(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    description: str = Field(min_length=1, max_length=500)
    quantity: Decimal | None = Field(default=None, gt=0, max_digits=18, decimal_places=4)
    unit: str | None = Field(default=None, max_length=40)
    unit_price: Decimal | None = Field(default=None, ge=0, max_digits=18, decimal_places=4)
    net_amount: Decimal | None = Field(default=None, ge=0, max_digits=18, decimal_places=4)
    tax_rate_percent: Decimal | None = Field(default=None, ge=0, le=100, max_digits=7, decimal_places=4)
    tax_amount: Decimal | None = Field(default=None, ge=0, max_digits=18, decimal_places=4)
    confidence: Decimal = Field(ge=0, le=1, max_digits=4, decimal_places=3)


class InvoiceExtraction(BaseModel):
    """Normalized invoice facts awaiting a human reviewer."""

    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    document_language: Literal["ar", "en", "mixed", "unknown"] = "unknown"
    supplier_name: str | None = Field(default=None, max_length=250)
    supplier_tax_id: str | None = Field(default=None, max_length=80)
    invoice_number: str | None = Field(default=None, max_length=120)
    issue_date: date | None = None
    due_date: date | None = None
    currency: str | None = Field(default=None, pattern=r"^[A-Z]{3}$")
    subtotal: Decimal | None = Field(default=None, ge=0, max_digits=20, decimal_places=4)
    discount_total: Decimal | None = Field(default=None, ge=0, max_digits=20, decimal_places=4)
    tax_total: Decimal | None = Field(default=None, ge=0, max_digits=20, decimal_places=4)
    other_charges: Decimal | None = Field(default=None, ge=0, max_digits=20, decimal_places=4)
    withholding_tax: Decimal | None = Field(default=None, ge=0, max_digits=20, decimal_places=4)
    grand_total: Decimal | None = Field(default=None, ge=0, max_digits=20, decimal_places=4)
    lines: list[ExtractedInvoiceLine] = Field(default_factory=list, max_length=500)
    evidence: list[ExtractionEvidence] = Field(default_factory=list, max_length=1000)
    warnings: list[str] = Field(default_factory=list, max_length=100)
    confidence: Decimal = Field(ge=0, le=1, max_digits=4, decimal_places=3)
    status: Literal["needs_review"] = "needs_review"

    @field_validator("supplier_name", "supplier_tax_id", "invoice_number")
    @classmethod
    def reject_blank_optional_text(cls, value: str | None) -> str | None:
        if value is not None and not value.strip():
            raise ValueError("Extracted text values must not be blank")
        return value

    @model_validator(mode="after")
    def validate_dates_and_review_evidence(self):
        if self.issue_date and self.due_date and self.due_date < self.issue_date:
            raise ValueError("Due date cannot precede issue date")
        if any(not item.excerpt.strip() for item in self.evidence):
            raise ValueError("Evidence excerpts must not be blank")
        return self
