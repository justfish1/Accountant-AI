"""Deterministic accounting-period validation helpers."""

from dataclasses import dataclass
from datetime import date
from typing import Iterable


@dataclass(frozen=True)
class AccountingPeriod:
    period_id: str
    company_id: str
    name: str
    starts_on: date
    ends_on: date
    status: str = "open"


def validate_accounting_periods(periods: Iterable[AccountingPeriod]) -> None:
    """Reject invalid ranges, duplicate IDs, and overlapping periods per company."""
    items = tuple(periods)
    seen_ids: set[str] = set()
    by_company: dict[str, list[AccountingPeriod]] = {}

    for period in items:
        if not period.period_id.strip():
            raise ValueError("Period ID is required")
        if period.period_id in seen_ids:
            raise ValueError(f"Duplicate accounting period ID: {period.period_id}")
        seen_ids.add(period.period_id)
        if not period.company_id.strip():
            raise ValueError(f"Period {period.name}: company ID is required")
        if not period.name.strip():
            raise ValueError("Accounting period name is required")
        if period.ends_on < period.starts_on:
            raise ValueError(f"Period {period.name}: end date precedes start date")
        if period.status not in {"open", "closed"}:
            raise ValueError(f"Period {period.name}: unsupported status")
        by_company.setdefault(period.company_id, []).append(period)

    for company_periods in by_company.values():
        ordered = sorted(company_periods, key=lambda item: item.starts_on)
        furthest_ending: AccountingPeriod | None = None
        for current in ordered:
            if furthest_ending is not None and current.starts_on <= furthest_ending.ends_on:
                raise ValueError(
                    f"Accounting periods overlap: {furthest_ending.name} and {current.name}"
                )
            if furthest_ending is None or current.ends_on > furthest_ending.ends_on:
                furthest_ending = current
