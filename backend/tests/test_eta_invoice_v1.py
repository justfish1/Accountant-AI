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
        "taxpayerActivityCode": "9478",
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


def test_business_receiver_requires_registered_identity_and_address():
    source = source_document()
    source["receiver"]["address"] = None
    with pytest.raises(ValidationError, match="business receiver"):
        build_eta_invoice_v1_document(source)


def test_tax_type_must_be_unique_per_invoice_line():
    source = source_document()
    source["invoiceLines"][0]["taxableItems"].append({
        "taxType": "T1", "amount": Decimal("1.00000"),
        "subType": "V002", "rate": Decimal("1.00"),
    })
    with pytest.raises(ValidationError, match="unique within each invoice line"):
        build_eta_invoice_v1_document(source)


def test_tax_total_types_must_be_unique():
    source = source_document()
    source["taxTotals"].append({"taxType": "T1", "amount": Decimal("1.00000")})
    with pytest.raises(ValidationError, match="unique within the invoice"):
        build_eta_invoice_v1_document(source)


def test_optional_invoice_payment_delivery_and_discount_fields_are_supported():
    source = source_document()
    source["payment"] = {"bankName": "Example Bank", "terms": "Due on receipt"}
    source["delivery"] = {"countryOfOrigin": "EG", "grossWeight": Decimal("2.00000")}
    source["purchaseOrderReference"] = "PO-100"
    source["invoiceLines"][0]["discount"] = {
        "rate": Decimal("5.00"), "amount": Decimal("5.00000")
    }
    source["invoiceLines"][0]["netTotal"] = Decimal("95.00000")
    source["invoiceLines"][0]["taxableItems"][0]["amount"] = Decimal("13.30000")
    source["invoiceLines"][0]["total"] = Decimal("108.30000")
    source["totalDiscountAmount"] = Decimal("5.00000")
    source["netAmount"] = Decimal("95.00000")
    source["taxTotals"][0]["amount"] = Decimal("13.30000")
    source["totalAmount"] = Decimal("108.30000")
    result = build_eta_invoice_v1_document(source)
    assert result["payment"]["bankName"] == "Example Bank"
    assert result["delivery"]["countryOfOrigin"] == "EG"
    assert result["invoiceLines"][0]["discount"]["rate"] == Decimal("5.00")


def test_builder_can_validate_against_authority_schema_without_network_calls():
    import base64
    import json

    from app.integrations.eta.invoice_v1 import build_and_validate_eta_invoice_v1_document

    schema = {
        "type": "object",
        "required": ["documentType", "invoiceLines", "totalAmount"],
        "properties": {
            "documentType": {"const": "i"},
            "invoiceLines": {"type": "array", "minItems": 1},
            "totalAmount": {"type": "number"},
        },
        "additionalProperties": True,
    }
    encoded = base64.b64encode(json.dumps(schema).encode()).decode()
    result = build_and_validate_eta_invoice_v1_document(source_document(), encoded)
    assert result["totalAmount"] == Decimal("114.00000")


def test_builder_exposes_authority_schema_errors():
    import base64
    import json

    from app.integrations.eta.invoice_v1 import (
        EtaInvoiceSchemaValidationError,
        build_and_validate_eta_invoice_v1_document,
    )

    schema = {"type": "object", "required": ["nonexistentField"]}
    encoded = base64.b64encode(json.dumps(schema).encode()).decode()
    with pytest.raises(EtaInvoiceSchemaValidationError) as exc:
        build_and_validate_eta_invoice_v1_document(source_document(), encoded)
    assert exc.value.errors[0]["keyword"] == "required"


def test_rejects_inconsistent_invoice_level_totals():
    from pydantic import ValidationError

    cases = [
        ("totalSalesAmount", Decimal("99.00000"), "totalSalesAmount"),
        ("totalDiscountAmount", Decimal("1.00000"), "totalDiscountAmount"),
        ("netAmount", Decimal("99.00000"), "netAmount"),
        ("totalAmount", Decimal("115.00000"), "totalAmount"),
        ("taxTotals", [{"taxType": "T1", "amount": Decimal("13.00000")}], "taxTotals"),
    ]
    for field, value, message in cases:
        source = source_document()
        source[field] = value
        with pytest.raises(ValidationError, match=message):
            build_eta_invoice_v1_document(source)


def test_rejects_inconsistent_line_discount_and_net_total():
    source = source_document()
    source["invoiceLines"][0]["discount"] = {
        "rate": Decimal("5.00"), "amount": Decimal("5.00000")
    }
    source["invoiceLines"][0]["netTotal"] = Decimal("96.00000")
    source["totalDiscountAmount"] = Decimal("5.00000")
    source["netAmount"] = Decimal("96.00000")
    source["totalAmount"] = Decimal("114.00000")
    with pytest.raises(ValidationError, match="netTotal"):
        build_eta_invoice_v1_document(source)


