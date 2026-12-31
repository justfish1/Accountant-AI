"""Explicit ERP-to-ETA master-data mapping.

No item, unit, party, activity, or tax classification is inferred. The caller
must supply taxpayer-approved mappings and a normalized accounting snapshot.
"""
from __future__ import annotations

from decimal import Decimal
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field

from app.integrations.eta.invoice_v1 import (
    EtaIssuer,
    EtaReceiver,
    EtaTaxableItem,
    EtaUnitValue,
    build_eta_invoice_v1_document,
)


class EtaMappingModel(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)


class EtaItemReference(EtaMappingModel):
    item_type: Literal["GS1", "EGS"]
    item_code: str = Field(min_length=1, max_length=100)
    unit_type: str = Field(min_length=1, max_length=10)


class EtaTaxReference(EtaMappingModel):
    tax_type: str = Field(min_length=1, max_length=10)
    sub_type: str = Field(min_length=1, max_length=10)


class EtaMasterDataMapping(EtaMappingModel):
    issuer: EtaIssuer
    taxpayer_activity_code: str = Field(min_length=1, max_length=20)
    receivers_by_partner_id: dict[str, EtaReceiver] = Field(min_length=1)
    items_by_item_id: dict[str, EtaItemReference] = Field(min_length=1)
    taxes_by_tax_code_id: dict[str, EtaTaxReference] = Field(default_factory=dict)


class EtaErpTaxLine(EtaMappingModel):
    tax_code_id: str = Field(min_length=1, max_length=100)
    amount: Decimal = Field(ge=0, max_digits=20, decimal_places=5)
    rate: Decimal = Field(ge=0, le=999, max_digits=8, decimal_places=2)


class EtaErpInvoiceLine(EtaMappingModel):
    item_id: str = Field(min_length=1, max_length=100)
    description: str = Field(min_length=1, max_length=1000)
    quantity: Decimal = Field(gt=0, max_digits=20, decimal_places=5)
    unit_value: EtaUnitValue
    sales_total: Decimal = Field(ge=0, max_digits=20, decimal_places=5)
    total: Decimal = Field(ge=0, max_digits=20, decimal_places=5)
    net_total: Decimal = Field(ge=0, max_digits=20, decimal_places=5)
    taxable_items: list[EtaErpTaxLine] = Field(default_factory=list, max_length=100)
    value_difference: Decimal | None = Field(default=None, max_digits=20, decimal_places=5)
    total_taxable_fees: Decimal | None = Field(default=None, ge=0, max_digits=20, decimal_places=5)
    items_discount: Decimal | None = Field(default=None, ge=0, max_digits=20, decimal_places=5)


class EtaErpInvoiceSnapshot(EtaMappingModel):
    partner_id: str = Field(min_length=1, max_length=100)
    date_time_issued: str = Field(min_length=1, max_length=80)
    internal_id: str = Field(min_length=1, max_length=80)
    invoice_lines: list[EtaErpInvoiceLine] = Field(min_length=1, max_length=1000)
    total_sales_amount: Decimal = Field(ge=0, max_digits=20, decimal_places=5)
    total_discount_amount: Decimal = Field(ge=0, max_digits=20, decimal_places=5)
    net_amount: Decimal = Field(ge=0, max_digits=20, decimal_places=5)
    total_amount: Decimal = Field(ge=0, max_digits=20, decimal_places=5)
    total_items_discount_amount: Decimal | None = Field(default=None, ge=0, max_digits=20, decimal_places=5)
    extra_discount_amount: Decimal | None = Field(default=None, ge=0, max_digits=20, decimal_places=5)


def build_eta_invoice_from_snapshot(
    snapshot: dict,
    mapping: EtaMasterDataMapping,
) -> dict:
    """Map a normalized ERP snapshot using only explicit approved ETA references.

    The resulting document is still unsigned and must be validated against the
    exact active ETA JSON Schema before any future transmission.
    """
    invoice = EtaErpInvoiceSnapshot.model_validate(snapshot)
    receiver = mapping.receivers_by_partner_id.get(invoice.partner_id)
    if receiver is None:
        raise ValueError(f"Missing approved ETA receiver mapping for partner_id={invoice.partner_id}")

    mapped_lines = []
    tax_totals: dict[str, Decimal] = {}
    for index, line in enumerate(invoice.invoice_lines):
        item = mapping.items_by_item_id.get(line.item_id)
        if item is None:
            raise ValueError(f"Missing approved ETA item mapping for invoice line {index + 1}: item_id={line.item_id}")

        mapped_taxes = []
        seen_types: set[str] = set()
        for tax in line.taxable_items:
            tax_ref = mapping.taxes_by_tax_code_id.get(tax.tax_code_id)
            if tax_ref is None:
                raise ValueError(
                    f"Missing approved ETA tax mapping for invoice line {index + 1}: tax_code_id={tax.tax_code_id}"
                )
            if tax_ref.tax_type in seen_types:
                raise ValueError(
                    f"ERP invoice line {index + 1} maps multiple tax codes to ETA taxType={tax_ref.tax_type}"
                )
            seen_types.add(tax_ref.tax_type)
            mapped_taxes.append({
                "taxType": tax_ref.tax_type,
                "subType": tax_ref.sub_type,
                "amount": tax.amount,
                "rate": tax.rate,
            })
            tax_totals[tax_ref.tax_type] = tax_totals.get(tax_ref.tax_type, Decimal("0")) + tax.amount

        mapped_lines.append({
            "description": line.description,
            "itemType": item.item_type,
            "itemCode": item.item_code,
            "unitType": item.unit_type,
            "quantity": line.quantity,
            "unitValue": line.unit_value.model_dump(mode="python"),
            "salesTotal": line.sales_total,
            "total": line.total,
            "netTotal": line.net_total,
            "valueDifference": line.value_difference,
            "totalTaxableFees": line.total_taxable_fees,
            "itemsDiscount": line.items_discount,
            "taxableItems": mapped_taxes,
        })

    source = {
        "issuer": mapping.issuer.model_dump(mode="python", exclude_none=True),
        "receiver": receiver.model_dump(mode="python", exclude_none=True),
        "dateTimeIssued": invoice.date_time_issued,
        "taxpayerActivityCode": mapping.taxpayer_activity_code,
        "internalId": invoice.internal_id,
        "invoiceLines": mapped_lines,
        "totalSalesAmount": invoice.total_sales_amount,
        "totalDiscountAmount": invoice.total_discount_amount,
        "netAmount": invoice.net_amount,
        "taxTotals": [
            {"taxType": tax_type, "amount": amount}
            for tax_type, amount in sorted(tax_totals.items())
        ],
        "totalAmount": invoice.total_amount,
        "totalItemsDiscountAmount": invoice.total_items_discount_amount,
        "extraDiscountAmount": invoice.extra_discount_amount,
    }
    return build_eta_invoice_v1_document(source)
