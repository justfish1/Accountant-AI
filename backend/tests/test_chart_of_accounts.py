import pytest

from app.domain.chart_of_accounts import AccountDefinition, validate_chart_of_accounts


def test_valid_hierarchical_chart_is_accepted() -> None:
    validate_chart_of_accounts(
        [
            AccountDefinition("1000", "1000", "Assets", "asset"),
            AccountDefinition("1100", "1100", "Current assets", "asset", "1000"),
            AccountDefinition("1110", "1110", "Cash", "asset", "1100"),
            AccountDefinition("4000", "4000", "Revenue", "revenue"),
        ]
    )


def test_duplicate_account_codes_are_rejected() -> None:
    with pytest.raises(ValueError, match="Duplicate account code"):
        validate_chart_of_accounts(
            [
                AccountDefinition("1", "100", "Cash", "asset"),
                AccountDefinition("2", "100", "Bank", "asset"),
            ]
        )


def test_missing_parent_is_rejected() -> None:
    with pytest.raises(ValueError, match="parent account does not exist"):
        validate_chart_of_accounts(
            [AccountDefinition("1", "110", "Cash", "asset", "missing")]
        )


def test_parent_type_must_match() -> None:
    with pytest.raises(ValueError, match="parent account type must match"):
        validate_chart_of_accounts(
            [
                AccountDefinition("1", "400", "Revenue", "revenue"),
                AccountDefinition("2", "410", "Sales", "expense", "1"),
            ]
        )


def test_parent_cycles_are_rejected() -> None:
    with pytest.raises(ValueError, match="parent cycle"):
        validate_chart_of_accounts(
            [
                AccountDefinition("1", "100", "A", "asset", "2"),
                AccountDefinition("2", "110", "B", "asset", "1"),
            ]
        )


def test_self_parent_is_rejected() -> None:
    with pytest.raises(ValueError, match="own parent"):
        validate_chart_of_accounts(
            [AccountDefinition("1", "100", "A", "asset", "1")]
        )


def test_unknown_account_type_is_rejected() -> None:
    with pytest.raises(ValueError, match="unsupported account type"):
        validate_chart_of_accounts(
            [AccountDefinition("1", "100", "Cash", "cash")]
        )
