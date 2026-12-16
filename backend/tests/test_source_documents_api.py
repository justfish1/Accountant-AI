from types import SimpleNamespace

from fastapi.testclient import TestClient

from app.main import app, get_current_user

client = TestClient(app)
COMPANY_ID = "00000000-0000-0000-0000-000000000001"


def setup_user(monkeypatch):
    app.dependency_overrides[get_current_user] = lambda: {
        "id": "verified-user-id",
        "access_token": "verified-access-token",
    }
    monkeypatch.setattr(
        "app.main.get_settings",
        lambda: SimpleNamespace(
            supabase_url="https://example.supabase.co",
            supabase_publishable_key="sb_publishable_test",
        ),
    )


def teardown_user():
    app.dependency_overrides.clear()


def test_create_document_metadata_calls_tenant_checked_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(
            status_code=201,
            json=lambda: [{
                "id": "document-1",
                "company_id": COMPANY_ID,
                "original_filename": "invoice.pdf",
                "status": "pending_upload",
            }],
        )

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    monkeypatch.setattr(
        "app.main.httpx.get",
        lambda url, **kwargs: SimpleNamespace(
            status_code=200,
            json=lambda: [{
                "storage_bucket": "accounting-documents",
                "storage_path": "org/company/document/original",
            }],
        ),
    )
    try:
        response = client.post(
            "/v1/source-documents/metadata",
            json={
                "company_id": COMPANY_ID,
                "original_filename": "C:\\fakepath\\invoice.pdf",
                "declared_media_type": "application/pdf",
                "byte_size": 2048,
                "category": "invoice",
            },
        )
    finally:
        teardown_user()

    assert response.status_code == 201
    assert response.json()["file_uploaded"] is False
    assert response.json()["document"]["status"] == "pending_upload"
    assert response.json()["storage_bucket"] == "accounting-documents"
    assert response.json()["storage_path"] == "org/company/document/original"
    assert captured["url"].endswith("/rest/v1/rpc/create_source_document")
    assert captured["json"] == {
        "p_company_id": COMPANY_ID,
        "p_original_filename": "invoice.pdf",
        "p_declared_media_type": "application/pdf",
        "p_byte_size": 2048,
        "p_category": "invoice",
    }
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"
    assert "service_role" not in captured["headers"]["apikey"]


def test_create_document_metadata_maps_permission_denial(monkeypatch):
    setup_user(monkeypatch)
    monkeypatch.setattr(
        "app.main.httpx.post",
        lambda *args, **kwargs: SimpleNamespace(status_code=403),
    )
    try:
        response = client.post(
            "/v1/source-documents/metadata",
            json={
                "company_id": COMPANY_ID,
                "original_filename": "invoice.pdf",
                "declared_media_type": "application/pdf",
                "byte_size": 1024,
            },
        )
    finally:
        teardown_user()
    assert response.status_code == 403


def test_list_documents_uses_company_filter_and_user_token(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_get(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, json=lambda: [
            {"id": "document-1", "status": "pending_upload"}
        ])

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get(f"/v1/companies/{COMPANY_ID}/source-documents?limit=25")
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["source_documents"][0]["id"] == "document-1"
    assert captured["url"].endswith("/rest/v1/source_documents")
    assert captured["params"]["company_id"] == f"eq.{COMPANY_ID}"
    assert "uploaded_by" in captured["params"]["select"]
    assert "storage_bucket" in captured["params"]["select"]
    assert "storage_path" in captured["params"]["select"]
    assert captured["params"]["limit"] == "25"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"


def test_document_metadata_endpoints_require_authentication():
    app.dependency_overrides.clear()
    create_response = client.post(
        "/v1/source-documents/metadata",
        json={
            "company_id": COMPANY_ID,
            "original_filename": "invoice.pdf",
            "declared_media_type": "application/pdf",
            "byte_size": 1024,
        },
    )
    list_response = client.get(f"/v1/companies/{COMPANY_ID}/source-documents")
    assert create_response.status_code == 401
    assert list_response.status_code == 401


def test_document_metadata_rejects_unsupported_file_type_before_rpc(monkeypatch):
    setup_user(monkeypatch)
    called = False

    def fake_post(*args, **kwargs):
        nonlocal called
        called = True
        return SimpleNamespace(status_code=201, json=lambda: [])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/source-documents/metadata",
            json={
                "company_id": COMPANY_ID,
                "original_filename": "script.exe",
                "declared_media_type": "application/pdf",
                "byte_size": 1024,
            },
        )
    finally:
        teardown_user()
    assert response.status_code == 422
    assert called is False


