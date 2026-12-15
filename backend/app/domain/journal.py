"""Deterministic validation helpers for proposed journal entry lines."""

from dataclasses import dataclass
from decimal import Decimal, InvalidOperation
from typing import Iterable


@dataclass(frozen=True)
class JournalLine:
    account_id: str
    debit: Decimal = Decimal("0")
    credit: Decimal = Decimal("0")


def validate_journal_lines(
    lines: Iterable[JournalLine],
    *,
    decimal_places: int = 2,
) -> tuple[Decimal, Decimal]:
    """Validate line shape and balanced totals; this function never persists or posts."""
    if decimal_places < 0 or decimal_places > 4:
        raise ValueError("decimal_places must be between 0 and 4")

    materialized = tuple(lines)
    if len(materialized) < 2:
        raise ValueError("A journal entry must contain at least two lines")

    quantum = Decimal(1).scaleb(-decimal_places)
    total_debit = Decimal("0")
    total_credit = Decimal("0")

    for index, line in enumerate(materialized, start=1):
        if not line.account_id.strip():
            raise ValueError(f"Line {index}: account_id is required")
        try:
            # Convert via str so a JSON/Python float does not import its binary
            # representation into Decimal arithmetic.
            debit = Decimal(str(line.debit))
            credit = Decimal(str(line.credit))
        except (InvalidOperation, TypeError, ValueError) as exc:
            raise ValueError(f"Line {index}: invalid amount") from exc

        if not debit.is_finite() or not credit.is_finite():
            raise ValueError(f"Line {index}: amounts must be finite")
        if debit < 0 or credit < 0:
            raise ValueError(f"Line {index}: amounts cannot be negative")
        if (debit > 0 and credit > 0) or (debit == 0 and credit == 0):
            raise ValueError(f"Line {index}: set either debit or credit, not both")
        if debit != debit.quantize(quantum) or credit != credit.quantize(quantum):
            raise ValueError(f"Line {index}: amount exceeds currency precision")

        total_debit += debit
        total_credit += credit

    if total_debit != total_credit:
        raise ValueError("Journal entry is not balanced")

    return total_debit, total_credit
