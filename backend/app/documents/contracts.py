from enum import Enum
from typing import Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, field_validator

MAX_DOCUMENT_BYTES = 15 * 1024 * 1024

_ALLOWED_EXTENSIONS = {
    "application/pdf": {".pdf"},
    "image/jpeg": {".jpg", ".jpeg"},
    "image/png": {".png"},
}


class DocumentCategory(str, Enum):
    invoice = "invoice"
    receipt = "receipt"
    bank_statement = "bank_statement"
    payroll_support = "payroll_support"
    contract = "contract"
    other = "other"


class DocumentUploadIntent(BaseModel):
    """Validated metadata request only; this model does not upload or store a file."""

    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    company_id: UUID
    original_filename: str = Field(min_length=1, max_length=255)
    declared_media_type: Literal["application/pdf", "image/jpeg", "image/png"]
    byte_size: int = Field(gt=0, le=MAX_DOCUMENT_BYTES)
    category: DocumentCategory = DocumentCategory.other

    @field_validator("original_filename")
    @classmethod
    def sanitize_display_filename(cls, value: str) -> str:
        import unicodedata

        normalized = unicodedata.normalize("NFKC", value).replace("\\", "/")
        filename = normalized.rsplit("/", 1)[-1].strip()
        if not filename or filename in {".", ".."}:
            raise ValueError("A valid filename is required")
        if any(ord(char) < 32 or ord(char) == 127 for char in filename):
            raise ValueError("Filename must not contain control characters")
        if len(filename) > 255:
            raise ValueError("Filename is too long")
        return filename

    @field_validator("original_filename")
    @classmethod
    def extension_matches_declared_type(cls, value: str, info):
        media_type = info.data.get("declared_media_type")
        if media_type:
            import os

            extension = os.path.splitext(value)[1].casefold()
            if extension not in _ALLOWED_EXTENSIONS[media_type]:
                raise ValueError("Filename extension does not match declared media type")
        return value
