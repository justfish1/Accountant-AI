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
- [x] Hosted transactional synthetic-identity checks: each of two tenants sees only its own organization/company; cross-tenant company creation is rejected (all fixtures rolled back).
- [x] Automated pgTAP checks for RLS/grants, two-tenant organization/company isolation, cross-tenant company RPC denial, payroll download restrictions, and signed-URL expiry (18 tests passed).
- [ ] Full hosted end-to-end cross-tenant API and Storage test matrix.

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
- [x] Hosted synthetic two-identity journal workflow test: creator self-approval denied, independent approver approval, accountant posting, balanced side-swapped reversal, duplicate reversal denied, and separate reversal approval/posting; all fixtures rolled back.
- [x] Posted-only income statement and balance sheet database RPCs and API routes; balance sheet includes fiscal-year current earnings and a separate unclosed prior-period earnings line where needed.
- [x] Hosted synthetic posted-ledger integration test verified posted-only trial-balance totals, current-year income-statement results, prior-year retained-earnings carryforward, unclosed prior-period earnings, fiscal-year-only current earnings (including a non-January fiscal year), and exclusion of an unposted draft; all fixtures rolled back.
- [ ] Cash flow statement (requires a reviewed cash-flow classification model).
- [x] Owner/admin-only period close and reason-required reopen RPCs, with audit events and a close guard for unresolved draft/approved entries.
- [x] Hosted synthetic period-control test: accountant close denied, unresolved drafts block close, owner close succeeds, short reopen reason rejected, and valid reopen creates audit events (all fixtures rolled back).

## Phase 3 — Documents and AI assistance
- [x] Define safe multi-agent orchestration, specialist roles, evidence requirements, approval gates, and provider/privacy constraints (docs/AI_AGENT_ORCHESTRATION.md).
- [x] Typed agent contracts and deterministic local intent routing endpoint (no external model provider).
- [x] Disabled-by-default OpenAI-compatible structured provider adapter with an explicit data-processing approval gate.
- [x] Text-based AI journal proposal endpoint with tenant-role checks, active-chart allowlisting, exact balance/precision validation, evidence fields, and draft-only output; no journal is created or posted.
- [x] Bilingual high-impact action gate for payment/transfer, payroll, tax filing, journal posting/approval, and period close; 74 backend tests passed in GitHub Actions.
- [x] Secure document intake architecture and threat model documented (docs/DOCUMENT_INTAKE_DESIGN.md).
- [x] Local document upload-intent validation contract (PDF/JPEG/PNG allowlist, path-safe display filename, type/extension consistency, size bound, strict input fields).
- [x] Tenant-scoped source_documents table, RLS, role-gated metadata creation RPC, audit event, and journal source-document tenant foreign key applied to development Supabase.
- [x] Authenticated metadata create/list API; server-reserved bucket/path returned to the uploader.
- [x] Private `accounting-documents` Storage bucket with 15 MiB and PDF/JPEG/PNG restrictions.
- [x] Tenant-aware Storage INSERT policy bound to the exact pending path and SELECT policy restricted to verified document statuses; no client update/delete/upsert policy.
- [x] Authenticated browser upload UI with retry and a private Storage object upload.
- [x] Server-side Edge Function verifies uploader identity, reserved object path, 15 MiB size, PDF/JPEG/PNG signatures, and SHA-256; atomically finalizes status and audit event through a service-role-only RPC.
- [x] Invalid uploads are deleted or quarantined; pending/rejected/quarantined objects are hidden by Storage read policy.
- [x] Deno unit tests and Edge Function type-check in GitHub Actions.
- [x] Hosted synthetic-identity Storage RLS checks: reserved-path upload allowed, unreserved-path upload denied, verified-object overwrite blocked, direct-delete blocked, pending objects hidden, auditor payroll restriction enforced, accountant access verified, and an owner in a separate organization sees zero objects (all fixtures rolled back).
- [x] Hosted synthetic transaction verified service-role upload finalization, atomic audit event creation, and idempotent repeated finalization (all fixtures rolled back).
- [ ] Full browser/API Storage integration tests for listing, signed downloads, and cross-tenant access; SQL RLS tests already verify reserved-path uploads and overwrite/delete restrictions.
- [ ] Malware scanning and deep file parsing; current signature checks are not antivirus scanning.
- [x] Review-first invoice extraction Edge Function, immutable tenant-scoped persistence, human review/correction UI, audit trail, and database-enforced correction provenance.
- [ ] Configure an approved OCR provider, credentials, processing consent, and Arabic/English invoice accuracy evaluation.
- [x] Text-based AI journal proposal endpoint with evidence, confidence, account allowlisting, exact balancing, and mandatory human review; external provider remains disabled until explicitly configured and approved.
- [ ] Knowledge retrieval with sourced Egyptian accounting/tax references.

