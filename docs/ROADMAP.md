# Delivery Roadmap

## Phase 0 — Foundation
- [x] Confirm repository and branch access.
- [x] Add product, architecture, security, and roadmap documentation.
- [x] Add initial PostgreSQL schema design with tenant-scoped relationships and RLS.
- [x] Add deterministic journal-line validation helper and unit test cases.
- [x] Add GitHub Actions workflow to run backend tests on pushes and pull requests.
- [ ] Confirm hosting/database organization, region, and costs before provisioning.

## Phase 1 — API and identity
- [x] Minimal FastAPI health endpoint.
- [ ] Authentication integration and server-side token verification.
- [ ] Organization/company membership provisioning.
- [ ] Apply schema to a disposable development database.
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

> Status note: the SQL is a design baseline in the repository; it has not been applied to a hosted database. CI is configured, but the first GitHub Actions run has not yet been verified.