def test_list_invoice_extractions_uses_user_token_and_requires_review(monkeypatch):
    setup_user(monkeypatch)
    calls = []

    def fake_get(url, **kwargs):
        calls.append((url, kwargs))
        if url.endswith("/source_document_extractions"):
            return SimpleNamespace(
                status_code=200,
                json=lambda: [{
                    "id": "extraction-1",
                    "source_document_id": "30000000-0000-4000-8000-000000000001",
                    "attempt_number": 1,
                    "confidence": "0.950",
                    "extraction_payload": {"status": "needs_review", "invoice_number": "INV-1"},
                }],
            )
        return SimpleNamespace(
            status_code=200,
            json=lambda: [{
                "id": "review-1",
                "extraction_id": "extraction-1",
                "outcome": "accepted",
                "review_number": 1,
                "reviewer_notes": None,
            }],
        )

    monkeypatch.setattr("app.main.httpx.get", fake_get)
    try:
        response = client.get(
            "/v1/source-documents/30000000-0000-4000-8000-000000000001/invoice-extractions"
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["human_review_required"] is True
    assert response.json()["invoice_extractions"][0]["extraction_payload"]["status"] == "needs_review"
    assert response.json()["invoice_reviews"][0]["outcome"] == "accepted"
    assert len(calls) == 2
    extraction_url, extraction_kwargs = calls[0]
    review_url, review_kwargs = calls[1]
    assert extraction_url.endswith("/rest/v1/source_document_extractions")
    assert extraction_kwargs["params"]["source_document_id"] == "eq.30000000-0000-4000-8000-000000000001"
    assert review_url.endswith("/rest/v1/source_document_extraction_reviews")
    assert review_kwargs["params"]["source_document_id"] == "eq.30000000-0000-4000-8000-000000000001"
    assert extraction_kwargs["headers"]["Authorization"] == "Bearer verified-access-token"
    assert review_kwargs["headers"]["Authorization"] == "Bearer verified-access-token"
    assert "service_role" not in extraction_kwargs["headers"]["apikey"]
    assert "service_role" not in review_kwargs["headers"]["apikey"]


def test_list_invoice_extractions_requires_authentication():
    app.dependency_overrides.clear()
    response = client.get(
        "/v1/source-documents/30000000-0000-4000-8000-000000000001/invoice-extractions"
    )
    assert response.status_code == 401


def test_list_invoice_extractions_maps_database_failure(monkeypatch):
    setup_user(monkeypatch)
    monkeypatch.setattr(
        "app.main.httpx.get",
        lambda *args, **kwargs: SimpleNamespace(status_code=500),
    )
    try:
        response = client.get(
            "/v1/source-documents/30000000-0000-4000-8000-000000000001/invoice-extractions"
        )
    finally:
        teardown_user()
    assert response.status_code == 502


def test_submit_invoice_extraction_review_uses_user_scoped_rpc(monkeypatch):
    setup_user(monkeypatch)
    captured = {}

    def fake_post(url, **kwargs):
        captured["url"] = url
        captured.update(kwargs)
        return SimpleNamespace(
            status_code=200,
            json=lambda: [{
                "id": "review-1",
                "outcome": "corrected",
                "review_number": 1,
                "reviewer_user_id": "verified-user-id",
            }],
        )

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/source-documents/30000000-0000-4000-8000-000000000071/"
            "invoice-extractions/40000000-0000-4000-8000-000000000071/reviews",
            json={
                "outcome": "corrected",
                "reviewed_payload": {"status": "needs_review", "confidence": 0.95, "invoice_number": "INV-CORRECTED", "review_metadata": {"method": "human_correction", "corrected_fields": ["invoice_number"]}},
                "reviewer_notes": "Checked against the original invoice",
            },
        )
    finally:
        teardown_user()

    assert response.status_code == 200
    assert response.json()["immutable"] is True
    assert response.json()["journal_posted"] is False
    assert captured["url"].endswith("/rest/v1/rpc/submit_invoice_extraction_review")
    assert captured["json"]["p_source_document_id"] == "30000000-0000-4000-8000-000000000071"
    assert captured["json"]["p_extraction_id"] == "40000000-0000-4000-8000-000000000071"
    assert captured["json"]["p_outcome"] == "corrected"
    assert captured["headers"]["Authorization"] == "Bearer verified-access-token"
    assert "service_role" not in captured["headers"]["apikey"]


