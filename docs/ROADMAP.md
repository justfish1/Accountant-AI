# Delivery Roadmap

## Phase 0 — Foundation
- [x] Confirm repository and branch access.
- [x] Add product, architecture, security, and roadmap documentation.
- [x] Provision Supabase development project in Frankfurt; initial quoted project cost was $0/month.
- [x] Apply initial PostgreSQL schema with tenant-scoped relationships and RLS.
- [x] Add covering indexes for foreign keys identified by the database advisor.
- [x] Add deterministic journal-line validation helper and unit test cases.
- [x] Add GitHub Actions workflow to run backend tests on pushes and pull requests.
- [x] Verify an initial GitHub Actions test run completed successfully.

## Phase 1 — API and identity
- [x] Minimal FastAPI health endpoint.
- [x] Deterministic journal validation endpoint (validation only; does not save or post).
- [ ] Authentication integration and server-side token verification.
- [ ] Organization/company membership provisioning.
- [ ] Automated tenant-isolation and RLS tests.

## Phase 2 — Accounting core
- [x] Journal-line shape and balanced-total validation helper.
- [ ] Chart of accounts and accounting-period API.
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

> Status note: the development database schema is applied and verified. The current journal-validation API change has a GitHub Actions run in progress; a previous CI run completed successfully. No live company data has been inserted.
