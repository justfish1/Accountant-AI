# Database setup

The database source is split into a baseline and an additive journal workflow layer:

1. `schema.sql` — core tenant/accounting tables, RLS policies, restricted Data API grants, organization/company/account/period RPCs, and posted-only reporting views.
2. `journal_workflow.sql` — transactional journal draft creation, independent approval, posting, audit events, and database triggers that prevent mutation of posted entries.
3. `journal_reversal.sql` — one-time reversal draft creation for an original posted entry, with swapped debit/credit lines, an open-period check, and audit trail.
4. `financial_statements.sql` — posted-only income statement and balance sheet RPCs. The balance sheet includes current earnings so the accounting equation can be checked before year-end closing entries.
5. `accounting_period_controls.sql` — owner/admin-only period close and reason-required reopen operations, both audit-logged. Closing is blocked while draft or approved journal entries remain unresolved.
6. `membership_admin.sql` — owner/admin-only member listing, role changes, and removal with audit events. Owners cannot be modified or removed through this API; only owners can assign/remove admins.

Apply these files in the listed order to a disposable development project first. They are source artifacts; the hosted development project was originally provisioned iteratively, so treat a clean rebuild from these files as requiring verification before production use.

## Scope

Organizations, memberships, companies, branches, accounting periods, accounts, journal entries, journal lines, audit events, trial balance, and general ledger.

## Security model

- RLS is enabled on all exposed public tables.
- Tenant reads are membership-scoped.
- Browser-facing table privileges are restricted; authenticated users receive read-only table grants.
- Writes go through authenticated API/RPC operations with explicit organization-role checks.
- Privileged implementations live in the non-exposed `private` schema; public RPC wrappers are SECURITY INVOKER.
- Never expose service-role, secret, or database-owner credentials to a browser.

## Journal workflow guarantees

- Draft creation validates 2–500 lines, active same-company accounts, open period/date, one-sided positive line amounts, at most four decimal places, and balanced non-zero totals.
- Entry number allocation is serialized by locking the company row.
- A creator cannot approve their own entry.
- Posting requires approval, an open period, active accounts, and balanced totals.
- Posting and its audit event occur in one database transaction.
- Posted headers and their lines are immutable. A reversal is created as a separate balanced draft with debit/credit sides swapped, linked to the original, audit-logged, and limited to one reversal per original entry. It must pass the ordinary independent approval and posting workflow.

## Verification and rollout

- Verify RLS, grants, function execute privileges, triggers, and security advisors after applying.
- Run backend tests and hosted integration tests with synthetic identities and data.
- The hosted development project has been iteratively updated and checked; this repository now records the journal workflow SQL as a repeatable source file. A fully clean-room rebuild and end-to-end tenant-isolation test are still required before production.
- Do not use real customer data during development. Do not deploy paid infrastructure without explicit owner approval.
