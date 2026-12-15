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
- [x] Live catalog review: all nine exposed application tables have RLS and membership-scoped SELECT policies; see `docs/TENANT_ISOLATION_REVIEW.md`.
- [ ] Automated cross-tenant isolation tests using two synthetic identities (direct Data API and RPC coverage).

## Phase 2 — Accounting core
- [x] Deterministic journal-line validation.
- [x] Chart-of-accounts and accounting-period domain validation.
- [x] Journal draft creation with balanced lines, active same-company accounts, and open-period checks.
- [x] Independent approval; the creator cannot approve their own entry.
- [x] Controlled posting, audit events, and posted-entry/line immutability.
- [x] Posted-only trial balance and general ledger read models.
- [x] Paginated, account-filterable general-ledger API.
- [x] Store the hosted journal workflow function and trigger definitions in `database/journal_workflow.sql`.
- [x] Document database setup order and known verification limits.
- [x] Reversal draft workflow: creates an opposite-side entry linked to the posted original, requires an open period, audit-logs the action, and prevents a second reversal.
- [ ] Reversal approval/posting end-to-end database integration tests.
- [x] Posted-only income statement and balance sheet database RPCs and API routes; balance sheet includes current earnings.
- [ ] Cash flow statement (requires a reviewed cash-flow classification model).
- [x] Owner/admin-only period close and reason-required reopen RPCs, with audit events and a close guard for unresolved draft/approved entries.

## Phase 3 — Documents and AI assistance
- [x] Define safe multi-agent orchestration, specialist roles, evidence requirements, approval gates, and provider/privacy constraints (`docs/AI_AGENT_ORCHESTRATION.md`).
- [x] Typed agent contracts and deterministic local intent routing endpoint (no external model provider); automated backend checks passed (64 tests).
- [ ] Document upload and metadata.
- [ ] OCR and extraction pipeline.
- [ ] AI journal suggestions with evidence, confidence, and human review.
- [ ] Knowledge retrieval with sourced Egyptian accounting/tax references.

## Phase 4 — Product experience and pilot readiness
- [x] Initial Arabic RTL Next.js app shell, Supabase email/password auth, protected dashboard, organization/company management.
- [x] Chart-of-accounts list/create and posted-only trial-balance screen.
- [x] Accounting-period list/create and two-line journal draft form with live debit/credit validation (draft only; approval and posting remain separate).
- [x] Income statement and balance sheet report filters and totals.
- [x] Journal entry list, separate approval/posting actions, and linked reversal-draft form.
- [x] Accounting-period close and reason-required reopen controls in the UI.
- [ ] English LTR locale and company switcher polish.
- [x] Journal approval/posting queue, reversal draft controls, and income statement/balance sheet reports UI.
- [x] Organization member listing, role changes, and removal controls in the Arabic dashboard (owner/admin authorization enforced by database RPCs).
- [ ] Email invitations and acceptance flow (requires secure Auth Admin integration).
- [x] Live RLS policy inventory and security-advisor review (not an end-to-end isolation test).
- [ ] Hosted cross-tenant tests using synthetic identities.
- [ ] Synthetic-data end-to-end tests and independent security review.
- [ ] Backup/restore, monitoring, and operational runbooks.
- [ ] Pilot with professional accounting review.

## Current status and limitations

The development Supabase project has the core accounting tables, RLS, restricted Data API grants, organization/company/account/period RPCs, journal draft/approval/posting routines, immutability triggers, and posted-only reporting views. Security advisors previously returned no lints; rerun them after subsequent database changes.

The journal workflow, reversal, financial statement, period-control, and membership-administration SQL are now recorded in the repository as additive source files. An initial Next.js 16 frontend has been added with Supabase SSR session handling, Arabic login/signup, protected dashboard, organization/company management, chart-of-accounts management, trial balance, accounting periods, journal draft creation with client-side balance checks, journal approval/posting queue, reversal draft form, and income statement/balance sheet report filters. Frontend dependency versions are pinned with a committed npm lockfile; the frontend typecheck/build workflow has passed with the accounting screens, journal queue, reversal form, and period controls. No frontend deployment has been performed. Member listing/role/removal API routes, authorization RPCs, audit events, and Arabic dashboard controls have been added. The frontend typecheck and production build passed for the member-management UI; backend checks also passed. A live Supabase catalog review verified RLS on all nine exposed application tables and membership-scoped SELECT policies; security checks returned no issues. See `docs/TENANT_ISOLATION_REVIEW.md`. This does not replace two-identity end-to-end isolation tests. Period close/reopen API routes and request-validation tests have been added; their GitHub Actions checks are running. Income statement and balance sheet API routes and automated request/aggregation tests have been added; their GitHub Actions checks are running. The reversal API route and request-validation tests have been added; its GitHub Actions checks are currently running. The original hosted project was built iteratively, so a clean-room rebuild from the repository and hosted end-to-end tenant-isolation tests are still required before production. GitHub Actions backend checks have passed through the general-ledger milestone. No live customer data has been inserted. The application is not deployed, and no paid infrastructure should be provisioned without explicit approval.
