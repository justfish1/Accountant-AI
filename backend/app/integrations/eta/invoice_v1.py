"""Typed, non-signing contract for Egyptian ETA Invoice v1.0 documents.

This module validates explicitly supplied master-data mappings. It does not
invent issuer, receiver, product, unit, activity, or tax-code values and does
not sign, persist, or submit documents. Always validate against the active
authority-provided JSON Schema before any future transmission.
"""
from __future__ import annotations

from datetime import date, datetime, timezone
from decimal import Decimal
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from app.integrations.eta.schema_validation import validate_eta_document


class EtaStrictModel(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)


class EtaAddress(EtaStrictModel):
    country: str = Field(pattern=r"^[A-Z]{2}$")
    governate: str = Field(min_length=1, max_length=100)
    regionCity: str = Field(min_length=1, max_length=100)
    street: str = Field(min_length=1, max_length=200)
    buildingNumber: str = Field(min_length=1, max_length=50)
    branchId: str | None = Field(default=None, min_length=1, max_length=20)
    postalCode: str | None = Field(default=None, max_length=20)
    floor: str | None = Field(default=None, max_length=20)
    room: str | None = Field(default=None, max_length=20)
    landmark: str | None = Field(default=None, max_length=100)
    additionalInformation: str | None = Field(default=None, max_length=200)


class EtaIssuer(EtaStrictModel):
    type: Literal["B", "P", "F"]
    id: str = Field(min_length=1, max_length=30)
    name: str = Field(min_length=1, max_length=200)
    address: EtaAddress

    @model_validator(mode="after")
    def require_branch_for_egyptian_business(self):
        if self.type == "B" and not self.address.branchId:
            raise ValueError("ETA issuer business address requires the registered branchId")
        if self.type == "B" and self.address.country != "EG":
            raise ValueError("ETA business issuer country must be EG")
        return self


class EtaReceiver(EtaStrictModel):
    type: Literal["B", "P", "F"]
    id: str | None = Field(default=None, min_length=1, max_length=30)
    name: str | None = Field(default=None, min_length=1, max_length=200)
    address: EtaAddress | None = None

    @model_validator(mode="after")
    def validate_business_receiver(self):
        if self.type == "B":
            if not self.id or not self.name or self.address is None:
                raise ValueError("ETA business receiver requires id, name, and address")
            if self.address.country != "EG":
                raise ValueError("ETA business receiver country must be EG")
        if self.address is not None and self.address.branchId is not None:
            raise ValueError("ETA receiver address must not contain issuer branchId")
        return self


class EtaUnitValue(EtaStrictModel):
    currencySold: str = Field(pattern=r"^[A-Z]{3}$")
    amountEGP: Decimal = Field(gt=0, max_digits=20, decimal_places=5)
    amountSold: Decimal | None = Field(default=None, gt=0, max_digits=20, decimal_places=5)
    currencyExchangeRate: Decimal | None = Field(default=None, gt=0, max_digits=20, decimal_places=5)

    @model_validator(mode="after")
    def validate_currency_conversion(self):
        if self.currencySold == "EGP":
            if self.amountSold is not None or self.currencyExchangeRate is not None:
                raise ValueError("amountSold and currencyExchangeRate must be omitted for EGP")
        elif self.amountSold is None or self.currencyExchangeRate is None:
            raise ValueError("foreign-currency unit value requires amountSold and currencyExchangeRate")
        return self


class EtaTaxableItem(EtaStrictModel):
    taxType: str = Field(min_length=1, max_length=10)
    amount: Decimal = Field(ge=0, max_digits=20, decimal_places=5)
    subType: str = Field(min_length=1, max_length=10)
    rate: Decimal = Field(ge=0, le=999, max_digits=8, decimal_places=2)


class EtaDiscount(EtaStrictModel):
    rate: Decimal | None = Field(default=None, ge=0, le=100, max_digits=8, decimal_places=5)
    amount: Decimal | None = Field(default=None, ge=0, max_digits=20, decimal_places=5)


class EtaPayment(EtaStrictModel):
    bankName: str | None = Field(default=None, max_length=200)
    bankAddress: str | None = Field(default=None, max_length=500)
    bankAccountNo: str | None = Field(default=None, max_length=100)
    bankAccountIBAN: str | None = Field(default=None, max_length=34)
    swiftCode: str | None = Field(default=None, max_length=11)
    terms: str | None = Field(default=None, max_length=1000)


