import pytest
from pydantic import ValidationError

from app.documents.contracts import (
    MAX_DOCUMENT_BYTES,
    DocumentCategory,
    DocumentUploadIntent,
)


def test_accepts_supported_pdf_metadata():
    request = DocumentUploadIntent(
        company_id="00000000-0000-0000-0000-000000000001",
        original_filename="invoice.pdf",
        declared_media_type="application/pdf",
        byte_size=1024,
        category="invoice",
    )
    assert request.category == DocumentCategory.invoice
    assert request.byte_size == 1024


def test_strips_client_path_from_display_filename():
    request = DocumentUploadIntent(
        company_id="00000000-0000-0000-0000-000000000001",
        original_filename="C:\\fakepath\\invoice.pdf",
        declared_media_type="application/pdf",
        byte_size=1024,
    )
    assert request.original_filename == "invoice.pdf"


@pytest.mark.parametrize(
    "filename,media_type",
    [
        ("invoice.exe", "application/pdf"),
        ("invoice.pdf", "image/png"),
        ("receipt.svg", "image/jpeg"),
        ("../secret.pdf", "application/pdf"),
    ],
)
def test_rejects_unsupported_or_mismatched_filename(filename, media_type):
    with pytest.raises(ValidationError):
        DocumentUploadIntent(
            company_id="00000000-0000-0000-0000-000000000001",
            original_filename=filename,
            declared_media_type=media_type,
            byte_size=1024,
        )


def test_rejects_oversized_file_metadata():
    with pytest.raises(ValidationError):
        DocumentUploadIntent(
            company_id="00000000-0000-0000-0000-000000000001",
            original_filename="invoice.pdf",
            declared_media_type="application/pdf",
            byte_size=MAX_DOCUMENT_BYTES + 1,
        )


def test_rejects_zero_byte_file_metadata():
    with pytest.raises(ValidationError):
        DocumentUploadIntent(
            company_id="00000000-0000-0000-0000-000000000001",
            original_filename="invoice.pdf",
            declared_media_type="application/pdf",
            byte_size=0,
        )


def test_rejects_unexpected_client_fields():
    with pytest.raises(ValidationError):
        DocumentUploadIntent(
            company_id="00000000-0000-0000-0000-000000000001",
            original_filename="invoice.pdf",
            declared_media_type="application/pdf",
            byte_size=1024,
            storage_path="another-tenant/file.pdf",
        )
