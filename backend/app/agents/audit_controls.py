from collections import defaultdict
from decimal import Decimal, InvalidOperation
from typing import Any


def _normalized_amount(value: Any) -> str:
    try:
        amount = Decimal(str(value))
        normalized = amount.quantize(Decimal("0.0001"))
    except InvalidOperation as exc:
        raise ValueError("Ledger amount must be a valid decimal within supported precision") from exc
    if not amount.is_finite():
        raise ValueError("Ledger amount must be finite")
    if amount != normalized:
        raise ValueError("Ledger amount exceeds four-decimal accounting precision")
    return format(normalized, "f")


def _normalized_text(value: Any) -> str:
    return " ".join(str(value or "").casefold().split())


def detect_possible_duplicate_journals(rows: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Find exact same-day posted journal signatures; findings are review flags, not proof."""
    entries: dict[str, dict[str, Any]] = {}
    for row in rows:
        entry_id = str(row.get("journal_entry_id") or "")
        if not entry_id:
            raise ValueError("Ledger row is missing its journal entry identifier")
        entry = entries.setdefault(entry_id, {
            "id": entry_id,
            "entry_number": row.get("entry_number"),
            "entry_date": str(row.get("entry_date") or ""),
            "description": str(row.get("entry_description") or ""),
            "normalized_description": _normalized_text(row.get("entry_description")),
            "lines": [],
            "total_debit": Decimal("0"),
            "total_credit": Decimal("0"),
        })
        if entry["entry_date"] != str(row.get("entry_date") or ""):
            raise ValueError("Journal entry rows contain inconsistent dates")
        try:
            debit = Decimal(str(row.get("debit", "0")))
            credit = Decimal(str(row.get("credit", "0")))
        except InvalidOperation as exc:
            raise ValueError("Ledger amounts must be valid decimals") from exc
        if not debit.is_finite() or not credit.is_finite():
            raise ValueError("Ledger amounts must be finite")
        if debit < 0 or credit < 0 or (debit > 0 and credit > 0):
            raise ValueError("Ledger rows must contain nonnegative one-sided debit or credit amounts")
        account_id = str(row.get("account_id") or "")
        if not account_id:
            raise ValueError("Ledger row is missing its account identifier")
        entry["lines"].append((
            account_id,
            _normalized_text(row.get("line_description")),
            _normalized_amount(debit),
            _normalized_amount(credit),
        ))
        entry["total_debit"] += debit
        entry["total_credit"] += credit

    signatures: dict[tuple[Any, ...], list[dict[str, Any]]] = defaultdict(list)
    for entry in entries.values():
        if not entry["lines"]:
            continue
        if entry["total_debit"] != entry["total_credit"]:
            raise ValueError("Posted journal entry is not balanced")
        signature = (
            entry["entry_date"],
            entry["normalized_description"],
            tuple(sorted(entry["lines"])),
        )
        signatures[signature].append(entry)

    findings: list[dict[str, Any]] = []
    for matches in signatures.values():
        if len(matches) < 2:
            continue
        matches.sort(key=lambda item: (item["entry_number"] is None, item["entry_number"] or 0, item["id"]))
        first = matches[0]
        findings.append({
            "type": "possible_duplicate_journal",
            "severity": "medium",
            "entry_date": first["entry_date"],
            "description": first["description"],
            "entries": [{
                "id": entry["id"],
                "entry_number": entry["entry_number"],
                "line_count": len(entry["lines"]),
                "total_debit": format(entry["total_debit"], "f"),
            } for entry in matches],
            "explanation": "Exact same-date journal content appears more than once; review source documents before deciding whether this is a duplicate.",
        })

    findings.sort(key=lambda item: (item["entry_date"], item["description"]))
    return findings