def test_validates_document_discount_and_item_discount_aggregates():
    source = source_document()
    source["invoiceLines"][0]["discount"] = {
        "rate": Decimal("5.00"), "amount": Decimal("5.00000")
    }
    source["invoiceLines"][0]["salesTotal"] = Decimal("100.00000")
    source["invoiceLines"][0]["netTotal"] = Decimal("95.00000")
    source["invoiceLines"][0]["itemsDiscount"] = Decimal("2.00000")
    source["invoiceLines"][0]["taxableItems"][0]["amount"] = Decimal("13.30000")
    source["invoiceLines"][0]["total"] = Decimal("106.30000")
    source["totalDiscountAmount"] = Decimal("5.00000")
    source["netAmount"] = Decimal("95.00000")
    source["taxTotals"][0]["amount"] = Decimal("13.30000")
    source["totalItemsDiscountAmount"] = Decimal("2.00000")
    source["totalAmount"] = Decimal("106.30000")
    result = build_eta_invoice_v1_document(source)
    assert result["totalItemsDiscountAmount"] == Decimal("2.00000")


def test_eta_rounding_tolerance_accepts_small_monetary_differences():
    source = source_document()
    line = source["invoiceLines"][0]
    line["salesTotal"] = Decimal("100.20000")
    line["discount"] = {"rate": Decimal("5.00"), "amount": Decimal("5.01000")}
    line["netTotal"] = Decimal("95.19000")
    line["taxableItems"][0]["amount"] = Decimal("13.32660")
    line["total"] = Decimal("108.51660")
    source["taxTotals"][0]["amount"] = Decimal("13.32660")
    source["totalSalesAmount"] = Decimal("100.20000")
    source["totalDiscountAmount"] = Decimal("5.01000")
    source["netAmount"] = Decimal("95.19000")
    source["totalAmount"] = Decimal("108.51660")
    result = build_eta_invoice_v1_document(source)
    assert result["totalAmount"] == Decimal("108.51660")


def test_eta_sales_total_must_match_quantity_times_egp_unit_value():
    source = source_document()
    source["invoiceLines"][0]["salesTotal"] = Decimal("101.00000")
    source["totalSalesAmount"] = Decimal("101.00000")
    source["netAmount"] = Decimal("101.00000")
    source["invoiceLines"][0]["netTotal"] = Decimal("101.00000")
    source["invoiceLines"][0]["total"] = Decimal("115.00000")
    source["totalAmount"] = Decimal("115.00000")
    with pytest.raises(ValidationError, match="salesTotal must equal quantity"):
        build_eta_invoice_v1_document(source)


def test_eta_discount_percentage_must_match_discount_amount():
    source = source_document()
    source["invoiceLines"][0]["discount"] = {
        "rate": Decimal("10.00"), "amount": Decimal("5.00000")
    }
    source["totalDiscountAmount"] = Decimal("5.00000")
    source["invoiceLines"][0]["netTotal"] = Decimal("95.00000")
    source["netAmount"] = Decimal("95.00000")
    source["invoiceLines"][0]["total"] = Decimal("109.00000")
    source["totalAmount"] = Decimal("109.00000")
    with pytest.raises(ValidationError, match="discount amount must match"):
        build_eta_invoice_v1_document(source)



def test_eta_taxable_fee_amount_and_total_taxable_fees_are_reconciled():
    source = source_document()
    line = source["invoiceLines"][0]
    line["taxableItems"].append({
        "taxType": "T5", "amount": Decimal("2.00000"),
        "subType": "FEE", "rate": Decimal("2.00"),
    })
    line["totalTaxableFees"] = Decimal("2.00000")
    line["total"] = Decimal("116.00000")
    source["taxTotals"].append({"taxType": "T5", "amount": Decimal("2.00000")})
    source["totalAmount"] = Decimal("116.00000")
    assert build_eta_invoice_v1_document(source)["invoiceLines"][0]["total"] == Decimal("116.00000")


def test_eta_non_taxable_fee_and_withholding_are_reconciled():
    source = source_document()
    line = source["invoiceLines"][0]
    line["taxableItems"].extend([
        {"taxType": "T13", "amount": Decimal("3.00000"), "subType": "FEE", "rate": Decimal("3.00")},
        {"taxType": "T4", "amount": Decimal("1.00000"), "subType": "W001", "rate": Decimal("1.00")},
    ])
    line["total"] = Decimal("116.00000")
    source["taxTotals"].extend([
        {"taxType": "T13", "amount": Decimal("3.00000")},
        {"taxType": "T4", "amount": Decimal("1.00000")},
    ])
    source["totalAmount"] = Decimal("116.00000")
    assert build_eta_invoice_v1_document(source)["totalAmount"] == Decimal("116.00000")


