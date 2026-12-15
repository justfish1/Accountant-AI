from datetime import date

import pytest

from app.domain.accounting_periods import AccountingPeriod, validate_accounting_periods


def period(period_id: str, company_id: str, name: str, start: str, end: str):
    return AccountingPeriod(
        period_id, company_id, name, date.fromisoformat(start), date.fromisoformat(end)
    )


def test_non_overlapping_periods_are_accepted() -> None:
    validate_accounting_periods(
        [
            period("p1", "c1", "FY 2026 H1", "2026-01-01", "2026-06-30"),
            period("p2", "c1", "FY 2026 H2", "2026-07-01", "2026-12-31"),
            period("p3", "c2", "FY 2026", "2026-01-01", "2026-12-31"),
        ]
    )


def test_overlapping_periods_for_same_company_are_rejected() -> None:
    with pytest.raises(ValueError, match="overlap"):
        validate_accounting_periods(
            [
                period("p1", "c1", "January", "2026-01-01", "2026-01-31"),
                period("p2", "c1", "January special", "2026-01-15", "2026-02-15"),
            ]
        )


def test_adjacent_periods_are_accepted() -> None:
    validate_accounting_periods(
        [
            period("p1", "c1", "January", "2026-01-01", "2026-01-31"),
            period("p2", "c1", "February", "2026-02-01", "2026-02-28"),
        ]
    )


def test_end_before_start_is_rejected() -> None:
    with pytest.raises(ValueError, match="end date precedes"):
        validate_accounting_periods(
            [period("p1", "c1", "Invalid", "2026-02-01", "2026-01-31")]
        )


def test_duplicate_period_ids_are_rejected() -> None:
    with pytest.raises(ValueError, match="Duplicate accounting period ID"):
        validate_accounting_periods(
            [
                period("p1", "c1", "January", "2026-01-01", "2026-01-31"),
                period("p1", "c1", "February", "2026-02-01", "2026-02-28"),
            ]
        )



def test_nested_overlap_is_not_missed() -> None:
    with pytest.raises(ValueError, match="overlap"):
        validate_accounting_periods(
            [
                period("p1", "c1", "Long", "2026-01-01", "2026-12-31"),
                period("p2", "c1", "Short", "2026-02-01", "2026-02-28"),
                period("p3", "c1", "Later", "2026-03-01", "2026-03-31"),
            ]
        )
