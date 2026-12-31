"""Strict, transport-independent contracts for ETA eInvoicing responses.

This module deliberately does not submit documents, create signatures, or store
credentials. It validates the asynchronous response boundary documented by ETA.
"""

from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, model_validator


EtaSubmissionStatus = Literal["in progress", "valid", "partially valid", "invalid"]
EtaDocumentStatus = Literal["submitted", "valid", "invalid", "rejected", "cancelled"]


class EtaApiError(BaseModel):
    model_config = ConfigDict(extra="allow")

    code: str = Field(min_length=1, max_length=120)
    message: str = Field(min_length=1, max_length=2000)
    target: str | None = Field(default=None, max_length=300)
    details: list["EtaApiError"] = Field(default_factory=list, max_length=100)


class EtaAcceptedDocument(BaseModel):
    model_config = ConfigDict(extra="allow")

    uuid: str = Field(pattern=r"^[A-Za-z0-9]{26}$")
    longId: str | None = Field(default=None, min_length=1, max_length=200)
    internalId: str = Field(min_length=1, max_length=80)


class EtaRejectedDocument(BaseModel):
    model_config = ConfigDict(extra="allow")

    internalId: str = Field(min_length=1, max_length=80)
    error: EtaApiError


class EtaSubmissionAccepted(BaseModel):
    """ETA's HTTP 202 submission acknowledgement, not final tax acceptance."""

    model_config = ConfigDict(extra="allow")

    submissionUUID: str = Field(pattern=r"^[A-Za-z0-9]{26}$")
    acceptedDocuments: list[EtaAcceptedDocument] = Field(default_factory=list, max_length=1000)
    rejectedDocuments: list[EtaRejectedDocument] = Field(default_factory=list, max_length=1000)

    @model_validator(mode="after")
    def validate_internal_ids(self):
        internal_ids = [item.internalId for item in self.acceptedDocuments]
        internal_ids.extend(item.internalId for item in self.rejectedDocuments)
        if len(internal_ids) != len(set(internal_ids)):
            raise ValueError("ETA response contains duplicate internal document IDs")
        return self


class EtaDocumentSummary(BaseModel):
    model_config = ConfigDict(extra="allow")

    uuid: str = Field(pattern=r"^[A-Za-z0-9]{26}$")
    longId: str | None = Field(default=None, min_length=1, max_length=200)
    internalId: str = Field(min_length=1, max_length=80)
    typeName: str | None = Field(default=None, max_length=40)
    typeVersionName: str | None = Field(default=None, max_length=40)
    status: EtaDocumentStatus


class EtaSubmissionStatusResponse(BaseModel):
    """Paged submission status returned by GET /documentsubmissions/{uuid}."""

    model_config = ConfigDict(extra="allow")

    uuid: str = Field(pattern=r"^[A-Za-z0-9]{26}$")
    documentCount: int = Field(ge=0)
    dateTimeReceived: str | None = Field(default=None, max_length=80)
    overallStatus: EtaSubmissionStatus
    documentSummary: list[EtaDocumentSummary] = Field(default_factory=list, max_length=1000)

    @model_validator(mode="after")
    def validate_document_ids(self):
        internal_ids = [item.internalId for item in self.documentSummary]
        if len(internal_ids) != len(set(internal_ids)):
            raise ValueError("ETA submission page contains duplicate internal document IDs")
        return self


def parse_submission_response(status_code: int, payload: Any) -> EtaSubmissionAccepted:
    """Validate an ETA submission acknowledgement.

    HTTP 202 only confirms synchronous acceptance for further processing. It is
    not evidence that the submitted invoice is tax-authority-valid.
    """
    if status_code != 202:
        raise ValueError("ETA document submission acknowledgement must use HTTP 202")
    if not isinstance(payload, dict):
        raise ValueError("ETA submission response must be a JSON object")
    return EtaSubmissionAccepted.model_validate(payload)


def parse_submission_status(payload: Any) -> EtaSubmissionStatusResponse:
    """Validate a later, paged ETA submission-status response."""
    if not isinstance(payload, dict):
        raise ValueError("ETA submission status must be a JSON object")
    return EtaSubmissionStatusResponse.model_validate(payload)
