from decimal import Decimal

import pytest

from app.domain.journal import JournalLine, validate_journal_lines


def test_balanced_entry_is_accepted() -> None:
    totals = validate_journal_lines(
        [
            JournalLine("cash", debit=Decimal("100.00")),
            JournalLine("sales", credit=Decimal("100.00")),
        ]
    )
    assert totals == (Decimal("100.00"), Decimal("100.00"))


def test_unbalanced_entry_is_rejected() -> None:
    with pytest.raises(ValueError, match="not balanced"):
        validate_journal_lines(
            [
                JournalLine("cash", debit=Decimal("100.00")),
                JournalLine("sales", credit=Decimal("99.00")),
            ]
        )


def test_line_cannot_have_both_sides() -> None:
    with pytest.raises(ValueError, match="either debit or credit"):
        validate_journal_lines(
            [
                JournalLine("cash", debit=Decimal("1.00"), credit=Decimal("1.00")),
                JournalLine("sales", credit=Decimal("2.00")),
            ]
        )


def test_currency_precision_is_enforced() -> None:
    with pytest.raises(ValueError, match="currency precision"):
        validate_journal_lines(
            [
                JournalLine("cash", debit=Decimal("1.001")),
                JournalLine("sales", credit=Decimal("1.001")),
            ]
        )


def test_negative_and_zero_lines_are_rejected() -> None:
    with pytest.raises(ValueError, match="cannot be negative"):
        validate_journal_lines(
            [
                JournalLine("cash", debit=Decimal("-1.00")),
                JournalLine("sales", credit=Decimal("1.00")),
            ]
        )
    with pytest.raises(ValueError, match="either debit or credit"):
        validate_journal_lines(
            [
                JournalLine("cash"),
                JournalLine("sales", credit=Decimal("1.00")),
            ]
        )


def test_entry_requires_two_lines() -> None:
    with pytest.raises(ValueError, match="at least two"):
        validate_journal_lines([JournalLine("cash", debit=Decimal("1.00"))])
