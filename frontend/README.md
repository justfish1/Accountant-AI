# ACCOUNTANT AI Web

The frontend pins Next.js `16.5.2`; CI runs `npm audit --audit-level=high` before type-checking and building.

Next.js 16 App Router frontend with Arabic RTL layout, Supabase Auth, and a protected accounting workspace.

## Local setup

1. Copy `.env.example` to `.env.local`.
2. Set the Supabase project URL and **publishable** key only.
3. Set `NEXT_PUBLIC_API_BASE_URL` to the FastAPI origin.
4. From this folder run `npm ci`, then `npm run dev`.

## Supabase Auth email templates

The signup form redirects to `/auth/confirm`. Configure the Supabase **Confirm signup** email template to use:

    {{ .SiteURL }}/auth/confirm?token_hash={{ .TokenHash }}&type=email

For password recovery, configure the Supabase **Reset password** email template to use:

    {{ .SiteURL }}/auth/confirm?token_hash={{ .TokenHash }}&type=recovery

Add the local and production frontend callback URLs to the Supabase Auth redirect URL allowlist. The reset flow verifies the recovery token on the server, permits only the fixed `/reset-password` destination, then updates the password through the authenticated Supabase client. Configure the deployed frontend origin in the API's `FRONTEND_ORIGINS` setting.

## Current UI scope

- Email/password sign-in, signup, and password recovery.
- Protected dashboard using verified Supabase claims and cookie-based SSR sessions.
- Organization list/create, company list/create, and role-aware member administration.
- Chart of accounts list/create and posted-only trial balance.
- Accounting period list/create and balanced journal drafts with 2–500 lines and four-decimal precision.
- General ledger with account filtering and pagination.
- Income statement and balance sheet, including fiscal-year current earnings and prior-period earnings.
- Journal review queue with independent approval/posting actions and reversal draft creation.
- Period close and reason-required reopen controls.
- Audit event history.
- Source document metadata, reserved-path uploads, verification, and audited downloads.
- Responsive Arabic RTL shell with baseline browser security headers.

- Customer/supplier master data and Arabic RTL sales-invoice/purchase-bill draft workspace, including draft editing, voiding, independent approval, and linked journal-draft generation.
- Customer receipts and supplier payments workspace with explicit cash/bank account classification, invoice allocation, draft/approval/journal-draft lifecycle, posted-only balances, and aging buckets.
- Draft PR #49 adds a reversed-journal state to the payment register; allocations are released only after the linked reversal journal is posted. The current UI displays the payment journal as "قيد منشأ" until a separate journal-status indicator is available, and labels a posted reversal explicitly. This change remains under review and is not released.
- Credit/debit note workflows are under development in a stacked draft pull request and are not yet part of the released frontend.

The listed screens are connected to the development API, but this remains a development foundation: full browser/API end-to-end validation, malware scanning, OCR, production security review, statutory sign-off, and complete jurisdiction-specific accounting modules have not been completed. Do not use real customer books or production tax filings yet.
