# Tenant Isolation Review

Review date: 2026-12-16  
Environment: Supabase development project  
Scope: exposed `public` tables, source-document metadata, Storage policies, synthetic tenant reads, and current Supabase advisor results.

## Verified database state

A live catalog query confirmed that all ten application tables in the exposed `public` schema have row-level security enabled:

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

Each table currently has a SELECT policy. For organization-owned records, the policy checks for a matching row in `organization_members` where `user_id = auth.uid()` and the organization IDs match. The `organization_members` policy restricts a user to reading their own membership rows.

The API uses the verified caller's Supabase access token for PostgREST/RPC requests. Data API table privileges are intentionally restrictive: authenticated table access is read-only, anonymous table access is revoked, and write workflows are routed through narrowly scoped database functions. Sensitive membership administration functions check the caller's membership role and write audit events.

The private `accounting-documents` bucket has Storage RLS enabled. INSERT is limited to the exact pending path reserved by a metadata row created by the authenticated uploader. SELECT is limited to that uploader while the object is pending verification. Verified documents are not directly readable through the browser Storage API; the authenticated download Edge Function checks document metadata through the caller's RLS context, enforces payroll-role restrictions, then issues an audited signed URL valid for 60 seconds. No client update, delete, or upsert policy is defined. A hosted negative test confirmed an unauthenticated guessed-path upload is rejected.

## Synthetic tenant test performed

A hosted development transaction created two synthetic Auth users, two organizations, and two companies. While assuming each synthetic user's authenticated database role and JWT claims, the test confirmed:

- Tenant A sees only its own organization and company.
- Tenant B sees only its own organization and company.
- Tenant B's attempt to create a company inside Tenant A's organization is rejected by the database authorization function.

All synthetic fixtures were rolled back. No customer data was used and no test rows were retained.

The pgTAP suite now runs against a clean local Supabase database in GitHub Actions. The latest clean-room run applied all seven migrations and passed all 18 assertions across three test files, covering the security baseline, synthetic two-tenant visibility and RPC denial, payroll download restrictions, and signed-URL expiry. This does not replace hosted end-to-end Storage/API tests.

The Supabase security, performance, and health advisor checks completed with no reported findings.

## Important limits

These checks are meaningful evidence, but they are not a complete adversarial security review. They do not yet test every API route, view, RPC, source-document category, membership-removal/session edge case, or every direct Storage action with two real authenticated sessions.

Before any production pilot, run the automated pgTAP suite successfully and add hosted end-to-end tests for two synthetic identities across direct Data API calls, journal workflows, document upload/read/list/download, overwrite denial, and membership removal. Do not use real customer data for these tests.

The development project was assembled iteratively. A clean-room migration workflow is now in the repository; its first migration-only run passed, while the expanded run including the new pgTAP security assertions is still pending validation.
