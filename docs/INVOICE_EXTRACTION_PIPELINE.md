# Invoice extraction pipeline

The invoice extraction path extends the existing private document-intake flow; it does not replace upload verification or storage controls.

## Current sequence

1. An authenticated accounting user reserves document metadata through the existing `create_source_document` RPC.
2. The browser uploads to the reserved path in the private `accounting-documents` bucket.
3. The trusted `verify-source-document` Edge Function validates the stored object and finalizes its status.
4. Only a document whose persisted status is `uploaded`, category is `invoice`, and SHA-256 matches the trusted upload record is eligible for invoice extraction.
5. An injected OCR/vision adapter returns the typed `InvoiceExtraction` contract, including confidence and field-level source evidence.
6. The result is always `needs_review`. Human review and the existing journal-draft/approval workflow remain separate steps.

## Provider configuration boundary

`InvoiceExtractionProvider` is an adapter contract, not an OCR implementation. Until a real provider is configured and tested against Arabic, English, mixed-language, scanned, and digitally generated invoices, extraction raises an explicit not-configured error. The pipeline must not silently substitute mock data or claim that OCR has run.

## Security and accounting invariants

- The caller must obtain the source through the existing tenant-authorized document access path.
- File signature, byte limit, verified status, category, and SHA-256 are checked before invoking the provider.
- Provider output must satisfy the strict Pydantic extraction schema.
- Extraction does not write to the database, create journal entries, approve documents, or post transactions.
- Provider failures and malformed output must be surfaced for retry/review; they must not mark a document as processed.

## Remaining integration work

A trusted worker/Edge Function still needs to retrieve the private object, invoke a configured provider, persist the extraction result with tenant-scoped access and audit events, and expose a reviewer UI. Those deployment steps require provider credentials and runtime configuration and are intentionally not faked in this code-only layer.
