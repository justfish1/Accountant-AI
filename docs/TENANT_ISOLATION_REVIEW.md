# Tenant Isolation Review

Review date: 2026-12-18  
Environment: Supabase development project `ACCOUNTANT-AI` (`jsrlcrcullwzbrelkfit`, Frankfurt)  
Scope: live exposed-schema RLS and grants, source-document review policies, Storage controls, synthetic tenant tests, migration-history boundary, and Supabase advisor results.

## Verified live database state

A live catalog query on 2026-12-18 confirmed that all 12 ordinary application tables in the exposed `public` schema have row-level security enabled:

- `organizations`
- `organization_members`
- `companies`
- `branches`
- `accounts`
- `accounting_periods`
- `journal_entries`
- `journal_entry_lines`
- `audit_events`
- `source_documents`
- `source_document_extractions`
- `source_document_extraction_reviews`

Every table has a membership-scoped SELECT policy. For organization-owned records, the policy checks for a matching row in `organization_members` where `user_id = auth.uid()` and the organization IDs match. The `organization_members` policy restricts a user to reading their own membership rows. The source-document SELECT policy additionally restricts `payroll_support` records to owner, admin, and accountant roles.

The extraction-review table has a second, INSERT-only policy. It permits owner, admin, and accountant members of the same organization to insert review decisions. The database enforces review provenance and reviewer identity; the review records are append-only. The live grants query confirmed that `authenticated` has SELECT on the 12 application tables and INSERT only on `source_document_extraction_reviews`; it has no table UPDATE or DELETE grants. No `anon` table grants were returned. The read-only `trial_balance` and `general_ledger` views are also granted SELECT to `authenticated`.

The API uses the verified caller's Supabase access token for PostgREST/RPC requests. Write workflows are routed through narrowly scoped database functions or the specifically constrained invoice-extraction review INSERT path. Sensitive membership administration functions check the caller's membership role and write audit events.

## Document Storage controls

The private `accounting-documents` bucket has Storage RLS enabled. INSERT is limited to the exact pending path reserved by a metadata row created by the authenticated uploader. SELECT is limited to the uploader while the object is pending verification; verified documents are not directly readable through the browser Storage API. The authenticated download Edge Function checks document metadata through the caller's RLS context, enforces payroll-role restrictions, then issues an audited signed URL valid for 60 seconds. No client update, delete, or upsert policy is defined. Hosted synthetic tests cover reserved-path upload, overwrite/delete denial, verified-only reads, payroll restrictions, and cross-tenant denial.

## Synthetic tenant tests

A hosted development transaction created two synthetic Auth users, two organizations, and two companies. While assuming each synthetic user's authenticated database role and JWT claims, the test confirmed:

- Tenant A sees only its own organization and company.
- Tenant B sees only its own organization and company.
- Tenant B's attempt to create a company inside Tenant A's organization is rejected by the database authorization function.

All synthetic fixtures were rolled back. No customer data was used and no test rows were retained.

The clean-room migration workflow runs against a fresh local Supabase stack. PR #82's exact head passed the clean-room database checks with 345 assertions across 22 SQL test files, in addition to Backend and CodeQL checks. PR #83 adds commercial-invoice reversal cancellation. An earlier CI attempt for superseded head `b8cf8924ef9ea7d38f57cbc3f083fd3e34763b0d` was cancelled after the PR head advanced. The latest observed PR #83 head is `155cae0df9e899fd110bd52b3bff209b9f946c9a`; its fresh Backend, CodeQL, and clean-room checks were queued or running at the time of this review. Do not treat PR #83 as fully validated until all exact-head checks, especially clean-room migration, complete successfully.

These tests are not a substitute for hosted end-to-end Storage/API tests with two authenticated synthetic sessions.

## Supabase advisors

The live Supabase issue checks completed for security, performance, and health. No security or health findings were returned. The performance advisor returned 15 informational unused-index notices on this low-volume development project. Keep these indexes until representative workload and query-plan evidence supports a safe change; do not remove them solely to silence informational notices.

## Migration-history boundary

The active development project's migration history currently lists six later invoice-extraction/review migrations:

- `20261216044849`
- `20261216052015`
- `20261216052017`
- `20261216052201`
- `20261216052237`
- `20261216052433`

The hosted project was assembled iteratively and does not yet have a complete baseline history matching the repository's full ordered migration chain. Do not run `supabase db push`, apply the repository's entire baseline chain, or deploy the new reversal migrations to this hosted project until a deliberate baseline reconciliation and reviewed staging plan are complete. The clean-room CI database is separate from this hosted development project.

## Important limits and required work

These checks are meaningful evidence, but they are not a complete adversarial security review. They do not yet test every API route, view, RPC, source-document category, membership-removal/session edge case, or every direct Storage action with two real authenticated sessions.

Before any controlled pilot:

1. Add and run hosted end-to-end tests for two synthetic identities across direct Data API calls, journal workflows, document upload/list/read/download, overwrite denial, payroll restrictions, and membership removal/session behavior.
2. Complete browser/API signed-download and cross-tenant Storage integration coverage.
3. Keep malware scanning and deep PDF/image parsing as separate requirements; file signature and hash checks are not antivirus scanning.
4. Reconcile the hosted development migration baseline before applying repository migrations to that project.
5. Complete independent application-security and accounting-control review.

Do not use real customer data for these tests. The development project is not a production environment.
