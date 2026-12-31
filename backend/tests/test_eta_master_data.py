from datetime import datetime, timezone
from decimal import Decimal

import pytest

from app.integrations.eta.invoice_v1 import EtaAddress, EtaIssuer, EtaReceiver
from app.integrations.eta.master_data import (
    EtaItemReference,
    EtaMasterDataMapping,
    EtaTaxReference,
    build_eta_invoice_from_snapshot,
)


def mapping():
    return EtaMasterDataMapping(
        issuer=EtaIssuer(
            type="B", id="123456789", name="Issuer LLC",
            address=EtaAddress(
                country="EG", governate="Cairo", regionCity="Nasr City",
                street="Test Street", buildingNumber="10", branchId="0",
            ),
        ),
        taxpayer_activity_code="6201",
        receivers_by_partner_id={
            "partner-1": EtaReceiver(
                type="B", id="987654321", name="Customer LLC",
                address=EtaAddress(
                    country="EG", governate="Giza", regionCity="Dokki",
                    street="Other Street", buildingNumber="5",
                ),
            )
        },
        items_by_item_id={
            "item-1": EtaItemReference(item_type="EGS", item_code="EG-ITEM-1", unit_type="EA")
        },
        taxes_by_tax_code_id={
            "tax-1": EtaTaxReference(tax_type="T1", sub_type="V001")
        },
    )


def snapshot():
    return {
        "partner_id": "partner-1",
        "date_time_issued": datetime(2026, 12, 1, 10, tzinfo=timezone.utc).isoformat(),
        "internal_id": "INV-001",
        "invoice_lines": [{
            "item_id": "item-1", "description": "Consulting",
            "quantity": "1", "unit_value": {"currencySold": "EGP", "amountEGP": "100"},
            "sales_total": "100", "total": "114", "net_total": "100",
            "taxable_items": [{"tax_code_id": "tax-1", "amount": "14", "rate": "14"}],
        }],
        "total_sales_amount": "100", "total_discount_amount": "0",
        "net_amount": "100", "total_amount": "114",
    }


def test_maps_only_explicit_approved_party_item_and_tax_codes():
    document = build_eta_invoice_from_snapshot(snapshot(), mapping())
    assert document["issuer"]["id"] == "123456789"
    assert document["receiver"]["id"] == "987654321"
    assert document["invoiceLines"][0]["itemType"] == "EGS"
    assert document["invoiceLines"][0]["itemCode"] == "EG-ITEM-1"
    assert document["invoiceLines"][0]["unitType"] == "EA"
    assert document["invoiceLines"][0]["taxableItems"][0]["taxType"] == "T1"
    assert document["invoiceLines"][0]["taxableItems"][0]["subType"] == "V001"
    assert document["taxTotals"] == [{"taxType": "T1", "amount": Decimal("14")}]


def test_missing_receiver_mapping_is_rejected():
    source = snapshot()
    source["partner_id"] = "unmapped-partner"
    with pytest.raises(ValueError, match="Missing approved ETA receiver mapping"):
        build_eta_invoice_from_snapshot(source, mapping())


def test_missing_item_mapping_is_rejected():
    source = snapshot()
    source["invoice_lines"][0]["item_id"] = "unmapped-item"
    with pytest.raises(ValueError, match="Missing approved ETA item mapping"):
        build_eta_invoice_from_snapshot(source, mapping())


def test_missing_tax_mapping_is_rejected():
    source = snapshot()
    source["invoice_lines"][0]["taxable_items"][0]["tax_code_id"] = "unmapped-tax"
    with pytest.raises(ValueError, match="Missing approved ETA tax mapping"):
        build_eta_invoice_from_snapshot(source, mapping())


def test_multiple_internal_codes_cannot_collapse_to_same_eta_tax_type():
    source = snapshot()
    source["invoice_lines"][0]["taxable_items"].append({
        "tax_code_id": "tax-2", "amount": "1", "rate": "1"
    })
    config = mapping()
    config.taxes_by_tax_code_id["tax-2"] = EtaTaxReference(tax_type="T1", sub_type="V002")
    with pytest.raises(ValueError, match="multiple tax codes to ETA taxType"):
        build_eta_invoice_from_snapshot(source, config)


def test_invoice_snapshot_rejects_unexpected_fields():
    source = snapshot()
    source["untrusted_override"] = True
    with pytest.raises(Exception):
        build_eta_invoice_from_snapshot(source, mapping())
