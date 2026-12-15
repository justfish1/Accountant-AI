from dataclasses import dataclass

from app.documents.contracts import MAX_DOCUMENT_BYTES

_SIGNATURES = {
    "application/pdf": (b"%PDF-",),
    "image/jpeg": (b"\xff\xd8\xff",),
    "image/png": (b"\x89PNG\r\n\x1a\n",),
}


class DocumentVerificationError(ValueError):
    """Raised when uploaded bytes do not match the declared document metadata."""


@dataclass(frozen=True)
class VerifiedDocument:
    media_type: str
    byte_size: int


def verify_document_bytes(content: bytes, declared_media_type: str) -> VerifiedDocument:
    """Verify size and file signature only; this is not malware scanning or full parsing."""
    if not isinstance(content, bytes):
        raise DocumentVerificationError("Document content must be bytes")
    if not content:
        raise DocumentVerificationError("Document is empty")
    if len(content) > MAX_DOCUMENT_BYTES:
        raise DocumentVerificationError("Document exceeds the 15 MiB limit")

    signatures = _SIGNATURES.get(declared_media_type)
    if signatures is None:
        raise DocumentVerificationError("Unsupported declared media type")
    if not any(content.startswith(signature) for signature in signatures):
        raise DocumentVerificationError("File signature does not match declared media type")

    return VerifiedDocument(media_type=declared_media_type, byte_size=len(content))
