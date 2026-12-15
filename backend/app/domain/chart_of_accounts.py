"""Deterministic chart-of-accounts validation rules."""

from dataclasses import dataclass
from typing import Iterable


ACCOUNT_TYPES = frozenset({"asset", "liability", "equity", "revenue", "expense"})


@dataclass(frozen=True)
class AccountDefinition:
    account_id: str
    code: str
    name: str
    account_type: str
    parent_account_id: str | None = None
    is_active: bool = True


def validate_chart_of_accounts(accounts: Iterable[AccountDefinition]) -> None:
    """Validate identifiers, codes, parent references, and hierarchy cycles."""
    items = tuple(accounts)
    by_id: dict[str, AccountDefinition] = {}
    codes: set[str] = set()

    for account in items:
        account_id = account.account_id.strip()
        code = account.code.strip()
        name = account.name.strip()
        if not account_id:
            raise ValueError("Account ID is required")
        if account_id in by_id:
            raise ValueError(f"Duplicate account ID: {account_id}")
        if not code:
            raise ValueError("Account code is required")
        if code in codes:
            raise ValueError(f"Duplicate account code: {code}")
        if not name:
            raise ValueError(f"Account {code}: name is required")
        if account.account_type not in ACCOUNT_TYPES:
            raise ValueError(f"Account {code}: unsupported account type")
        by_id[account_id] = account
        codes.add(code)

    for account in items:
        parent_id = account.parent_account_id
        if parent_id is None:
            continue
        if parent_id == account.account_id:
            raise ValueError(f"Account {account.code}: cannot be its own parent")
        parent = by_id.get(parent_id)
        if parent is None:
            raise ValueError(f"Account {account.code}: parent account does not exist")
        if parent.account_type != account.account_type:
            raise ValueError(f"Account {account.code}: parent account type must match")

    # Walk each parent chain. A repeated node indicates a hierarchy cycle.
    for account in items:
        visited: set[str] = set()
        current: AccountDefinition | None = account
        while current is not None and current.parent_account_id is not None:
            if current.account_id in visited:
                raise ValueError("Chart of accounts contains a parent cycle")
            visited.add(current.account_id)
            current = by_id.get(current.parent_account_id)
