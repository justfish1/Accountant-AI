"""Typed, non-signing contract for Egyptian ETA Invoice v1.0 documents.

This module validates explicitly supplied master-data mappings. It does not
invent issuer, receiver, product, unit, activity, or tax-code values and does
not sign, persist, or submit documents. Always validate against the active
authority-provided JSON Schema before any future transmission.
"""
from __future__ import annotations

from datetime import datetime, timezone
from decimal import Decimal
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator


Amount5 = AnnotatedDecimal = Decimal


class EtaStrictModel(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)


class EtaAddress(EtaStrictModel):
    country: str = Field(min_length=2, max_length=2)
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
    taxableItems: list[EtaTaxableItem] = Field(default_factory=list, max_length=100)
    internalCode: str | None = Field(default=None, max_length=100)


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
    invoiceLines: list[EtaInvoiceLine] = Field(min_length=1, max_length=1000)
    totalSalesAmount: Decimal = Field(ge=0, max_digits=20, decimal_places=5)
    totalDiscountAmount: Decimal = Field(ge=0, max_digits=20, decimal_places=5)
    netAmount: Decimal = Field(ge=0, max_digits=20, decimal_places=5)
    taxTotals: list[EtaTaxTotal] = Field(default_factory=list, max_length=100)
    totalAmount: Decimal = Field(ge=0, max_digits=20, decimal_places=5)
    totalItemsDiscountAmount: Decimal | None = Field(default=None, ge=0, max_digits=20, decimal_places=5)
    extraDiscountAmount: Decimal | None = Field(default=None, ge=0, max_digits=20, decimal_places=5)
    serviceDeliveryDate: datetime | None = None

    @field_validator("dateTimeIssued")
    @classmethod
    def require_utc_issue_datetime(cls, value: datetime) -> datetime:
        if value.tzinfo is None or value.utcoffset() != timezone.utc.utcoffset(value):
            raise ValueError("ETA dateTimeIssued must be timezone-aware UTC")
        if value > datetime.now(timezone.utc):
            raise ValueError("ETA dateTimeIssued cannot be in the future")
        return value

    @field_validator("serviceDeliveryDate")
    @classmethod
    def require_aware_service_datetime(cls, value: datetime | None) -> datetime | None:
        if value is not None and value.tzinfo is None:
            raise ValueError("serviceDeliveryDate must include a timezone")
        return value

    @model_validator(mode="after")
    def validate_issuer_receiver_identity(self):
        if self.issuer.id == self.receiver.id:
            raise ValueError("ETA issuer and receiver identifiers cannot be identical")
        return self


def build_eta_invoice_v1_document(source: dict) -> dict:
    """Validate a fully mapped source object and return ETA field names.

    This intentionally accepts no ERP invoice directly: callers must supply
    verified ETA master-data codes and monetary calculations first.
    """
    document = EtaInvoiceV1Document.model_validate(source)
    return document.model_dump(mode="json", by_alias=True, exclude_none=True)