class EtaDelivery(EtaStrictModel):
    approach: str | None = Field(default=None, max_length=200)
    packaging: str | None = Field(default=None, max_length=200)
    dateValidity: datetime | None = None
    exportPort: str | None = Field(default=None, max_length=200)
    countryOfOrigin: str | None = Field(default=None, pattern=r"^[A-Z]{2}$")
    grossWeight: Decimal | None = Field(default=None, ge=0, max_digits=20, decimal_places=5)
    netWeight: Decimal | None = Field(default=None, ge=0, max_digits=20, decimal_places=5)
    terms: str | None = Field(default=None, max_length=1000)


class EtaInvoiceLine(EtaStrictModel):
    description: str = Field(min_length=1, max_length=1000)
    itemType: Literal["GS1", "EGS"]
    itemCode: str = Field(min_length=1, max_length=100)
    unitType: str = Field(min_length=1, max_length=10)
    quantity: Decimal = Field(gt=0, max_digits=20, decimal_places=5)
    unitValue: EtaUnitValue
    salesTotal: Decimal = Field(ge=0, max_digits=20, decimal_places=5)
    total: Decimal = Field(ge=0, max_digits=20, decimal_places=5)
    netTotal: Decimal = Field(ge=0, max_digits=20, decimal_places=5)
    valueDifference: Decimal | None = Field(default=None, max_digits=20, decimal_places=5)
    totalTaxableFees: Decimal | None = Field(default=None, ge=0, max_digits=20, decimal_places=5)
    itemsDiscount: Decimal | None = Field(default=None, ge=0, max_digits=20, decimal_places=5)
    discount: EtaDiscount | None = None
    taxableItems: list[EtaTaxableItem] = Field(default_factory=list, max_length=100)
    internalCode: str | None = Field(default=None, max_length=100)

    @model_validator(mode="after")
    def unique_tax_types_on_line(self):
        tax_types = [item.taxType for item in self.taxableItems]
        if len(tax_types) != len(set(tax_types)):
            raise ValueError("ETA taxableItems taxType must be unique within each invoice line")
        return self


class EtaTaxTotal(EtaStrictModel):
    taxType: str = Field(min_length=1, max_length=10)
    amount: Decimal = Field(ge=0, max_digits=20, decimal_places=5)