## Phase 4 — Product experience and pilot readiness
- [x] Add tenant-scoped customer/supplier master-data schema, role-gated creation RPC, company-scoped partner codes, and audit events (migration 017; API/UI exists on the current development branch).
- [x] Add tenant-scoped sales-invoice and purchase-bill draft tables, partner/account-type validation, server-calculated line totals, audit events, and read-only member access (migration 018; draft records only).
- [x] Add authenticated sales-invoice/purchase-bill draft list/create API; request validation and server-side line-total calculation are covered by API tests.
- [x] Add Arabic RTL commercial invoice draft workspace for sales invoices and purchase bills, with partner/account filtering, line entry, and draft listing.
- [x] Add reason-required, one-way voiding for unapproved invoice drafts with immutable audit evidence (migration 020; API/UI and pgTAP/API tests on PR #23).
- [ ] Add draft editing controls and end-to-end browser/API tenant/role tests.
- [x] Add independently approved sales/purchase invoices and controlled linked journal-draft generation through the existing accounting workflow; self-approval is rejected, customer/supplier control accounts are validated, invoice date must fall in an open period, and the generated journal remains a draft (migration 019; API/UI and pgTAP coverage on PR #23).
- [x] Initial Arabic RTL Next.js app shell, Supabase email/password sign-in/signup/password recovery, protected dashboard, organization/company management.
- [x] Chart-of-accounts list/create with same-type parent-account hierarchy and posted-only trial-balance screen.
- [x] Accounting-period list/create and dynamic journal draft form (2–500 lines) with exact four-decimal debit/credit validation; draft only, with approval and posting kept separate.
- [x] Exact four-decimal journal totals use integer arithmetic in the browser to avoid floating-point rounding.
- [x] Hosted synthetic RPC checks reject unbalanced, over-precision, and over-500-line journal drafts; all fixtures rolled back.
- [x] Income statement and balance sheet report filters, account-level detail, and totals.
- [x] CSV exports for trial balance, loaded general-ledger rows, and financial statement summaries, with spreadsheet-formula injection protection.
- [x] Validated journal CSV batch import: 1–100 balanced draft entries, 2–500 lines each, active account-code mapping, exact four-decimal arithmetic, open-period date checks, preview, and partial-failure reporting; imported entries remain drafts.
- [x] Journal entry list, separate approval/posting actions, and linked reversal-draft form.
- [x] Accounting-period close and reason-required reopen controls in the UI.
- [ ] English LTR locale and company switcher polish.
- [x] Journal approval/posting queue, reversal draft controls, and income statement/balance sheet reports UI.
- [x] Role-aware dashboard controls for company/account/period/journal actions; database authorization remains authoritative.
- [x] Organization member listing, role changes, and removal controls in the Arabic dashboard (owner/admin authorization enforced by database RPCs).
- [x] Document upload and verification screen with status tracking and retry.
- [x] Invoice extraction evidence display, human review decisions, correction provenance, and reviewer audit history; no journal is posted by these actions.
- [x] Authenticated Edge Functions for server-side file signature/size/SHA-256 verification, audited short-lived downloads, and review-first invoice extraction.
- [x] Ordered timestamped Supabase migrations and clean-room migration CI; a clean-room rebuild and all 58 pgTAP assertions passed on revision `e0f1368`, including document finalization, journal lifecycle/immutability, period controls, tenant/Storage security, and fiscal-year financial statements.
- [ ] AR/AP settlement validation: customer receipts, supplier payments, invoice allocations, posted-only balances, cash/bank account classification, independent approval and journal-draft linking are implemented in draft PR #25; full pgTAP/API CI and review remain pending. Unapplied advances remain unpostable until dedicated advance-account handling is designed.
- [ ] Email invitations and acceptance flow (requires secure Auth Admin integration).
- [x] Live RLS policy inventory and security-advisor review.
- [x] GitHub CodeQL analysis for Python and TypeScript plus weekly Dependabot updates configured; initial CodeQL runs succeeded, and dependency PRs require human review before merging.
- [x] Frontend npm audit and backend pip-audit pass with no high/critical findings; Next.js upgraded to patched 16.5.2.
- [x] Ordered Supabase CLI migrations and clean-room database reset workflow.
- [x] pgTAP security baseline tests for RLS, grants, document storage, and service-role-only finalization.
- [x] Hosted synthetic-identity tests for tenant isolation, reserved-path Storage upload, verified-only reads, payroll restrictions, and cross-tenant denial; full browser/API matrix remains pending.
- [ ] Synthetic-data end-to-end tests and independent security review.
- [ ] Configure and rehearse backup/restore, monitoring, and operational controls (runbook documented in docs/OPERATIONS_RUNBOOK.md; controls not yet verified).
- [ ] Pilot with professional accounting review.

- [ ] ETA master-data foundation (draft PR #37): persisted issuer/partner/item/tax mappings, independent approval workflow, audit events, schema-version storage, read/approval API, and review UI are implemented. On commit fcdb9da, backend, frontend, CodeQL, and clean-room migration checks passed.\n- [x] ETA mapping authoring (draft PR #38): tenant-scoped source options, guarded create and creator-only pending-draft edit RPC, strict API validation, Arabic create/edit UI, and audit events. Backend, frontend, CodeQL, clean-room migrations, and pgTAP security assertions passed on commit d5e5193. Approved mappings remain immutable and require independent approval before use.\n- [x] Automatic official ETA PreProd schema retrieval and read-only Invoice v1.0 preflight for approved EGP sales invoices are implemented in stacked draft PRs #39–#40; PR #39 and PR #40 passed backend, frontend, CodeQL, and clean-room database checks on their validated commits. Neither is merged or deployed.\n- [ ] Full ETA PreProd end-to-end validation with taxpayer-approved test credentials, qualified Egyptian tax review, signing, submission, status polling, and production authorization remain outstanding.

## Current status and limitations

The development Supabase project has the core accounting tables, RLS, restricted Data API grants, organization/company/account/period RPCs, journal draft/approval/posting routines, immutability triggers, posted-only reporting views, source-document metadata, a private document Storage bucket, tenant-aware policies, and two deployed Edge Functions: `verify-source-document` and `download-source-document`. The latest Supabase security and health checks returned no findings. The performance advisor no longer reports unindexed foreign keys; it reports informational unused-index notices because the development project has almost no workload.

The Next.js frontend includes Arabic login/signup, protected dashboard, organization/company management, chart-of-accounts management, trial balance, accounting periods, dynamic journal draft creation (2–500 lines with exact four-decimal arithmetic), role-aware journal approval/posting, reversal drafts, paginated general ledger, income statement/balance sheet reports, member management, and document upload/status/retry/download controls. The frontend CI, backend tests, Docker image build, and Deno Edge Function tests/type-check are passing on their latest relevant code revisions, including the password-recovery flow and API/browser security headers. The latest baseline clean-room migration and security test run passed on revision `e0f1368` with all 58 database assertions green. The invoice workflow now spans stacked draft PRs #23 (independent invoice approval and journal-draft linking), #24 (audited invoice draft editing), and #25 (AR/AP payment settlement foundation). PR #24's backend/frontend and CodeQL checks have passed on prior revisions, but its clean-room database test exposed a role-fixture issue that is being corrected and rerun. PR #25's first backend run exposed three tests using invalid UUID path parameters; those tests have been corrected and CI is rerunning. Its clean-room migration/pgTAP run is still pending. All three PRs remain draft/open and unmerged. No frontend or backend deployment has been performed.

The document upload path creates tenant-checked metadata, uploads bytes directly to a private bucket using the authenticated user's token, and verifies the stored object in an Edge Function with JWT verification enabled. The function checks uploader identity, exact server-reserved path, actual byte size, PDF/JPEG/PNG signatures, and SHA-256. A private database function, callable only by service_role through an invoker wrapper, updates status and audit events atomically. Invalid files are deleted or quarantined; pending objects are not readable through authenticated Storage policies; the verification Edge Function inspects them server-side with the secret key. Verified downloads use audited 60-second signed URLs. Rejected/quarantined objects are hidden. This is not antivirus scanning, deep file parsing, OCR, or accounting extraction. A full browser/API two-identity Storage test remains required; hosted SQL-level RLS checks do not replace signed-download and browser-flow integration tests.

The repository now contains an ordered, timestamped Supabase migration chain mirroring the database source files, plus a GitHub Actions clean-room migration workflow. The hosted development database was provisioned iteratively; the new workflow must pass on a fresh local Supabase stack before reproducibility can be claimed. Full hosted API/Storage integration tests, backup/restore rehearsal, monitoring, operational runbooks, and independent security/accounting review remain required before production. No live customer data has been inserted. The application is not deployed, and no paid infrastructure or external AI/OCR provider has been enabled.

The AI layer now has a provider-agnostic structured-JSON adapter, a draft-only journal proposal specialist with exact evidence and balance validation, and a read-only financial analysis specialist. Financial analysis reads posted-only statements, computes metrics server-side, and validates that model narratives reference only available metric keys without introducing numbers. Both model-backed features remain disabled until an approved provider, budget, and data-processing terms are configured. OCR, malware scanning, tax/legal knowledge retrieval, and the remaining specialist agents are not yet implemented.


## Phase 4 — Egyptian e-invoicing preflight
- [x] Add a read-only ETA Invoice v1.0 preflight endpoint for independently approved EGP sales invoices.
- [x] Require explicit per-line inventory item selection and approved issuer, receiver, item/unit, and tax mappings.
- [x] Select the stored ETA schema active at the supplied UTC issue timestamp and validate the generated unsigned document against it.
- [x] Add API tests for successful preflight, invoice approval gating, explicit item mapping, and missing approved item mapping.
- [x] Persist immutable preflight audit evidence (invoice/schema references, explicit approved mapping IDs, document/schema hashes, actor, timestamp, validation result, bounded errors; no full taxpayer document stored).
- [x] Add the commercial-invoice UI for item selection and preflight review.
- [ ] Extend supported invoice types/currencies/tax treatments only after explicit accounting and ETA validation.
- [ ] Complete full integration testing and qualified Egyptian tax review.
- [ ] Digital signing and ETA transmission remain separate future phases and are not enabled.
