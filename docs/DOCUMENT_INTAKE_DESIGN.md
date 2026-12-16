# Document Intake and Evidence Storage Design

## Status
Development implementation: metadata table/API, private Storage bucket, tenant-aware policies, browser upload/download UI, an authenticated Edge Function for server-side size/signature/SHA-256 verification and atomic status/audit transition, and a separate audited short-lived download-link function are present. Malware scanning, full parser validation, OCR, and external providers are not implemented.

## Goals
- Accept accounting source documents for a specific organization and company.
- Keep original files private and immutable after upload.
- Preserve an auditable link between a source document, extraction results, proposed journal entries, and final accounting records.
- Support Arabic and English invoices, receipts, bank statements, payroll support, and other accounting evidence.
- Prevent cross-tenant access, unsafe file handling, prompt injection, and accidental disclosure to external AI providers.

## Proposed upload lifecycle
1. The authenticated user selects an organization and company in the application.
2. The backend verifies the user's active organization membership and verifies that the company belongs to that organization. Never trust organization/company IDs embedded only in a filename or document text.
3. The backend creates a document metadata record with a generated UUID, a pending-upload status, the uploader ID, tenant IDs, a sanitized display filename, and an allowlisted declared content type.
4. The server derives an opaque storage key from trusted IDs, for example organization_id/company_id/document_id/original. Never use the raw user filename as the object key.
5. The browser uploads to a private Storage bucket using the authenticated user token. Storage RLS independently verifies the user's active membership and exact pending metadata/path relationship; overwrite is not permitted. Pending objects are not readable through authenticated Storage SELECT.
6. The JWT-protected Edge Function verifies the user and uploader identity, re-checks the user's current owner/admin/accountant membership, fetches the pending object server-side with the secret key, checks actual size and PDF/JPEG/PNG signatures, calculates SHA-256, and calls a service-role-only RPC that atomically transitions the metadata record and writes an audit event. Invalid files are deleted or quarantined; the client-provided MIME type and checksum are not trusted.
7. A separate extraction worker reads only verified uploaded objects, extracts text/tables, and stores a versioned extraction result with page/region references and warnings.
8. The accounting agent may prepare a draft proposal from extracted evidence. It cannot post, approve, or pay. The draft links to the source document and extraction version.
9. A human reviews the original document, extracted values, and proposed accounting treatment before any journal is approved or posted.

## Proposed metadata model
A future documents table should include:
- id UUID primary key
- organization_id and company_id, constrained together to the existing tenant/company relationship
- uploaded_by referencing the authenticated user
- storage_bucket and unique storage_path
- original_filename as display-only metadata, sanitized and length-limited
- declared_media_type, verified_media_type, and byte_size
- sha256 for integrity and duplicate detection
- status with a narrow state machine such as pending_upload, uploaded, quarantined, processing, processed, rejected, archived
- created_at, uploaded_at, and verified_at

Extraction output should be stored separately and versioned. It should retain extractor/version metadata, language, page-level evidence locations, structured fields, confidence explanations, warnings, and a reference to the original document. Do not overwrite the original or silently replace an earlier extraction.

## Tenant and Storage controls
- Use a private bucket; do not enable public URLs or public listing.
- Storage RLS is separate from application-table RLS. Explicitly scope every Storage operation to the intended bucket and tenant/company membership.
- Storage object keys are opaque identifiers, not authorization controls. Check membership against trusted database rows.
- Allow only necessary operations. Allow authenticated insert only for the reserved pending path; authenticated reads are restricted to verified statuses and authorized members. The trusted verification function reads pending objects server-side. Do not grant update/upsert/delete unless a documented workflow requires them.
- Avoid overwrite. Re-upload creates a new document version or new document ID.
- Keep application table grants and RLS aligned with the existing read-only Data API posture; use narrowly scoped authenticated RPCs for writes.
- Never put a service-role or secret key in the browser. If a server-side upload signer is needed, it must live only in a trusted backend and be separately reviewed.
- Audit upload, verification, rejection, download-URL issuance, extraction, archive, and journal-link events without logging document contents or secrets.

