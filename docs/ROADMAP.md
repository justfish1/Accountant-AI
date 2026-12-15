# Delivery Roadmap

## Phase 0 — Foundation
- [x] Confirm repository and branch access.
- [x] Add product, architecture, security, and roadmap documentation.
- [x] Provision Supabase development project in Frankfurt; initial quoted project cost was $0/month.
- [x] Apply initial PostgreSQL schema with tenant-scoped relationships and RLS.
- [x] Add covering indexes for foreign keys identified by the database advisor.
- [x] Restrict Data API grants: no anon table access, authenticated read-only grants, RLS enabled on all nine public tables.
- [x] Add deterministic journal-line validation helper and unit test cases.
- [x] Add GitHub Actions workflow to run backend tests on pushes and pull requests.
- [x] Verify CI runs for API validation and Supabase Auth foundation completed successfully.

## Phase 1 — API and identity
- [x] Minimal FastAPI health endpoint.
- [x] Deterministic journal validation endpoint (validation only; does not save or post).
- [x] Supabase Auth access-token verification delegated to the Auth user endpoint.
- [x] Authenticated identity endpoint exposing only the immutable Auth user ID.
- [x] Document server environment configuration; no service-role key is used by the auth foundation.
- [x] RLS-scoped API to list the authenticated user's organization memberships.\n- [x] Authenticated organization creation endpoint backed by a restricted RPC in a non-exposed schema.\n- [x] Atomic organization creation RPC; assigns the verified caller as owner only.\n- [x] Company creation RPC validates tenant membership and owner/admin role before inserting.\n- [x] Company creation restricted to organization owners/admins.\n- [ ] Membership invitation and role administration.
- [x] Automated API tests for membership filtering and fail-closed errors.\n- [ ] Tenant-isolation and RLS integration tests against the hosted database.

## Phase 2 — Accounting core
- [x] Journal-line shape and balanced-total validation helper.
- [x] Deterministic chart-of-accounts validation for unique codes, supported types, parent references, and hierarchy cycles.\n- [x] Deterministic accounting-period validation for date ranges and company-scoped overlap prevention.\n- [x] Authenticated company, chart-of-accounts, and accounting-period list/create API routes.\n- [x] Secure database RPCs for account and period creation, role-checked and audit-logged; period overlap is serialized per company.\n- [x] Journal draft creation validates balanced lines, active same-company accounts, and open period dates in one database transaction.\n- [x] Separate approver approval (creator cannot self-approve), controlled posting, audit events, and database immutability for posted entries.\n- [x] Posted-only trial balance view with security_invoker enabled and membership-scoped underlying RLS.\n- [x] Posted-only general ledger view and paginated, account-filterable API.\n- [ ] Reversal workflow.
- [ ] Journal draft API and transactional posting workflow.
- [ ] Approval workflow and immutable posted-entry corrections.
- [ ] General ledger and trial balance.

## Phase 3 — Documents and reporting
- [ ] Basic financial statements.
- [ ] Document upload and metadata.
- [ ] OCR/extraction pipeline.
- [ ] AI journal suggestions with evidence and human review.

## Phase 4 — Pilot readiness
- [ ] Arabic/English interface.
- [ ] Audit and security review.
- [ ] Synthetic-data end-to-end tests.
- [ ] Backup/restore and monitoring.
- [ ] Pilot with professional accounting review.

Deferred modules follow only after the core ledger is reliable.

> Status note: hosted development schema and grant hardening have been applied and checked. Supabase security advisors currently report no lints. API authentication and organization-listing tests pass in GitHub Actions; hosted end-to-end tenant-isolation tests remain outstanding. Organization onboarding API tests pass in CI; company-creation tests pass in CI; chart-of-accounts and accounting-period domain tests have been added; Company/account/period API tests passed in CI; journal workflow API tests passed; trial-balance and general-ledger API tests are running. Supabase security advisor currently reports no lints. No live company data has been inserted. Hosted API deployment and membership provisioning remain incomplete.
