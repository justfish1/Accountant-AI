# Organization invitations

This feature implements an email-based invitation lifecycle for organization membership.

## Trust boundaries and lifecycle

1. An authenticated owner or administrator submits an organization ID, email address, and permitted role to the `invite-organization-member` Edge Function.
2. The Edge Function verifies the caller's bearer token with Supabase Auth. It calls `create_organization_invitation` using the caller's JWT, so the database authorizes the current membership and role rather than trusting browser-supplied role claims.
3. The database creates a pending invitation with a seven-day expiry and writes an audit event. Invitation rows are not directly granted to `anon` or `authenticated`; owner/admin-only RPCs list and revoke them.
4. Only after the database authorizes and creates the invitation does the Edge Function call the Auth Admin invite endpoint with the server-only Supabase secret key. The browser never receives that key.
5. Supabase Auth sends its configured invitation email and redirects to `/accept-invitation?invitation_id=...`.
6. The acceptance RPC obtains the caller identity and verified email from `auth.users`. It locks the pending invitation, checks exact normalized email equality and expiry, creates the organization membership, consumes the invitation, and writes the acceptance audit event in one transaction.

## Role rules

- Owners can invite administrators, accountants, approvers, and auditors.
- Administrators can invite accountants, approvers, and auditors, but cannot grant or revoke administrator access.
- Other members cannot create, list, or revoke invitations.
- Owners cannot be invited as a role; the owner role is assigned only by organization creation.
- Pending invitations expire after seven days. A new invitation for an expired email first revokes the expired pending row.

## Required Edge Function configuration

Set these secrets in the Supabase Edge Function environment:

- `SUPABASE_URL`
- `SUPABASE_PUBLISHABLE_KEYS` (JSON object with a `default` key)
- `SUPABASE_SECRET_KEYS` (JSON object with a `default` key; server-only)
- `INVITATION_REDIRECT_URL` (for example, `https://app.example.com/accept-invitation`)

Add the exact redirect URL to Supabase Auth URL Configuration / Redirect URLs. Local development redirects for localhost and 127.0.0.1 are included in `supabase/config.toml`; production URLs must be explicitly configured in the hosted project. Do not put the secret key in any `NEXT_PUBLIC_*` variable.

The Auth email template must retain a working confirmation URL (normally `{{ .ConfirmationURL }}`). Configure a suitable SMTP provider and deliverability settings before relying on invitations; Supabase's built-in email provider has a low project-wide sending limit.

## Current limitations

- This flow uses Supabase Auth's invite-user endpoint. If the email already belongs to an existing confirmed Auth user, Auth may reject the invite; adding an already-registered user to another organization requires a separate authenticated existing-user invitation flow.
- Email delivery, hosted redirect allowlisting, and Auth template/SMTP configuration require operator setup and cannot be proven by deterministic repository tests.
- The Edge Function is implemented but has not been deployed. No hosted Supabase schema, secrets, Auth settings, or email configuration were changed by this PR.
- The SQL and handler suites verify database authorization, expiry, identity binding, and delivery rollback; they do not replace a live email/browser acceptance test with two independent accounts.
