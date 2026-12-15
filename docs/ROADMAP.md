# Delivery Roadmap

## Phase 0 — Foundation
- [x] Confirm repository and branch access.
- [x] Add product, architecture, security, and roadmap documentation.
- [x] Provision the Supabase development project in Frankfurt.
- [x] Apply the tenant-scoped PostgreSQL baseline and RLS policies.
- [x] Restrict Data API grants: no anon table access; authenticated table access is read-only.
- [x] Add deterministic journal-line validation and automated tests.
- [x] Add GitHub Actions backend test workflow.

## Phase 1 — API and identity
- [x] FastAPI health endpoint and authenticated identity endpoint.
- [x] Supabase Auth access-token verification.
- [x] Organization creation and membership-scoped organization listing.
- [x] Company creation with owner/admin authorization.
- [x] Account and accounting-period list/create APIs and secure database RPCs.
- [x] Organization member listing, role changes, and member removal through restricted owner/admin RPCs with audit events.
- [ ] Email invitations and invitation acceptance flow (requires a secure Auth Admin integration).
- [x] Live catalog review: all exposed application tables have RLS and membership-scoped SELECT policies; see docs/TENANT_ISOLATION_REVIEW.md.
- [ ] Automated cross-tenant isolation tests using two synthetic identities (direct Data API and RPC coverage).

## Phase 2 — Accounting core
- [x] Deterministic journal-line validation.
- [x] Chart-of-accounts and accounting-period domain validation.
- [x] Journal draft creation with balanced lines, active same-company accounts, and open-period checks.
- [x] Independent approval; the creator cannot approve their own entry.
- [x] Controlled posting, audit events, and posted-entry/line immutability.
- [x] Posted-only trial balance and general ledger read models.
- [x] Paginated, account-filterable general-ledger API.
- [x] Arabic dashboard general-ledger view with account filtering and 100-row pagination.
- [x] Store the hosted journal workflow function and trigger definitions in database/journal_workflow.sql.
- [x] Document database setup order and known verification limits.
- [x] Reversal draft workflow: creates an opposite-side entry linked to the posted original, requires an open period, audit-logs the action, and prevents a second reversal.
- [ ] Reversal approval/posting end-to-end database integration tests.
- [x] Posted-only income statement and balance sheet database RPCs and API routes; balance sheet includes current earnings.
- [ ] Cash flow statement (requires a reviewed cash-flow classification model).
- [x] Owner/admin-only period close and reason-required reopen RPCs, with audit events and a close guard for unresolved draft/approved entries.

## Phase 3 — Documents and AI assistance
- [x] Define safe multi-agent orchestration, specialist roles, evidence requirements, approval gates, and provider/privacy constraints (docs/AI_AGENT_ORCHESTRATION.md).
- [x] Typed agent contracts and deterministic local intent routing endpoint (no external model provider).
- [x] Bilingual high-impact action gate for payment/transfer, payroll, tax filing, journal posting/approval, and period close; 74 backend tests passed in GitHub Actions.
- [x] Secure document intake architecture and threat model documented (docs/DOCUMENT_INTAKE_DESIGN.md).
- [x] Local document upload-intent validation contract (PDF/JPEG/PNG allowlist, path-safe display filename, type/extension consistency, size bound, strict input fields).
- [x] Tenant-scoped source_documents table, RLS, role-gated metadata creation RPC, audit event, and journal source-document tenant foreign key applied to development Supabase.
- [x] Authenticated metadata create/list API; no file upload is performed; later backend CI includes additional document verifier coverage.
- [x] Private `accounting-documents` Storage bucket with 15 MiB and PDF/JPEG/PNG restrictions.
- [x] Tenant-aware Storage INSERT/SELECT policies bound to the exact pending metadata path; no update/delete/upsert policy; unauthenticated guessed-path upload denied in a hosted negative test.
- [x] Authenticated metadata API returns the server-reserved Storage bucket/path (no file bytes uploaded).
- [x] Reusable backend PDF/JPEG/PNG magic-byte and 15 MiB verifier with unit tests (not yet connected to uploaded objects; latest verifier CI run 49651888391 passed 100 tests).
- [ ] Server-side Storage download verification, malware scanning, and quarantine workflow.
- [ ] OCR and extraction pipeline.
- [ ] AI journal suggestions with evidence, confidence, and human review.
- [ ] Knowledge retrieval with sourced Egyptian accounting/tax references.