def test_eta_table_percentage_tax_uses_published_base_equation():
    source = source_document()
    line = source["invoiceLines"][0]
    line["valueDifference"] = Decimal("1.00000")
    line["taxableItems"].extend([
        {"taxType": "T5", "amount": Decimal("2.00000"), "subType": "FEE", "rate": Decimal("2.00")},
        {"taxType": "T3", "amount": Decimal("3.00000"), "subType": "FIXED", "rate": Decimal("0.00")},
        {"taxType": "T2", "amount": Decimal("10.60000"), "subType": "TABLE", "rate": Decimal("10.00")},
    ])
    line["totalTaxableFees"] = Decimal("2.00000")
    line["taxableItems"][0]["amount"] = Decimal("16.32400")
    line["total"] = Decimal("131.92400")
    source["taxTotals"][0]["amount"] = Decimal("16.32400")
    source["taxTotals"].extend([
        {"taxType": "T5", "amount": Decimal("2.00000")},
        {"taxType": "T3", "amount": Decimal("3.00000")},
        {"taxType": "T2", "amount": Decimal("10.60000")},
    ])
    source["totalAmount"] = Decimal("131.92400")
    assert build_eta_invoice_v1_document(source)["totalAmount"] == Decimal("131.92400")


def test_eta_fixed_amount_tax_rejects_nonzero_rate():
    source = source_document()
    source["invoiceLines"][0]["taxableItems"].append({
        "taxType": "T3", "amount": Decimal("3.00000"),
        "subType": "FIXED", "rate": Decimal("1.00"),
    })
    source["invoiceLines"][0]["total"] = Decimal("117.00000")
    source["taxTotals"].append({"taxType": "T3", "amount": Decimal("3.00000")})
    source["totalAmount"] = Decimal("117.00000")
    with pytest.raises(ValidationError, match="fixed-amount tax rate must be zero"):
        build_eta_invoice_v1_document(source)


def test_eta_line_total_must_reconcile_to_tax_items_and_discounts():
    source = source_document()
    source["invoiceLines"][0]["total"] = Decimal("113.00000")
    source["totalAmount"] = Decimal("113.00000")
    with pytest.raises(ValidationError, match="invoice line total"):
        build_eta_invoice_v1_document(source)



def test_eta_vat_uses_net_total_taxable_fees_value_difference_and_table_tax():
    source = source_document()
    line = source["invoiceLines"][0]
    # Existing T1 fixture is 14% of netTotal (100.00).
    line["valueDifference"] = Decimal("1.00000")
    line["taxableItems"].extend([
        {"taxType": "T5", "amount": Decimal("2.00000"), "subType": "FEE", "rate": Decimal("2.00")},
        {"taxType": "T3", "amount": Decimal("3.00000"), "subType": "FIXED", "rate": Decimal("0.00")},
        {"taxType": "T2", "amount": Decimal("10.60000"), "subType": "TABLE", "rate": Decimal("10.00")},
    ])
    # VAT base = 100 + 2 + 1 + 3 + 10.6 = 116.6; 14% = 16.324.
    vat = next(item for item in line["taxableItems"] if item["taxType"] == "T1")
    vat["amount"] = Decimal("16.32400")
    line["totalTaxableFees"] = Decimal("2.00000")
    line["total"] = Decimal("131.92400")
    source["taxTotals"] = [
        {"taxType": "T1", "amount": Decimal("16.32400")},
        {"taxType": "T5", "amount": Decimal("2.00000")},
        {"taxType": "T3", "amount": Decimal("3.00000")},
        {"taxType": "T2", "amount": Decimal("10.60000")},
    ]
    source["totalAmount"] = Decimal("131.92400")
    assert build_eta_invoice_v1_document(source)["invoiceLines"][0]["total"] == Decimal("131.92400")


def test_eta_vat_rejects_amount_outside_published_base_formula():
    source = source_document()
    line = source["invoiceLines"][0]
    line["taxableItems"][0]["amount"] = Decimal("13.00000")
    line["total"] = Decimal("113.00000")
    source["taxTotals"][0]["amount"] = Decimal("13.00000")
    source["totalAmount"] = Decimal("113.00000")
    with pytest.raises(ValidationError, match="T1 VAT amount"):
        build_eta_invoice_v1_document(source)
