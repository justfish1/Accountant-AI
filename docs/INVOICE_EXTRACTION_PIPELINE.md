# Invoice extraction pipeline

The invoice extraction path extends the existing private document-intake flow; it does not replace upload verification or storage controls.

## Current sequence

1. An authenticated accounting user reserves document metadata through the existing `create_source_document` RPC.
2. The browser uploads to the reserved path in the private `accounting-documents` bucket.
3. The trusted `verify-source-document` Edge Function validates the stored object and finalizes its status.
4. Only a document whose persisted status is `uploaded`, category is `invoice`, and SHA-256 matches the trusted upload record is eligible for invoice extraction.
5. The deployed `extract-invoice-document` Edge Function revalidates the session and accounting role, downloads the verified private object, recomputes SHA-256, and invokes an explicitly allowlisted HTTPS OCR adapter.
6. The adapter response is size-bounded and validated against the strict extraction contract. Populated key fields and line descriptions require source excerpts; arithmetic mismatches add review warnings.
7. Results are saved through a service-role-only atomic RPC as append-only, tenant-scoped evidence with an audit event. The response and dashboard always mark the result `needs_review`.
8. A separate AI journal-proposal request can use the extracted payload, but it remains a proposal only; no journal is created, approved, or posted.

## Provider configuration boundary

The deployed Edge Function is an adapter client, not an OCR implementation. It requires `INVOICE_OCR_ADAPTER_URL`, the exact `INVOICE_OCR_ADAPTER_ALLOWED_HOST`, `INVOICE_OCR_ADAPTER_KEY`, and `INVOICE_OCR_DATA_PROCESSING_APPROVED=true`. It refuses non-HTTPS or non-allowlisted hosts, redirects, and oversized responses. Until a real provider is configured and tested against Arabic, English, mixed-language, scanned, and digitally generated invoices, extraction returns an explicit not-configured error. The pipeline must not silently substitute mock data or claim that OCR has run.

## Security and accounting invariants

- The caller must obtain the source through the existing tenant-authorized document access path.
- File signature, byte limit, verified status, category, and SHA-256 are checked before invoking the provider.
- Provider output must satisfy the strict runtime extraction contract, including field-level evidence and bounded payload size.
- Extraction writes only an immutable evidence record through a locked attempt-number allocator; it never creates journal entries, approves documents, or posts transactions.
- Provider failures and malformed output are surfaced as explicit errors; they do not mark a document as processed.
- The dashboard can display attempts, confidence, source excerpts, warnings, request a separate AI journal proposal, and record accepted/corrected/rejected human decisions. The review RPC enforces accounting-role membership, source-document/extraction matching, immutable review numbering, preservation of review-only status/confidence, and audit events. Corrected/rejected decisions require reviewer notes.

## Remaining integration work

The extraction Edge Function and extraction/review persistence migrations 011–016 are deployed to the development Supabase project. Live schema checks confirm tenant RLS, invoker-secured review writes, accounting-role insert authorization, append-only history, and server-authored reviewer identity/sequence/timestamps. The dashboard and backend API now expose review history and corrected values for a separate journal proposal. Remaining work is to select and contract an OCR provider, configure the allowlisted host and credentials only after privacy/data-processing review, test real Arabic/English invoice accuracy, and run end-to-end tests with representative documents. Production deployment remains blocked on provider validation, private repository/deployment setup, and full security/accounting review.
