# ACCOUNTANT AI Web

Next.js 16 App Router frontend with Arabic RTL layout and Supabase Auth.

## Local setup

1. Copy `.env.example` to `.env.local`.
2. Set the Supabase project URL and **publishable** key only.
3. Set `NEXT_PUBLIC_API_BASE_URL` to the FastAPI origin.
4. From this folder run `npm ci`, then `npm run dev`.

## Supabase Auth email confirmation

The signup form redirects to `/auth/confirm`. Configure the Supabase Confirm signup email template to use a token-hash URL:

    {{ .SiteURL }}/auth/confirm?token_hash={{ .TokenHash }}&type=email

Add local and production frontend URLs to Supabase Auth redirect URL allowlists. Configure the deployed frontend origin in the API's `FRONTEND_ORIGINS` setting.

## Current UI scope

- Email/password sign-in and signup.
- Protected dashboard using verified Supabase claims and cookie-based SSR sessions.
- Organization list/create and company list/create.
- Chart of accounts list/create and posted-only trial balance.
- Accounting period list/create and balanced two-line journal draft form.
- Income statement and balance sheet report filters.
- Journal review queue with independent approve/post actions and reversal draft creation.
- Period close and reason-required reopen controls.
- Responsive Arabic RTL shell.

The listed screens are connected to the development API, but this is still a development foundation: no independent end-to-end accounting validation, production security review, or statutory sign-off has been completed. Do not use real customer books or production tax filings yet.