class EtaInvoiceV1Document(EtaStrictModel):
    """ETA Invoice v1.0 document body, before mandatory issuer signing."""

    issuer: EtaIssuer
    receiver: EtaReceiver
    documentType: Literal["i"] = "i"
    documentTypeVersion: Literal["1.0"] = "1.0"
    dateTimeIssued: datetime
    taxpayerActivityCode: str = Field(min_length=1, max_length=20)
    internalId: str = Field(min_length=1, max_length=80)
    purchaseOrderReference: str | None = Field(default=None, max_length=100)
    purchaseOrderDescription: str | None = Field(default=None, max_length=1000)
    salesOrderReference: str | None = Field(default=None, max_length=100)
    salesOrderDescription: str | None = Field(default=None, max_length=1000)
    proformaInvoiceNumber: str | None = Field(default=None, max_length=50)
    payment: EtaPayment | None = None
    delivery: EtaDelivery | None = None
    invoiceLines: list[EtaInvoiceLine] = Field(min_length=1, max_length=1000)
    totalSalesAmount: Decimal = Field(ge=0, max_digits=20, decimal_places=5)
    totalDiscountAmount: Decimal = Field(ge=0, max_digits=20, decimal_places=5)
    netAmount: Decimal = Field(ge=0, max_digits=20, decimal_places=5)
    taxTotals: list[EtaTaxTotal] = Field(default_factory=list, max_length=100)
    totalAmount: Decimal = Field(ge=0, max_digits=20, decimal_places=5)
    totalItemsDiscountAmount: Decimal | None = Field(default=None, ge=0, max_digits=20, decimal_places=5)
    extraDiscountAmount: Decimal | None = Field(default=None, ge=0, max_digits=20, decimal_places=5)
    serviceDeliveryDate: date | None = None

    @field_validator("dateTimeIssued")
    @classmethod
    def require_utc_issue_datetime(cls, value: datetime) -> datetime:
        if value.tzinfo is None or value.utcoffset() != timezone.utc.utcoffset(value):
            raise ValueError("ETA dateTimeIssued must be timezone-aware UTC")
        if value > datetime.now(timezone.utc):
            raise ValueError("ETA dateTimeIssued cannot be in the future")
        return value

    @model_validator(mode="after")
    def validate_issuer_receiver_identity(self):
        if self.receiver.id is not None and self.issuer.id == self.receiver.id:
            raise ValueError("ETA issuer and receiver identifiers cannot be identical")
        tax_types = [item.taxType for item in self.taxTotals]
        if len(tax_types) != len(set(tax_types)):
            raise ValueError("ETA taxTotals taxType must be unique within the invoice")
        return self

    @model_validator(mode="after")
    def validate_document_totals(self):
        zero = Decimal("0")
        tolerance = Decimal("0.5")

        def matches(actual: Decimal, expected: Decimal) -> bool:
            # ETA's published main-calculation rules allow a +/- 0.5 tolerance.
            return abs(actual - expected) <= tolerance

        line_sales = sum((line.salesTotal for line in self.invoiceLines), zero)
        line_discounts = sum(
            (line.discount.amount for line in self.invoiceLines if line.discount and line.discount.amount is not None),
            zero,
        )
        line_net = sum((line.netTotal for line in self.invoiceLines), zero)
        item_discounts = sum(
            (line.itemsDiscount or zero for line in self.invoiceLines), zero
        )
        line_total = sum((line.total for line in self.invoiceLines), zero)
        extra_discount = self.extraDiscountAmount or zero

        if not matches(self.totalSalesAmount, line_sales):
            raise ValueError("totalSalesAmount must equal the sum of invoice line salesTotal within ETA tolerance")
        if not matches(self.totalDiscountAmount, line_discounts):
            raise ValueError("totalDiscountAmount must equal the sum of invoice line discount amounts within ETA tolerance")
        if not matches(self.netAmount, line_net):
            raise ValueError("netAmount must equal the sum of invoice line netTotal within ETA tolerance")
        if self.totalItemsDiscountAmount is not None and not matches(self.totalItemsDiscountAmount, item_discounts):
            raise ValueError("totalItemsDiscountAmount must equal the sum of invoice line itemsDiscount within ETA tolerance")
        if not matches(self.totalAmount, line_total - extra_discount):
            raise ValueError("totalAmount must equal the sum of invoice line total minus extraDiscountAmount within ETA tolerance")

        for line in self.invoiceLines:
            expected_sales = line.quantity * line.unitValue.amountEGP
            if not matches(line.salesTotal, expected_sales):
                raise ValueError("invoice line salesTotal must equal quantity multiplied by unitValue.amountEGP within ETA tolerance")

            discount_amount = (
                line.discount.amount
                if line.discount is not None and line.discount.amount is not None
                else zero
            )
            if discount_amount - line.salesTotal > tolerance:
                raise ValueError("invoice line discount amount cannot exceed salesTotal")
            if line.discount is not None and line.discount.rate is not None and line.discount.rate > 0:
                expected_discount = line.salesTotal * line.discount.rate / Decimal("100")
                if not matches(discount_amount, expected_discount):
                    raise ValueError("invoice line discount amount must match its percentage rate within ETA tolerance")
            if not matches(line.netTotal, line.salesTotal - discount_amount):
                raise ValueError("invoice line netTotal must equal salesTotal minus discount amount within ETA tolerance")

            tax_by_type = {item.taxType: item for item in line.taxableItems}
            taxable_fee_types = {f"T{number}" for number in range(5, 13)}
            non_taxable_fee_types = {f"T{number}" for number in range(13, 21)}
            taxable_fees = sum(
                (item.amount for item in line.taxableItems if item.taxType in taxable_fee_types),
                zero,
            )
            if line.totalTaxableFees is not None and not matches(line.totalTaxableFees, taxable_fees):
                raise ValueError("invoice line totalTaxableFees must equal the sum of T5-T12 taxable fee amounts within ETA tolerance")

            for fee_type in taxable_fee_types | non_taxable_fee_types:
                fee = tax_by_type.get(fee_type)
                if fee is not None and fee.rate != 0:
                    expected_fee = line.netTotal * fee.rate / Decimal("100")
                    if not matches(fee.amount, expected_fee):
                        raise ValueError(f"{fee_type} fee amount must equal its rate multiplied by invoice line netTotal within ETA tolerance")

            for fixed_type in ("T3", "T6"):
                fixed_tax = tax_by_type.get(fixed_type)
                if fixed_tax is not None and fixed_tax.rate != 0:
                    raise ValueError(f"{fixed_type} fixed-amount tax rate must be zero")

            vat = tax_by_type.get("T1")
            if vat is not None:
                table_percentage_amount = (
                    tax_by_type["T2"].amount if "T2" in tax_by_type else zero
                )
                table_fixed_amount = (
                    tax_by_type["T3"].amount if "T3" in tax_by_type else zero
                )
                vat_base = (
                    line.netTotal
                    + taxable_fees
                    + (line.valueDifference or zero)
                    + table_percentage_amount
                    + table_fixed_amount
                )
                expected_vat = vat_base * vat.rate / Decimal("100")
                if not matches(vat.amount, expected_vat):
                    raise ValueError("T1 VAT amount must match the ETA VAT base calculation within ETA tolerance")

            withholding = tax_by_type.get("T4")
            if withholding is not None:
                expected_withholding = (
                    (line.netTotal - (line.itemsDiscount or zero))
                    * withholding.rate
                    / Decimal("100")
                )
                if not matches(withholding.amount, expected_withholding):
                    raise ValueError("T4 withholding amount must equal its rate multiplied by netTotal minus itemsDiscount within ETA tolerance")

            table_percentage = tax_by_type.get("T2")
            if table_percentage is not None:
                fixed_table_tax = tax_by_type.get("T3")
                value_difference = line.valueDifference or zero
                table_base = line.netTotal + taxable_fees + value_difference
                if fixed_table_tax is not None:
                    table_base += fixed_table_tax.amount
                expected_table_tax = table_base * table_percentage.rate / Decimal("100")
                if not matches(table_percentage.amount, expected_table_tax):
                    raise ValueError("T2 table-tax amount must match the ETA percentage-tax base within ETA tolerance")

            withholding_amount = withholding.amount if withholding is not None else zero
            expected_line_total = (
                line.netTotal
                + sum(
                    (item.amount for item in line.taxableItems if item.taxType != "T4"),
                    zero,
                )
                - (line.itemsDiscount or zero)
                - withholding_amount
            )
            if not matches(line.total, expected_line_total):
                raise ValueError("invoice line total must equal netTotal plus non-withholding tax items minus itemsDiscount and withholding within ETA tolerance")

        expected_tax_totals: dict[str, Decimal] = {}
        for line in self.invoiceLines:
            for taxable_item in line.taxableItems:
                expected_tax_totals[taxable_item.taxType] = (
                    expected_tax_totals.get(taxable_item.taxType, zero) + taxable_item.amount
                )
        supplied_tax_totals = {item.taxType: item.amount for item in self.taxTotals}
        if set(supplied_tax_totals) != set(expected_tax_totals) or any(
            not matches(supplied_tax_totals[tax_type], expected_tax_totals[tax_type])
            for tax_type in expected_tax_totals
        ):
            raise ValueError("taxTotals must equal taxableItems amounts grouped by taxType within ETA tolerance")
        return self



def build_eta_invoice_v1_document(source: dict) -> dict:
    """Validate a fully mapped source object and return ETA field names.

    This intentionally accepts no ERP invoice directly: callers must supply
    verified ETA master-data codes and monetary calculations first.
    """
    document = EtaInvoiceV1Document.model_validate(source)
    return document.model_dump(mode="python", by_alias=True, exclude_none=True)



class EtaInvoiceSchemaValidationError(ValueError):
    """Raised when a typed ETA invoice fails the authority-provided JSON Schema."""

    def __init__(self, errors: list[dict]):
        self.errors = errors
        super().__init__(f"ETA invoice does not match the active document schema ({len(errors)} errors)")


def build_and_validate_eta_invoice_v1_document(source: dict, encoded_schema: str) -> dict:
    """Build a typed invoice and validate it against the active ETA JSON Schema.

    The schema must be fetched from the ETA document-type version endpoint and
    persisted/selected by the caller. No network calls occur in this function.
    """
    document = build_eta_invoice_v1_document(source)
    errors = validate_eta_document(document, encoded_schema)
    if errors:
        raise EtaInvoiceSchemaValidationError(errors)
    return document
