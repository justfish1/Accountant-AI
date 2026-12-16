from datetime import datetime, timezone
from decimal import Decimal

import pytest
from pydantic import ValidationError

from app.integrations.eta.invoice_v1 import build_eta_invoice_v1_document


def source_document():
    return {
        "issuer": {
            "type": "B", "id": "issuer-001", "name": "Example Issuer",
            "address": {
                "branchId": "0001", "country": "EG", "governate": "Giza",
                "regionCity": "Dokki", "street": "Test Street", "buildingNumber": "10",
            },
        },
        "receiver": {
            "type": "B", "id": "receiver-002", "name": "Example Receiver",
            "address": {
                "country": "EG", "governate": "Cairo", "regionCity": "Nasr City",
                "street": "Second Street", "buildingNumber": "20",
            },
        },
        "documentType": "i",
        "documentTypeVersion": "1.0",
        "dateTimeIssued": datetime(2026, 1, 1, 10, 0, tzinfo=timezone.utc),
        "taxpayerActivityCode": "verified-activity-code",
        "internalId": "ERP-INV-1001",
        "invoiceLines": [{
            "description": "Mapped item",
            "itemType": "EGS",
            "itemCode": "verified-item-code",
            "unitType": "EA",
            "quantity": Decimal("2.00000"),
            "unitValue": {"currencySold": "EGP", "amountEGP": Decimal("50.00000")},
            "salesTotal": Decimal("100.00000"),
            "total": Decimal("114.00000"),
            "netTotal": Decimal("100.00000"),
            "taxableItems": [{
                "taxType": "T1", "amount": Decimal("14.00000"),
                "subType": "V001", "rate": Decimal("14.00"),
            }],
        }],
        "totalSalesAmount": Decimal("100.00000"),
        "totalDiscountAmount": Decimal("0.00000"),
        "netAmount": Decimal("100.00000"),
        "taxTotals": [{"taxType": "T1", "amount": Decimal("14.00000")}],
        "totalAmount": Decimal("114.00000"),
    }


def test_builds_eta_camel_case_document_without_none_fields():
    result = build_eta_invoice_v1_document(source_document())
    assert result["documentType"] == "i"
    assert result["invoiceLines"][0]["unitValue"]["amountEGP"] == Decimal("50.00000")
    assert "signatures" not in result
    assert "amountSold" not in result["invoiceLines"][0]["unitValue"]


def test_business_issuer_requires_registered_branch_code():
    source = source_document()
    source["issuer"]["address"].pop("branchId")
    with pytest.raises(ValidationError, match="branchId"):
        build_eta_invoice_v1_document(source)


def test_foreign_currency_requires_exchange_data():
    source = source_document()
    source["invoiceLines"][0]["unitValue"] = {
        "currencySold": "USD", "amountEGP": "50.00000"
    }
    with pytest.raises(ValidationError, match="foreign-currency"):
        build_eta_invoice_v1_document(source)


def test_rejects_future_or_naive_issue_datetime():
    source = source_document()
    source["dateTimeIssued"] = datetime(2999, 1, 1, tzinfo=timezone.utc)
    with pytest.raises(ValidationError, match="future"):
        build_eta_invoice_v1_document(source)
    source["dateTimeIssued"] = datetime(2026, 1, 1, 10, 0)
    with pytest.raises(ValidationError, match="UTC"):
        build_eta_invoice_v1_document(source)


def test_rejects_unknown_fields_instead_of_silently_sending_them():
    source = source_document()
    source["issuer"]["registrationNumber"] = "wrong-field"
    with pytest.raises(ValidationError, match="Extra inputs are not permitted"):
        build_eta_invoice_v1_document(source)


def test_receiver_address_rejects_issuer_branch_code():
    source = source_document()
    source["receiver"]["address"]["branchId"] = "0002"
    with pytest.raises(ValidationError, match="receiver address"):
        build_eta_invoice_v1_document(source)
