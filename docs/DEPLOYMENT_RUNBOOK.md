# Deployment Runbook

## Current deployment state

- Repository: `justfish1/Accountant-AI` (development source).
- Supabase development project: provisioned; document verification/download/extraction Edge Functions are deployed. Invoice extraction and human-review migrations 011–016 are applied; review RLS, invoker-secured RPC, audit, and append-only controls were verified against the hosted schema.
- Frontend: not deployed.
- Backend API: Docker image definition is present, but no backend service is deployed.
- External AI and OCR providers: disabled/unconfigured; no provider credentials or data-processing approval are configured. Invoice extraction remains safely unavailable until an approved HTTPS adapter, exact allowed hostname, credentials, and explicit data-processing approval are configured.
- No customer or production financial data may be entered until the production-readiness gates below are completed.

This runbook prepares deployment; it is not evidence of a live deployment.

## Frontend environment

Set these values in the frontend hosting platform:

- `NEXT_PUBLIC_SUPABASE_URL`: Supabase project URL.
- `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`: publishable key only.
- `NEXT_PUBLIC_API_BASE_URL`: public HTTPS URL of the deployed FastAPI backend.

Never set a Supabase secret/service-role key in a `NEXT_PUBLIC_*` variable.

## Backend environment

Set these values in the backend hosting platform's server-side environment/secrets:

- `SUPABASE_URL`: Supabase project URL.
- `SUPABASE_PUBLISHABLE_KEY`: publishable key used with the user's access token.
- `FRONTEND_ORIGINS`: exact comma-separated HTTPS frontend origins allowed by CORS.

The backend does not require a service-role key for its current user-scoped API routes. Do not add one unless a reviewed server-side operation requires it.

Build the API container from the repository root:

```bash
docker build -t accountant-ai-api ./backend
```

The image runs as a non-root user and exposes `/health` for host health checks.

## Supabase Auth settings

Before the first hosted login:

1. Set the Auth Site URL to the final frontend origin.
2. Add the final frontend origin and required callback paths to allowed redirect URLs.
3. Configure the confirmation email template to use:
   `{{ .SiteURL }}/auth/confirm?token_hash={{ .TokenHash }}&type=email`
4. Configure a production email delivery provider and test signup, confirmation, password reset, and expired-link behavior.
5. Confirm Edge Functions `verify-source-document`, `download-source-document`, and `extract-invoice-document` remain JWT-protected.

## Database migration note

The hosted development database was provisioned iteratively through reviewed SQL operations. Its migration history currently records the invoice extraction/review migrations 011–016, but the earlier core schema and migrations 001–010 have not been reconciled into the hosted history. Do not run `supabase db push` against the existing hosted project until its schema and migration history are deliberately reconciled. The local clean-room migration test is not a substitute for that reconciliation.

## Pre-production security gates

- Change the repository to private before any sensitive configuration or customer data is introduced.
- Complete browser-level tests with at least two independent synthetic organizations and roles.
- Test direct API and Storage requests for cross-tenant read/write, payroll restrictions, pending/rejected file visibility, and overwrite denial.
- Add malware scanning and deep file parsing before accepting untrusted customer files at scale.
- Establish tested backups, point-in-time recovery, restore rehearsals, monitoring, alerting, incident response, and retention policies.
- Obtain an independent security review and qualified accounting/tax review for the target jurisdiction.
- Verify legal, tax, payroll, and e-invoicing requirements against current official Egyptian sources before enabling statutory workflows.
- Keep AI disabled until the provider, budget, data region, retention/training terms, and explicit data-processing approval are documented.
- Do not enable automatic tax filing, bank transfers, autonomous posting, or autonomous period close.

## Cost and approval gate

Do not create or scale paid hosting resources until the user has seen the estimated monthly and usage-based cost and explicitly approved it. A successful build or a connected hosting account is not authorization to incur hosting charges.

## Go-live sequence

1. Complete the security and integration gates above.
2. Configure the frontend and backend environment variables in their respective hosting platforms.
3. Deploy the backend container and verify `/health`, authentication, CORS, and API access.
4. Deploy the frontend and verify signup/login, organization/company setup, journal draft/approval/posting, reports, document upload/verification/download, and audit history.
5. Confirm Supabase Auth redirect settings and email delivery using a test account.
6. Run a final smoke test with synthetic data, confirm backups/alerts, and obtain explicit production go-live approval.
