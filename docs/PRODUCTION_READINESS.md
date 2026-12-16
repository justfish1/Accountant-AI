# ACCOUNTANT AI — Production Readiness

## Current delivery state

The repository contains a working development foundation, not a finished production accounting platform. The frontend and backend have not been deployed as a public application. The Supabase development project is active, and the private document verification, download, and review-first invoice extraction Edge Functions are deployed.

## Implemented development capabilities

- Arabic RTL Next.js application with email/password sign-in, signup, password recovery, protected dashboard, and baseline browser security headers.
- Organization/company management, member roles, chart of accounts, accounting periods, journal drafts, independent approval, posting, reversal drafts, period close/reopen, trial balance, general ledger, income statement, and balance sheet.
- Customer/supplier master data and a database-only foundation for sales invoice and purchase bill drafts, with tenant-scoped read policies, role-gated creation, validated partner/account types, exact four-decimal line totals, and audit events. Commercial invoice API/UI, tax, approval, journal integration, receivables/payables settlement, and aging are not yet implemented.
- Multi-line journal entry UI with 2–500 lines and exact four-decimal client totals; backend remains authoritative.
- FastAPI authentication, tenant-scoped API foundation, and baseline security response headers.
- Supabase PostgreSQL tenant schema, RLS, restricted Data API grants, accounting RPCs, audit events, and posted-entry immutability.
- Private document bucket, exact-path upload RLS, browser upload UI, server-side signature/size/SHA-256 verification with current membership re-check, service-role-only atomic status/audit finalization, verified-only authenticated reads, and audited 60-second signed download links. A review-first invoice extraction Edge Function is now deployed; it rechecks tenant membership, source status/path/digest, calls only an explicitly configured HTTPS OCR adapter, validates provider output, stores append-only evidence, and never posts accounting entries. The dashboard can start extraction, display saved attempts and evidence, request a separate AI journal proposal, and record accepted/corrected/rejected human review decisions through an audited append-only RPC. Corrected/rejected decisions require reviewer notes; the database independently checks that correction provenance exactly matches changed fields, rejects unsupported or malformed corrected fields, and assigns reviewer identity, sequence, and timestamp server-side even for direct table writes; the review RPC runs as invoker under accounting-member RLS rather than SECURITY DEFINER; none of these actions posts a journal.
- Backend unit/API tests and Docker image build; frontend typecheck/build; Deno Edge Function tests/type-check; npm and pip dependency audits; CodeQL scans for TypeScript/Python; and weekly Dependabot update checks.
- Hosted synthetic SQL integration checks for independent journal approval/posting/reversal, posted-entry immutability, period close/reopen, posted-only financial statements with fiscal-year and prior-period earnings treatment, document finalization/audit idempotency, and tenant/role-scoped Storage RLS. These are database-level checks, not full browser/API end-to-end coverage.
- Latest Supabase security and health advisors returned no findings. The performance advisor reports 15 unused-index INFO notices on the low-volume development project; indexes are retained pending real workload and query-plan analysis.

## Required before a controlled pilot

1. **End-to-end security tests:** two synthetic identities in separate organizations must test direct database reads/writes, Storage upload/list/read, pending-file verification, signed download issuance, payroll restrictions, overwrite denial, and cross-tenant denial.
2. **Document safety:** add antivirus scanning and deep PDF/image parsing. Current checks validate size, signatures, and hash only; they are not malware scanning or proof of safe document contents.
3. **OCR and extraction:** the isolated extraction endpoint and review-first persistence are implemented and deployed, but no OCR provider/adapter or credentials are configured. Select and contract an approved provider, validate Arabic/English/mixed and scanned/digital invoice accuracy, test privacy terms and retries, validate the new human correction/review workflow end-to-end, and run representative-document integration before pilot.
4. **AI provider and knowledge base:** connect an approved model provider, add sourced Egyptian accounting/tax references, retrieval evaluation, prompt-injection defenses, and human approval gates. No external model provider is connected.
5. **Accounting scope:** complete and test accounts receivable/payable, sales, purchases, inventory, fixed assets, payroll, tax workflows, cost accounting, budgeting, cash flow, and branch-level accounting. Agent contracts and routing are not equivalent to these finished modules.
6. **Localization and statutory coverage:** add complete English LTR, country/currency configuration, Egyptian tax and e-invoicing workflows, and reviewed accounting rules. Obtain review from qualified Egyptian accounting/tax professionals.
7. **Database reproducibility:** an ordered Supabase migration chain and clean-room rebuild workflow are present; the clean-room rebuild of migrations 001–016 and all 80 pgTAP assertions passed on revision `df76bfbd6ce2a444f9613195c3b072fe8ea50cf1`. The invoice extraction, human review, correction-provenance, invoker-security, and reviewer-index migrations have been applied to the active development database and recorded as `20261216044849`, `20261216052015`, `20261216052017`, `20261216052201`, `20261216052237`, and `20261216052433`. A synthetic hosted-database transaction verified that valid correction provenance is accepted, incomplete/false changed-field declarations are rejected, and a non-member sees zero review rows. The hosted development database still has an incomplete baseline migration history; do not run `supabase db push` against it until a deliberate baseline reconciliation is completed.
8. **Operational readiness:** test backups and restore, monitoring, alerting, log retention, incident response, rate limits, load/performance, and recovery objectives. The operator procedure is documented in `docs/OPERATIONS_RUNBOOK.md`; the controls themselves remain unconfigured/unrehearsed.
9. **Independent review:** complete application security review, tenant-isolation review, accounting control review, and a synthetic-data pilot with a professional accountant.
10. **Production deployment:** configure production secrets, auth email/SMTP, redirect URLs, API CORS, domains, hosting, backups, and deployment pipelines. Review actual recurring costs and obtain explicit approval before enabling paid resources.

## Deployment boundary

The backend Dockerfile is a packaging artifact; it is not a running API service. The Next.js app is not deployed and has no live preview URL. The invoice extraction Edge Function is deployed (version 8) to the active Supabase development project, and its tenant-scoped append-only persistence schema is applied. It remains unavailable until an operator configures the OCR adapter URL/key and exact approved adapter hostname (`INVOICE_OCR_ADAPTER_ALLOWED_HOST`), then sets the explicit external-processing approval flag after reviewing data-processing terms. Do not put real company books, payroll files, identity documents, tax submissions, or payment credentials into this development environment.

The GitHub repository is currently public for development and must be made private before production. A tracked-file review found only `.env.example` files and no secret-like files; repeat secret scans before every release.

## Release decision

**Not production-ready.** The current milestone is suitable for continued development and synthetic-data testing only. Do not use it as the sole accounting system, file statutory returns, or remove professional accounting review based on this build.