## Phase 4 — Product experience and pilot readiness
- [x] Initial Arabic RTL Next.js app shell, Supabase email/password auth, protected dashboard, organization/company management.
- [x] Chart-of-accounts list/create and posted-only trial-balance screen.
- [x] Accounting-period list/create and dynamic journal draft form (2–500 lines) with exact four-decimal debit/credit validation; draft only, with approval and posting kept separate.
- [x] Exact four-decimal journal totals use integer arithmetic in the browser to avoid floating-point rounding.
- [x] Income statement and balance sheet report filters and totals.
- [x] Journal entry list, separate approval/posting actions, and linked reversal-draft form.
- [x] Accounting-period close and reason-required reopen controls in the UI.
- [ ] English LTR locale and company switcher polish.
- [x] Journal approval/posting queue, reversal draft controls, and income statement/balance sheet reports UI.
- [x] Role-aware dashboard controls for company/account/period/journal actions; database authorization remains authoritative.
- [x] Organization member listing, role changes, and removal controls in the Arabic dashboard (owner/admin authorization enforced by database RPCs).
- [ ] Email invitations and acceptance flow (requires secure Auth Admin integration).
- [x] Live RLS policy inventory and security-advisor review (not an end-to-end isolation test).
- [ ] Hosted cross-tenant tests using synthetic identities.
- [ ] Synthetic-data end-to-end tests and independent security review.
- [ ] Backup/restore, monitoring, and operational runbooks.
- [ ] Pilot with professional accounting review.

## Current status and limitations

The development Supabase project has the core accounting tables, RLS, restricted Data API grants, organization/company/account/period RPCs, journal draft/approval/posting routines, immutability triggers, posted-only reporting views, source-document metadata, and a private document Storage bucket with tenant-aware policies. Security advisors returned no issues after the Storage changes.

The repository contains additive SQL source files for journal workflows, reversal, financial statements, period controls, membership administration, and document intake. The Next.js frontend includes Arabic login/signup, protected dashboard, organization/company management, chart-of-accounts management, trial balance, accounting periods, journal draft creation, journal approval/posting queue, reversal draft form, income statement/balance sheet reports, and member management. Frontend typecheck/build workflows have passed for the implemented screens. Backend CI passed with 88 tests after adding the authenticated document metadata API (run 49649966300). No frontend deployment has been performed.

Document metadata can now be registered and listed through authenticated API routes. The metadata creation RPC derives organization identity from the company and caller membership, reserves a server-generated path in the private `accounting-documents` bucket, restricts creation to owner/admin/accountant, logs an audit event, and keeps payroll-support metadata restricted to those same roles. Direct table writes remain denied. Storage INSERT is limited to the uploader's exact pending metadata path; SELECT is membership-scoped; no update/delete/upsert policy is defined. The API returns the reserved bucket/path but does not upload file bytes. A reusable byte-signature verifier is covered by unit tests, but it is not yet connected to uploaded objects. Server-side Storage download verification, malware quarantine, upload completion verification, OCR, and external AI providers remain unimplemented.

A live Supabase catalog review verified RLS and membership-scoped policies on the exposed application tables. This does not replace two-identity end-to-end isolation tests. The hosted database was built iteratively, so a clean-room rebuild from the repository and hosted end-to-end tenant-isolation tests are still required before production. No live customer data has been inserted. The application is not deployed, and no paid infrastructure or external AI/OCR provider has been enabled.
