# Database setup

## Source files and clean-room migrations

The maintained, ordered Supabase CLI migration chain is in `supabase/migrations/`:

1. `20261216000100_core_schema.sql` — core tenant/accounting tables, RLS policies, restricted Data API grants, organization/company/account/period RPCs, and posted-only reporting views.
2. `20261216000200_journal_workflow.sql` — transactional journal draft creation, independent approval, posting, audit events, and immutability triggers.
3. `20261216000300_journal_reversal.sql` — one-time reversal draft creation, linked to the original posted entry.
4. `20261216000400_financial_statements.sql` — posted-only income statement and balance sheet RPCs.
5. `20261216000500_accounting_period_controls.sql` — owner/admin period close and reason-required reopen operations.
6. `20261216000600_membership_admin.sql` — owner/admin member listing, role changes, and removal.
7. `20261216000700_document_intake.sql` — tenant-scoped document metadata, private Storage bucket and policies, trusted upload finalization, and audited signed-download RPCs.

The older `database/*.sql` files remain readable source references. The timestamped files are the ordered migration history used by the Supabase CLI and CI. When changing the database, create a new timestamped migration; do not edit an already-applied migration.

To validate a clean local database (Docker and Supabase CLI required):

```bash
supabase start
supabase db reset --local
supabase stop --no-backup
```

GitHub Actions runs the same clean-room reset and then executes the pgTAP suite whenever migrations, tests, or Supabase configuration change. The database tests check RLS/grants, private document storage, service-role-only finalization, and synthetic two-tenant read/write isolation; all fixtures are rolled back. The hosted development project was originally provisioned iteratively; this CI check is the reproducibility test for new clean installs and does not reset or alter the hosted project.

## Scope

Organizations, memberships, companies, branches, accounting periods, accounts, journal entries and lines, source-document metadata and audit events, trial balance, and general ledger.

## Security model

- RLS is enabled on exposed application tables.
- Tenant reads are membership-scoped; payroll-support metadata is restricted to owner/admin/accountant.
- Browser-facing table privileges are read-only; writes use authenticated API/RPC operations with explicit organization-role checks.
- Privileged implementations live in the non-exposed `private` schema; public RPC wrappers are SECURITY INVOKER.
- Never expose service-role, secret, or database-owner credentials to a browser.
- The `accounting-documents` bucket is private, limited to PDF/JPEG/PNG and 15 MiB. INSERT is allowed only at the exact pending metadata path for its uploader. A pending object can be read only by its uploader for verification. Verified documents are downloaded through a short-lived signed URL issued by an authenticated Edge Function; direct browser reads are not granted. No client UPDATE, DELETE, or upsert policy is defined.

## Journal workflow guarantees

- Draft creation validates 2–500 lines, active same-company accounts, open period/date, one-sided positive line amounts, at most four decimal places, and balanced non-zero totals.
- Entry number allocation is serialized by locking the company row.
- A creator cannot approve their own entry.
- Posting requires approval, an open period, active accounts, and balanced totals.
- Posting and its audit event occur in one database transaction.
- Posted headers and lines are immutable. Corrections use a separate linked reversal draft, which must pass independent approval and posting.

## Document workflow guarantees and limits

- Metadata creation derives organization identity from the company row and the authenticated caller's membership; the client cannot choose an organization ID or storage path.
- Only owner, admin, and accountant roles can create metadata and upload.
- The private bucket accepts PDF, JPEG, and PNG up to 15 MiB. The server-side verifier checks the reserved path, uploader identity, actual size, file signature, and SHA-256 before atomically marking the document uploaded and writing an audit event.
- Invalid files are deleted where possible or quarantined and hidden from download. Download links expire after 60 seconds and their issuance is audited.
- Signature checks are not antivirus scanning, deep format parsing, OCR, or accounting extraction. Do not treat a verified file as malware-free.
- A live end-to-end test with two synthetic identities, including a cross-tenant negative test, is still required.

## Verification and rollout

- GitHub Actions checks backend tests and Docker image build, frontend type-check/build, and Edge Function tests/type-check.
- The database migration workflow starts a clean local Supabase stack and applies the complete migration chain.
- Supabase security, performance, and health advisors must be checked after schema changes.
- Hosted two-identity tenant-isolation tests, backup/restore rehearsal, monitoring, incident runbooks, and independent security/accounting review remain required before production.
- Do not use real customer data during development. Do not deploy paid infrastructure without explicit owner approval.
