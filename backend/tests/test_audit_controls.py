import pytest

from app.agents.audit_controls import detect_possible_duplicate_journals


def ledger_rows():
    return [
        {"journal_entry_id": "entry-a", "entry_number": 1, "entry_date": "2026-01-15",
         "entry_description": " Cash sale ", "line_number": 1, "account_id": "cash",
         "line_description": "Receipt", "debit": "100", "credit": "0"},
        {"journal_entry_id": "entry-a", "entry_number": 1, "entry_date": "2026-01-15",
         "entry_description": " Cash sale ", "line_number": 2, "account_id": "sales",
         "line_description": "Sale", "debit": "0", "credit": "100"},
        {"journal_entry_id": "entry-b", "entry_number": 2, "entry_date": "2026-01-15",
         "entry_description": "cash   sale", "line_number": 1, "account_id": "cash",
         "line_description": "Receipt", "debit": "100.0000", "credit": "0"},
        {"journal_entry_id": "entry-b", "entry_number": 2, "entry_date": "2026-01-15",
         "entry_description": "cash   sale", "line_number": 2, "account_id": "sales",
         "line_description": "Sale", "debit": "0", "credit": "100.0000"},
    ]


def test_detects_exact_duplicate_posted_journals():
    findings = detect_possible_duplicate_journals(ledger_rows())
    assert len(findings) == 1
    assert findings[0]["type"] == "possible_duplicate_journal"
    assert [entry["id"] for entry in findings[0]["entries"]] == ["entry-a", "entry-b"]
    assert findings[0]["entries"][0]["total_debit"] == "100"


def test_does_not_flag_different_dates_or_amounts():
    rows = ledger_rows()
    rows[2]["entry_date"] = "2026-01-16"
    rows[3]["entry_date"] = "2026-01-16"
    assert detect_possible_duplicate_journals(rows) == []
    rows = ledger_rows()
    rows[2]["debit"] = "101"
    assert detect_possible_duplicate_journals(rows) == []


def test_line_order_does_not_change_duplicate_signature():
    rows = ledger_rows()
    rows[2], rows[3] = rows[3], rows[2]
    findings = detect_possible_duplicate_journals(rows)
    assert len(findings) == 1


def test_rejects_missing_entry_identifiers_and_non_finite_amounts():
    with pytest.raises(ValueError):
        detect_possible_duplicate_journals([{"debit": "10", "credit": "0"}])
    rows = ledger_rows()
    rows[0]["debit"] = "NaN"
    with pytest.raises(ValueError):
        detect_possible_duplicate_journals(rows)


def test_empty_ledger_returns_no_findings():
    assert detect_possible_duplicate_journals([]) == []
