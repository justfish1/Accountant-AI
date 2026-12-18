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
- [x] Local source-document end-to-end API harness with synthetic identities: upload, server verification, signed download, exact-byte check, and cross-tenant denial (PR #42).
- [ ] Full deployed/browser-based API and Storage test matrix for listing, signed downloads, and cross-tenant access; local E2E tests do not replace staging validation.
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
- [x] Audited commercial invoice draft editing controls and revision/audit workflow (PR #24).
- [ ] Complete deployed browser/API tenant-and-role E2E coverage for commercial invoice editing.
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
- [x] Ordered timestamped Supabase migrations and clean-room migration CI; the exact PR #49 head `4dcbabbd53568523076df73babb06c194be30d10` applied all migrations and passed 199 pgTAP assertions across 17 SQL test files, including journal lifecycle/immutability, period controls, tenant/Storage security, fiscal-year reporting, and 58 commercial-payment settlement assertions.
- [ ] AR/AP settlement release: customer receipts, supplier payments, invoice allocations, posted-only balances, cash/bank classification, independent approval, and journal-draft linking exist in draft PR #25; PR #45 adds supplier-payment lifecycle tests and PR #49 adds posted-reversal handling. PR #25 currently reports `mergeable: false` / `dirty`, is two commits behind its base, and lacks exact-head CI on its recorded head; reconcile before merge. Unapplied advances remain unpostable until dedicated advance-account handling is designed.
- [ ] Email invitations and acceptance flow (requires secure Auth Admin integration).
- [x] Live RLS policy inventory and security-advisor review.
- [x] GitHub CodeQL analysis for Python and TypeScript plus weekly Dependabot updates configured; initial CodeQL runs succeeded, and dependency PRs require human review before merging.
- [x] Frontend npm audit and backend pip-audit pass with no high/critical findings; Next.js upgraded to patched 16.5.2.
- [x] Ordered Supabase CLI migrations and clean-room database reset workflow.
- [x] pgTAP security baseline tests for RLS, grants, document storage, and service-role-only finalization.
- [x] Hosted synthetic-identity tests for tenant isolation, reserved-path Storage upload, verified-only reads, payroll restrictions, and cross-tenant denial; full browser/API matrix remains pending.
- [x] Local synthetic source-document E2E tests for upload, verification, signed download, and cross-tenant denial (PR #42).
- [ ] Broader deployed synthetic-data E2E matrix and independent security review.
- [ ] Configure and rehearse backup/restore, monitoring, and operational controls (runbook documented in docs/OPERATIONS_RUNBOOK.md; controls not yet verified).
- [ ] Pilot with professional accounting review.

## Additional commercial workflow development (stacked draft PRs)

The following work exists on a dependent draft pull-request stack and is not merged or released:

- PR #47 (`feature/commercial-csv-exports`): spreadsheet-safe UTF-8 CSV exports for commercial invoices, invoice balances, aging reports, and payment registers. Exact head `b0a796926bdd97374538e16a3d3e4e01131430c9` passed frontend, Edge Function, and backend checks.
- PR #48 (`fix/commercial-payments-api-config`): removes silent localhost API fallbacks from commercial invoice, payment, and partner workspaces; requires explicit `NEXT_PUBLIC_API_BASE_URL`. Exact head `5ce36586096151fade308fc4a230d727247ffdb1` passed frontend and backend checks.
- PR #49 (`fix/payment-reversal-settlement`): tracks posted reversals of customer receipts and supplier payments, restores invoice balances only after the reversal journal is posted, releases allocations, audits the transition, and exposes the state in API/UI/CSV. Exact head `4dcbabbd53568523076df73babb06c194be30d10` passed frontend, backend, CodeQL, and clean-room migration/database checks; all migrations and 199 pgTAP assertions across 17 SQL files passed.
- These PRs are stacked in order #47 → #48 → #49. Their checks do not make them merged, deployed, or production-approved.
- PR #27 (`feature/bank-reconciliation`), on a separate draft stack based on PR #26, adds manual bank-statement capture, exact matching to posted bank-account journal lines, balance validation, audited finalization, and void-history preservation. It deliberately does not import bank feeds, fuzzy-match transactions, or create automatic journal entries. Its exact head `8df69d2d41f71f05cc117368c5bafd7587f9f6db` passed frontend (`49890785646`), backend (`49890786116`), CodeQL (`49890785725`), and clean-room database checks (`49890785664`). It remains draft/open/unmerged.

## Additional verified development work (draft PRs)

- PR #26 adds credit/debit notes linked to posted invoices, with independent approval, journal-draft generation, audit events, and posted-journal-only balance changes. Its exact head `6cf80d75d02a5073c7b177344fce9ca415f88268` passed frontend (`50057802099`), backend (`50057792486`), CodeQL (`50057792456`), and clean-room database checks (`50057802136`). GitHub currently reports the PR mergeability state as `dirty`; resolve and revalidate that merge blocker before merge. PR #27 is stacked on #26 and must not be merged first.
- PR #27 adds manual bank-statement capture and exact matching to posted bank journal lines, balance validation, audit history, and void handling. Its exact head `8df69d2d41f71f05cc117368c5bafd7587f9f6db` passed frontend, backend, CodeQL, and clean-room database checks.
- PR #50 consolidates compatible React/React DOM and type-package versions. Exact head `dd839cfa21113f583056ebbf5651a2dc6d634a8f` passed frontend (`50299979671`), backend (`50299979502`), and CodeQL (`50299979452`). It replaces the now-closed Dependabot PRs #3 and #7. It remains draft/open/unmerged.
- Independent Dependabot updates #5 (pytest), #6 (pydantic-settings), #8 (httpx), #9 (FastAPI), and #10 (Uvicorn) each passed exact-head backend and CodeQL checks. Frontend updates #12 (`@supabase/supabase-js`), #13 (`@types/node`), and #15 (TypeScript 7) each passed exact-head frontend, backend, and CodeQL checks. All eight remain open and unmerged; review compatibility and release notes before merging them into `main`.

## Latest verified stacked refreshes — 2026-12-18

All eight parent-refresh pull requests below remain draft/open/unmerged. Their exact current heads passed backend, frontend, CodeQL, and clean-room database migration workflows:

- #53 AR/AP settlements → #54 credit/debit notes → #55 bank reconciliation → #56 inventory foundation.
- From #56, one branch continues #57 inventory costing/GL → #58 budgeting.
- A second branch continues #59 fixed-asset foundation → #60 depreciation/GL integration.

Current tested heads: #53 `697052a358c2bc66d21850fee703c289ab64be1d`; #54 `2da94936194b4e869e61a9d4badd7a039d1d81a6`; #55 `e40b31a449f4a83154c6d448829e8af0d5ad8e13`; #56 `bb30928c736660b5fa736e8c49f04fb3cb4e5ee6`; #57 `d12c03b0a2f51234072cadcd358351252e09ac9b`; #58 `d5e2e4bad11ccb7a9c01eee3d48f1bebb3d5bca7`; #59 `4b59342b88a95be5cbced17edd6ca7de3e8b4253`; #60 `381d7bbf5bed81054c9c539242effac404eabf23`.

These refresh branches reconcile parent snapshots; they do not merge the features. Review and merge only in dependency order after checking the current diff and exact-head CI. No deployment or hosted migration is implied.

## Branch reconciliation status — 2026-12-18

The refreshed PRs #53 and #54 supersede older non-mergeable draft PRs #25 and #26; PR #58 supersedes the older non-mergeable budgeting PR #32. Review and integrate only one implementation of each feature, following the refreshed dependency graph documented in `docs/PRODUCTION_READINESS.md`.

PR #43 (bounded invoice-source streaming safety) remains open but is superseded because it is 10 commits ahead / 3 behind its base and GitHub reports it non-mergeable. PR #66 refreshes the work on the current source-document E2E base, preserves source-read and cancellation tests, adds bounded JSON request/provider response reading, and passes exact-head Edge Function plus source-document E2E workflows. Keep PR #43 unmerged; it has not been closed.

## Current status and limitations

The development Supabase project has the core accounting tables, RLS, restricted Data API grants, organization/company/account/period RPCs, journal draft/approval/posting routines, immutability triggers, posted-only reporting views, source-document metadata, a private document Storage bucket, tenant-aware policies, and two deployed Edge Functions: `verify-source-document` and `download-source-document`. The latest Supabase security and health checks returned no findings. The performance advisor no longer reports unindexed foreign keys; it reports informational unused-index notices because the development project has almost no workload.

The Next.js frontend includes Arabic login/signup, protected dashboard, organization/company management, chart-of-accounts management, trial balance, accounting periods, dynamic journal draft creation (2–500 lines with exact four-decimal arithmetic), role-aware journal approval/posting, reversal drafts, paginated general ledger, income statement/balance sheet reports, member management, and document upload/status/retry/download controls. The frontend CI, backend tests, Docker image build, and Deno Edge Function tests/type-check have passed on their latest relevant code revisions, including the password-recovery flow and API/browser security headers. The invoice workflow spans draft PRs #23 (independent invoice approval and journal-draft linking), #24 (audited invoice draft editing), and #25 (AR/AP settlement foundation). PR #23 exact head `1902f1981f5ef96094c7662bfb990c0499cbd974` passed frontend (`49812541926`), backend (`49812541877`), CodeQL (`49812541869`), and clean-room database checks (`49812542010`). PR #24 exact head `73c360f584fc4773f4c4f236f6a406d95eff830f` passed frontend (`49816065571`), backend (`49816065342`), CodeQL (`49816065552`), and clean-room database checks (`49816065550`). PR #25's currently recorded PR head `092a777966cdd3a40378d303bba9f08eced52077` does not have exact-head CI attached; a later branch revision `a3641abe179fea155707191beadb74e1f88e3971` passed frontend (`50057818949`), backend (`50057818957`), CodeQL (`50057818930`), and clean-room database checks (`50057818947`). PR #25 is also reported `mergeable: false` / `dirty` and is two commits behind its base in the current compare result. Reconcile the branch history, then rerun exact-head CI before considering it mergeable. These PRs remain draft/open and unmerged. No frontend or backend deployment has been performed.

The document upload path creates tenant-checked metadata, uploads bytes directly to a private bucket using the authenticated user's token, and verifies the stored object in an Edge Function with JWT verification enabled. The function checks uploader identity, exact server-reserved path, actual byte size, PDF/JPEG/PNG signatures, and SHA-256. A private database function, callable only by service_role through an invoker wrapper, updates status and audit events atomically. Invalid files are deleted or quarantined; pending objects are not readable through authenticated Storage policies; the verification Edge Function inspects them server-side with the secret key. Verified downloads use audited 60-second signed URLs. Rejected/quarantined objects are hidden. This is not antivirus scanning or deep file parsing. A local synthetic two-identity API E2E test now covers upload, verification, signed download, byte integrity, and cross-tenant denial (PR #42); a deployed/browser-based Storage test matrix remains required. OCR extraction is review-only and provider-gated; no live OCR provider is enabled.

The repository now contains an ordered, timestamped Supabase migration chain mirroring the database source files, plus a GitHub Actions clean-room migration workflow. The hosted development database was provisioned iteratively; the new workflow must pass on a fresh local Supabase stack before reproducibility can be claimed. Full hosted API/Storage integration tests, backup/restore rehearsal, monitoring, operational runbooks, and independent security/accounting review remain required before production. No live customer data has been inserted. The application is not deployed, and no paid infrastructure or external AI/OCR provider has been enabled.

The AI layer now has a provider-agnostic structured-JSON adapter, a draft-only journal proposal specialist with exact evidence and balance validation, and a read-only financial analysis specialist. Financial analysis reads posted-only statements, computes metrics server-side, and validates that model narratives reference only available metric keys without introducing numbers. Both model-backed features remain disabled until an approved provider, budget, and data-processing terms are configured. Review-only invoice extraction and bounded response/evidence validation exist (PR #66 refreshes #43; PR #44 adds evidence validation), but no OCR provider is configured or enabled. Malware scanning, tax/legal knowledge retrieval, and remaining specialist agents are not implemented.


## New release blockers and current work — 2026-12-18

- [ ] Resolve [Issue #63](https://github.com/justfish1/Accountant-AI/issues/63): depreciation period coverage and partial-month policy; add annual and monthly regression tests.
- [ ] Resolve [Issue #64](https://github.com/justfish1/Accountant-AI/issues/64): enforce the invoice balance invariant regardless of whether credit notes or payment allocations are created first.
- [ ] Resolve [Issue #65](https://github.com/justfish1/Accountant-AI/issues/65): reject future-dated bank-reconciliation matches after statement end while preserving valid prior-period clearings.
- [x] Validate [PR #66](https://github.com/justfish1/Accountant-AI/pull/66) on exact head `22eb95acdd2b93b7121435a0235a39464ff2cb2f`: Edge Function run `50307985968` and source-document E2E run `50307985919` both passed. PR #66 remains draft pending review and dependency-ordered integration.
- [ ] Re-run exact-head checks after all accounting fixes; passing parent-refresh checks alone is not release acceptance.

- [ ] Resolve [Issue #67](https://github.com/justfish1/Accountant-AI/issues/67): coordinate generic journal reversals with linked invoices, payments, credit/debit notes, inventory and depreciation subledgers.

## Additional accounting fixes in review — 2026-12-18

- PR #68: fail-closed database guard blocks generic reversals of journals linked to invoices, payments, credit/debit notes, inventory adjustments, and fixed-asset depreciation runs. Exact-head clean-room database, backend and CodeQL checks all passed on `c89c2bd87abf11080adae915512c4f1b8189561f`. Issue #67 remains open for full module-specific reversal workflows. Issue #67 remains open for full module-specific reversal workflows.
- PR #72: payment allocation now reserves credit notes in both creation orders, adds posted debit-note effects, and aligns the invoice-balance view. Exact-head database, backend and CodeQL checks all passed on `e34ea6fd18191477877cbc5c0dfbde0d924608e6`. Issue #64 remains open pending review and integration.

- PR #74: exact-head database, backend and CodeQL checks all passed on `f2236ec28a963450be67fe17ae34747114f52418`. It rejects future-dated bank-ledger matches while allowing prior-period clearing; Issue #65 remains open pending review/integration.
- PR #76: monthly-only depreciation guard; backend passed on `294ef2795791dd241d8a0378609da4b45def91e4`; clean-room database and CodeQL are pending. It is an interim book policy, not tax depreciation or daily partial-month proration; Issue #63 remains open pending accounting review.

## Accounting safeguards added to review — 2026-12-18

- [x] Add fail-closed trigger preventing generic reversal of journals linked to commercial invoices, payments, credit/debit notes, fixed-asset depreciation runs, and inventory adjustments (PR #68; exact-head database, backend and CodeQL checks passed).
- [x] Add symmetric payment allocation protection for non-voided credit notes and posted debit notes; serialize payment/note creation through the source invoice row lock (PR #72; exact-head push database, backend and CodeQL checks passed).
- [x] Add regression coverage for draft/approved/voided credit notes and posted debit notes (41 pgTAP assertions; plan/count verified).
- [ ] Complete independent review and merge of PR #68 and PR #72 in dependency order.
- [ ] Implement atomic, audited module-specific reversal workflows before enabling operational reversals.
- [ ] Finish staging validation before any production deployment.

## Additional accounting controls — 2026-12-18

- [x] Reject future-dated bank reconciliation matches while preserving prior-period clearings (PR #74; exact-head database, backend and CodeQL checks passed; 22 pgTAP assertions).
- [x] Validate monthly-only depreciation runs and mid-month in-service deferral on the refreshed parent stack (PR #76; 23 pgTAP assertions; exact-head database, backend and CodeQL checks passed).


## Verified atomic reversal workflows — 2026-12-18
The checked items below are implemented in dependent Draft PRs and have passed exact-head backend, CodeQL, and clean-room database checks. They are not merged, deployed, or production-approved.

- [x] Add fixed-asset depreciation reversal with period safeguards (PR #79; 46/46 fixed-asset assertions).
- [x] Add commercial payment reversal with allocation restoration (PR #80; 57/57 payment assertions).
- [x] Add atomic commercial invoice reversal (PR #81; 42/42 invoice assertions).
- [x] Add audited cancellation of unposted invoice reversal drafts (PR #83; 52/52 invoice assertions).
- [x] Add atomic sales/purchase credit/debit note reversal (PR #85; 68/68 note workflow assertions).
- [x] Add audited cancellation of unposted credit/debit note reversal drafts (PR #86; 79/79 note workflow assertions).
- [x] Add atomic inventory quantity-adjustment reversal and cancellation (PR #87; 34/34 inventory reversal assertions).
- [ ] Add inventory costing and general-ledger journal integration before claiming inventory financial reversal.
- [ ] Review and merge the reversal PR stack in dependency order; rerun exact-head checks after integration.