def test_submit_invoice_extraction_review_maps_role_denial(monkeypatch):
    setup_user(monkeypatch)
    monkeypatch.setattr(
        "app.main.httpx.post",
        lambda *args, **kwargs: SimpleNamespace(status_code=403),
    )
    try:
        response = client.post(
            "/v1/source-documents/30000000-0000-4000-8000-000000000071/"
            "invoice-extractions/40000000-0000-4000-8000-000000000071/reviews",
            json={"outcome": "accepted", "reviewed_payload": {"status": "needs_review", "confidence": 0.95}},
        )
    finally:
        teardown_user()
    assert response.status_code == 403


def test_submit_invoice_extraction_review_rejects_posting_status_before_database(monkeypatch):
    setup_user(monkeypatch)
    called = False

    def fake_post(*args, **kwargs):
        nonlocal called
        called = True
        return SimpleNamespace(status_code=200, json=lambda: [])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/source-documents/30000000-0000-4000-8000-000000000071/"
            "invoice-extractions/40000000-0000-4000-8000-000000000071/reviews",
            json={
                "outcome": "corrected",
                "reviewed_payload": {"status": "posted", "confidence": 0.95},
            },
        )
    finally:
        teardown_user()
    assert response.status_code == 422
    assert called is False


def test_submit_invoice_extraction_review_rejects_invalid_corrected_invoice(monkeypatch):
    setup_user(monkeypatch)
    called = False

    def fake_post(*args, **kwargs):
        nonlocal called
        called = True
        return SimpleNamespace(status_code=200, json=lambda: [])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/source-documents/30000000-0000-4000-8000-000000000071/"
            "invoice-extractions/40000000-0000-4000-8000-000000000071/reviews",
            json={
                "outcome": "corrected",
                "reviewed_payload": {
                    "status": "needs_review",
                    "confidence": 0.95,
                    "currency": "EGP1",
                    "review_metadata": {
                        "method": "human_correction",
                        "corrected_fields": ["currency"],
                    },
                },
            },
        )
    finally:
        teardown_user()
    assert response.status_code == 422
    assert called is False


def test_submit_invoice_extraction_review_requires_authentication():
    app.dependency_overrides.clear()
    response = client.post(
        "/v1/source-documents/30000000-0000-4000-8000-000000000071/"
        "invoice-extractions/40000000-0000-4000-8000-000000000071/reviews",
        json={"outcome": "accepted", "reviewed_payload": {"status": "needs_review"}},
    )
    assert response.status_code == 401


def test_submit_corrected_invoice_review_requires_meaningful_notes(monkeypatch):
    setup_user(monkeypatch)
    called = False

    def fake_post(*args, **kwargs):
        nonlocal called
        called = True
        return SimpleNamespace(status_code=200, json=lambda: [{"id": "review-1"}])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/source-documents/30000000-0000-4000-8000-000000000071/"
            "invoice-extractions/40000000-0000-4000-8000-000000000071/reviews",
            json={
                "outcome": "corrected",
                "reviewed_payload": {"status": "needs_review", "confidence": 0.9},
                "reviewer_notes": "no",
            },
        )
    finally:
        teardown_user()
    assert response.status_code == 422
    assert called is False


def test_submit_corrected_invoice_review_requires_exact_field_provenance(monkeypatch):
    setup_user(monkeypatch)
    called = False

    def fake_post(*args, **kwargs):
        nonlocal called
        called = True
        return SimpleNamespace(status_code=200, json=lambda: [{"id": "review-1"}])

    monkeypatch.setattr("app.main.httpx.post", fake_post)
    try:
        response = client.post(
            "/v1/source-documents/30000000-0000-4000-8000-000000000071/"
            "invoice-extractions/40000000-0000-4000-8000-000000000071/reviews",
            json={
                "outcome": "corrected",
                "reviewed_payload": {
                    "status": "needs_review",
                    "confidence": 0.95,
                    "invoice_number": "INV-CORRECTED",
                },
                "reviewer_notes": "Compared to original invoice",
            },
        )
    finally:
        teardown_user()
    assert response.status_code == 422
    assert called is False
