import pytest

from app.documents.contracts import MAX_DOCUMENT_BYTES
from app.documents.verification import (
    DocumentVerificationError,
    verify_document_bytes,
)


@pytest.mark.parametrize(
    "content,media_type",
    [
        (b"%PDF-1.7\nsynthetic", "application/pdf"),
        (b"\xff\xd8\xff\xe0synthetic", "image/jpeg"),
        (b"\x89PNG\r\n\x1a\nsynthetic", "image/png"),
    ],
)
def test_accepts_matching_document_signatures(content, media_type):
    result = verify_document_bytes(content, media_type)
    assert result.media_type == media_type
    assert result.byte_size == len(content)


@pytest.mark.parametrize(
    "content,media_type",
    [
        (b"%PDF-1.7", "image/png"),
        (b"\x89PNG\r\n\x1a\n", "application/pdf"),
        (b"not-a-pdf", "application/pdf"),
        (b"<html>fake pdf</html>", "application/pdf"),
        (b"\xff\xd8", "image/jpeg"),
    ],
)
def test_rejects_signature_mismatch_or_truncated_signature(content, media_type):
    with pytest.raises(DocumentVerificationError):
        verify_document_bytes(content, media_type)


def test_rejects_empty_document():
    with pytest.raises(DocumentVerificationError):
        verify_document_bytes(b"", "application/pdf")


def test_rejects_oversized_document():
    content = b"%PDF-" + (b"x" * MAX_DOCUMENT_BYTES)
    with pytest.raises(DocumentVerificationError):
        verify_document_bytes(content, "application/pdf")


def test_rejects_unsupported_media_type():
    with pytest.raises(DocumentVerificationError):
        verify_document_bytes(b"GIF89a", "image/gif")


def test_rejects_non_bytes_input():
    with pytest.raises(DocumentVerificationError):
        verify_document_bytes("not bytes", "application/pdf")
