# Tenant Isolation Review

Review date: 2026-12-15  
Environment: Supabase development project  
Scope: exposed `public` tables, row-level security policy inventory, and current security advisor result.

## Verified database state

A live catalog query confirmed that all nine application tables in the exposed `public` schema have row-level security enabled:

- `organizations`
- `organization_members`
- `companies`
- `branches`
- `accounts`
- `accounting_periods`
- `journal_entries`
- `journal_entry_lines`
- `audit_events`

Each table currently has a SELECT policy. For organization-owned records, the policy checks for a matching row in `organization_members` where `user_id = auth.uid()` and the organization IDs match. The `organization_members` policy restricts a user to reading their own membership rows.

The API uses the verified caller's Supabase access token for PostgREST/RPC requests. Data API table privileges are intentionally restrictive: authenticated table access is read-only, anonymous table access is revoked, and write workflows are routed through narrowly scoped database functions. Sensitive membership administration functions check the caller's membership role and write audit events.

The Supabase security issue check completed on the review date with no reported security issues.

## Important limits

This is a catalog/policy review, not a full adversarial tenant-isolation test. It does not prove that every API route, view, RPC, storage bucket, or future schema change is free from cross-tenant access.

Before any production pilot, add automated tests with at least two synthetic users in separate organizations. Verify that user A cannot read or mutate user B's organization, companies, accounts, periods, journal entries, journal lines, or audit events, including through direct Data API calls and every RPC. Also test membership removal and token/session behavior. Do not use real customer data for these tests.

The current development project was assembled iteratively. A clean-room rebuild from a versioned migration chain and a separate end-to-end isolation test remain outstanding.