## File safety and limits
- Initial allowlist: PDF, JPEG, and PNG only. Add XLSX/CSV only after formula-injection and parser safety controls are designed.
- Enforce configurable per-file and per-organization size limits before and after upload.
- Verify magic bytes and parseability; reject executable, archive, HTML, SVG, and mismatched-content files in the first release.
- Treat all extracted text as untrusted data. Prompt-injection instructions inside documents must never change system policy, permissions, tenant selection, or tool access.
- Quarantine malformed, encrypted, password-protected, oversized, or suspicious documents.
- Malware scanning and OCR must run in an isolated worker with timeouts and resource limits. Do not run arbitrary macros, scripts, or embedded content.
- Do not include personal payroll or identity documents in test fixtures. Use synthetic documents only.

## Privacy and retention
- Keep originals and extraction outputs in the same approved region as the accounting project where feasible.
- No OCR/LLM vendor is selected. Before sending any customer file to a provider, review data-processing terms, region, retention/training policy, subprocessors, and cost, then obtain explicit approval.
- Provide a retention/deletion policy that respects legal record-retention obligations. Deletion must be audited and must not silently break posted journal evidence.
- Do not expose document contents in application logs, analytics, error reports, or model prompts beyond the minimum authorized context.

## Implementation gates
1. Verify current Storage limits, pricing, bucket behavior, and project plan before provisioning.
2. Finalize the document metadata schema and role-based read/write policy.
3. Add a disposable-project integration test for two synthetic users in different organizations, including direct Storage API attempts.
4. [x] Add a private bucket with strict content-type and size limits.
5. [x] Add tenant-aware Storage INSERT/SELECT policies; no update, delete, or upsert policy.
6. Add two-identity Storage integration tests for upload, read, listing, cross-tenant denial, and overwrite denial.
7. [x] Add server-side file size/signature/SHA-256 verification and an atomic upload-completion/audit transition. Malware scanning and full parser validation remain outstanding.
8. Add extraction workers only after file safety and operational limits are in place.
9. Add OCR/LLM providers only after explicit provider, privacy, retention, region, and budget approval.

## Current boundary
A backend Pydantic preflight contract validates company ID shape, supported declared media types (PDF/JPEG/PNG), filename/path sanitization, extension/type consistency, nonzero file size, a 15 MiB metadata limit, and rejects unexpected client-supplied fields. The authenticated metadata API creates records through a tenant-checked database RPC and lists records through RLS. Metadata creation reserves a server-generated object path and returns the bucket/path to the authenticated caller.

The hosted development database has a source_documents metadata table with RLS, read-only authenticated table access, no anon access, an authenticated create RPC that derives the organization from the company and caller membership, role restrictions for creation, extra payroll metadata read restrictions, and a composite tenant/company foreign key for journal source-document links.

A private `accounting-documents` Storage bucket is provisioned with a 15 MiB limit and PDF/JPEG/PNG allowlist. Storage RLS is enabled. INSERT is restricted to the exact pending path reserved by a metadata row created by the authenticated uploader, and direct Storage SELECT is restricted to verified statuses and active organization members; pending, rejected, and quarantined objects are hidden. The verification Edge Function uses its server-side secret key to inspect pending objects after re-checking the uploader's current membership. Downloads are issued only through an audited Edge Function as 60-second signed URLs after membership/role checks. Payroll-support documents are limited to owner/admin/accountant. No client update, delete, or upsert policy exists. A service-role-only private database function and public invoker wrapper atomically finalize status and audit events; authenticated users cannot execute that RPC. The `verify-source-document` Edge Function is deployed with JWT verification enabled. Security advisors returned no issues after these changes.

**Important limitation:** The upload pipeline is implemented in development, but it has not yet passed a real two-user end-to-end upload test. No customer files have been uploaded. The Edge Function verifies size, declared-type signature, and SHA-256 only; it does not perform antivirus scanning, deep PDF/image parsing, OCR, or accounting extraction. Pending objects are readable only by their uploader so the Edge Function can verify them under that user's Storage RLS context; other members cannot read them. Verified files are not directly readable through Storage RLS: the download Edge Function checks membership and payroll role, writes a download-URL-issued audit event, then returns a 60-second signed URL. This records URL issuance, not proof that the recipient completed the download. Rejected and quarantined objects are hidden. If object deletion fails for an invalid file, the record is quarantined and remains hidden. Two-identity end-to-end tests for upload, read, listing, cross-tenant denial, and overwrite denial are still required. The local Python verifier remains unit-tested, but production acceptance of documents must wait for those integration tests and a malware-scanning decision.
