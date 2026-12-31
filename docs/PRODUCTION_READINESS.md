# ACCOUNTANT AI — Production Readiness

## Current delivery state

The integrated accounting workflow stack is now merged into `main` as of 2026-12-31. It is a substantial development milestone with clean-room database, application, security, and synthetic end-to-end validation. It is **not a production deployment**: the frontend and backend do not have a verified public production deployment, and the active Supabase project remains a development environment.

## Implemented development capabilities

- Arabic RTL Next.js application, authentication, protected dashboard, organization/company management, membership roles, invitations, and invitation acceptance bound to the authenticated user's verified email.
- Core accounting: chart of accounts, periods, journals, independent approval, posting, reversal, period close/reopen, trial balance, general ledger, income statement, and balance sheet.
- Customer/supplier master data and commercial invoice drafts with audited editing, approval, journal-draft generation, and controlled voiding. Invoice approval and journal approval/posting remain separate actions.
- AR/AP control-account mappings, receivables/payables, settlement records, allocations, receipts/payments, aging, credit/debit notes, and payment lifecycle/reversal safeguards.
- Bank reconciliation, clearing protections, inventory foundation, moving weighted-average costing, valuation, and controlled inventory reversals.
- Monthly budgets, independent approval, and posted-ledger budget-versus-actual reporting.
- Fixed-asset register, straight-line depreciation controls, GL integration, and reversal safeguards.
- Cash-movement reporting from posted ledger activity. This is direct cash movement analysis, not a complete statutory cash-flow statement.
- Company-configured tax codes and commercial invoice tax snapshots. Tax rates are not hard-coded as statutory advice.
- ETA issuer/receiver/item/unit/tax master-data mappings, approval, PreProd schema synchronization, and read-only invoice preflight history. ETA evidence writes use a server-only trusted path; authenticated clients cannot forge schema provenance or preflight success. The product does not submit invoices to ETA or file statutory returns.
- Private document storage, reserved-path upload rules, server-side file signature/size/digest verification, verified-only reads, audited short-lived signed downloads, review-first extraction persistence, and human review decisions. Signed download URLs include the public Storage gateway prefix.
- Spreadsheet-safe CSV exports, audit events, tenant-scoped RLS, restricted Data API grants, and backend/Edge Function protections.

## Verified validation on main

Main commit: `7cf591c1ae90fe5449926c5fb14e33d04a6960a9`.

The exact main push completed successfully for:
- Backend checks and container build.
- Frontend dependency audit, TypeScript checks, and production build.
- Edge Function tests and type checks, including organization invitation handlers.
- CodeQL for Python and JavaScript/TypeScript.
- Clean-room Supabase migration rebuild and database security assertions: **27 SQL test files, 579 assertions, all passed**.
- Local two-tenant source-document Storage E2E: synthetic metadata creation, reserved-path upload, pending-object denial, verification, tenant-isolated read, signed download, and audit event. A second tenant was denied access to the first tenant's metadata and object.

The source-document E2E test initially found a missing `/storage/v1` prefix in signed download URLs. The URL builder was corrected, unit regression coverage was added, and the local E2E passed on both the PR and main.

## Remaining before a controlled pilot

1. **Hosted end-to-end security matrix:** run the full two-tenant API and Storage matrix against a dedicated hosted staging environment, including direct database access, upload/list/read, pending-file verification, signed downloads, overwrite/delete restrictions, and cross-tenant denial. Local synthetic E2E is not a substitute for hosted staging.
2. **Document safety:** add antivirus scanning and deep PDF/image parsing. Current signature, size, and digest checks do not prove a file is malware-free.
3. **OCR and extraction:** select an approved OCR provider, configure server-side credentials and allowlisted HTTPS adapter, validate Arabic/English/mixed and scanned/digital invoice accuracy, and review privacy terms, retries, and cost.
4. **AI provider and knowledge base:** connect an approved model provider; add sourced Egyptian accounting/tax references, retrieval evaluation, prompt-injection defenses, and human approval gates. No external model provider is currently configured.
5. **Accounting/statutory completeness:** obtain qualified Egyptian accounting/tax review for tax classifications, ETA mapping and invoice rules; complete statutory cash-flow modeling and remaining scope such as FX, payroll, branch accounting, and any required cost-accounting workflows.
6. **Localization:** complete English LTR, country/currency configuration, and broader locale-specific validation.
7. **Operational readiness:** configure and rehearse backups/restore, monitoring, alerting, log retention, incident response, rate limits, load/performance, and recovery objectives. The operator procedure is documented in `docs/OPERATIONS_RUNBOOK.md`; the controls remain unconfigured/unrehearsed.
8. **Independent review and pilot:** complete independent application-security, tenant-isolation, and accounting-control reviews, then run a synthetic-data pilot with a professional accountant.
9. **Production deployment:** configure production secrets, Auth email/SMTP, redirect allowlists, API CORS, domains, hosting, backups, deployment pipelines, and recurring-cost controls. The backend Dockerfile is a packaging artifact, not a running API service.

## Deployment and data boundary

- No production frontend/backend deployment is verified.
- No production Supabase project was changed as part of this integration.
- `SUPABASE_SERVICE_ROLE_KEY` is a server-only setting required for trusted ETA evidence writes; it must never be exposed to frontend builds or clients.
- The repository remains public for development and must be made private before production.
- Do not put real company books, payroll files, identity documents, tax submissions, or payment credentials into this development environment.
- Do not use this build as the sole accounting system or file statutory returns without professional review.

## Release decision

**Not production-ready.** The core development feature stack is integrated and validated on `main`, but hosted staging, external providers, independent review, operational controls, and production deployment remain release gates.
