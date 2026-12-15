from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def test_balanced_entry_validates_without_posting() -> None:
    response = client.post(
        "/v1/journal-entries/validate",
        json={
            "currency": "EGP",
            "decimal_places": 2,
            "lines": [
                {"account_id": "1000", "debit": "125.00"},
                {"account_id": "4000", "credit": "125.00"},
            ],
        },
    )
    assert response.status_code == 200
    assert response.json() == {
        "valid": True,
        "status": "validated_not_posted",
        "currency": "EGP",
        "total_debit": "125.00",
        "total_credit": "125.00",
        "line_count": 2,
    }


def test_unbalanced_entry_is_rejected() -> None:
    response = client.post(
        "/v1/journal-entries/validate",
        json={
            "lines": [
                {"account_id": "1000", "debit": "125.00"},
                {"account_id": "4000", "credit": "120.00"},
            ],
        },
    )
    assert response.status_code == 422
    assert response.json()["detail"] == "Journal entry is not balanced"


def test_extra_fields_are_rejected() -> None:
    response = client.post(
        "/v1/journal-entries/validate",
        json={
            "lines": [
                {"account_id": "1000", "debit": "1.00", "status": "posted"},
                {"account_id": "4000", "credit": "1.00"},
            ],
        },
    )
    assert response.status_code == 422


def test_currency_precision_is_enforced_by_request() -> None:
    response = client.post(
        "/v1/journal-entries/validate",
        json={
            "lines": [
                {"account_id": "1000", "debit": "1.001"},
                {"account_id": "4000", "credit": "1.001"},
            ],
        },
    )
    assert response.status_code == 422
