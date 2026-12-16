# Egyptian Tax Authority eInvoicing integration

## Current implementation boundary

The backend contains transport-independent Pydantic contracts for the ETA eInvoicing submission acknowledgement and later submission-status response. The contracts preserve the distinction between:

- HTTP `202` submission acknowledgement: the submission was accepted for further processing.
- Submission processing status: `in progress`, `valid`, `partially valid`, or `invalid`.
- Per-document status: `submitted`, `valid`, `invalid`, `rejected`, or `cancelled`.

The contracts validate ETA identifiers and preserve the mapping between the ERP `internalId` and the authority-assigned document UUID. They reject duplicate internal IDs in a response page and reject treating HTTP `200` as the submission acknowledgement.

## Not implemented

This is not a live ETA integration. The application does not currently:

- Construct a complete ETA invoice/credit-note/debit-note document from the accounting subledger.
- Implement the ETA canonicalization and CADES-BES signature process.
- Load or manage an eSeal X.509 certificate or taxpayer-system credentials.
- Call the ETA submission API or poll submission status.
- Persist authority submission/document UUIDs or final validation errors.
- Support eReceipt transmission, cancellation, rejection, or the full statutory document catalogue.

No taxpayer credentials, certificates, or private keys belong in source control, chat, or ordinary database rows. A future live adapter must use an approved secret manager, allowlisted HTTPS endpoints, explicit taxpayer authorization, strict request/response logging with sensitive payload redaction, idempotency, retry/backoff, and a durable outbox. Test-environment validation must precede any production transmission.

## Official protocol references

- [ETA Submit Documents](https://sdk.invoicing.eta.gov.eg/einvoicingapi/01-submit-documents/): signed JSON/XML, `POST /api/v1.0/documentsubmissions/`, and HTTP `202` with a submission UUID.
- [ETA Get Submission](https://sdk.invoicing.eta.gov.eg/einvoicingapi/09-get-submission/): paged status retrieval and overall/document processing states.
- [ETA Document Signature Creation](https://sdk.invoicing.eta.gov.eg/signature-creation/): canonicalization, SHA-256, CADES-BES signature, and signature embedding.
- [ETA Integration Practices](https://sdk.invoicing.eta.gov.eg/integrationpractices/): token caching and polling workflow.

This implementation intentionally does not infer statutory tax rates, classifications, or document requirements from examples. Those must be checked against the active ETA document type/version and reviewed by qualified Egyptian tax professionals.
