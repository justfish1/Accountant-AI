# ACCOUNTANT AI — Production Readiness

## Current delivery state

The core commercial accounting stack is merged into `main` as of 2026-12-31. It has passed clean-room database, backend, frontend, Edge Function, CodeQL, and local synthetic Storage E2E validation. It is still a development milestone, not a production deployment: no verified public production frontend/backend is running, and the active Supabase project remains a development environment.

## Implemented capabilities on main

- Arabic RTL Next.js application, email/password authentication, protected dashboard, organization/company management, member roles, and secure organization invitations/acceptance bound to the authenticated user's verified email.
- Core accounting: chart of accounts, periods, journals, independent approval, posting, reversal, period close/reopen, trial balance, general ledger, income statement, and balance sheet.
- Customer/supplier master data and commercial invoice drafts with audited editing, approval, journal-draft generation, and controlled voiding. Invoice approval and journal approval/posting remain separate actions.
- AR/AP control-account mappings, receivables/payables, settlement records, allocations, receipts/payments, aging, credit/debit notes, and payment lifecycle/reversal safeguards.
- Bank reconciliation and clearing protections.
- Inventory foundation, moving weighted-average costing, valuation, and controlled inventory reversals.
- Monthly budgets, independent approval, and posted-ledger budget-versus-actual reporting.
- Fixed-asset foundation, depreciation-period controls, GL integration, and reversal safeguards.
- Private document storage, reserved-path upload rules, server-side signature/size/digest verification, verified-only reads, audited short-lived signed downloads, review-first extraction persistence, and human review decisions. Signed download URLs include the public Storage gateway prefix.
- Spreadsheet-safe CSV exports, audit events, tenant-scoped RLS, restricted Data API grants, and backend/Edge Function protections.

## Validated feature branch not yet merged into main

The following additional work exists on the refreshed feature branch `feature/bank-reconciliation` / PR #27 and its stacked parents, but is not yet part of main:
- Direct cash-movement reporting from posted ledger activity.
- Company-configured tax codes and commercial invoice tax snapshots.
- ETA issuer/receiver/item/unit/tax master-data mappings, schema synchronization, and read-only invoice preflight history.
- Server-only trusted ETA evidence writes; authenticated clients cannot forge schema provenance or preflight success.

These features require exact-head parent-integration CI and merge before they can be described as part of main. ETA preflight does not submit invoices or file statutory returns. The direct cash-movement report is not a complete statutory cash-flow statement.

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

1. **Parent integration:** finish exact-head CI and merge the cash-movement/tax/ETA feature branch (PR #27) into the main integration chain.
2. **Hosted end-to-end security matrix:** run the full two-tenant API and Storage matrix against a dedicated hosted staging environment, including direct database access, upload/list/read, pending-file verification, signed downloads, overwrite/delete restrictions, and cross-tenant denial. Local synthetic E2E is not a substitute for hosted staging.
3. **Document safety:** add antivirus scanning and deep PDF/image parsing. Current signature, size, and digest checks do not prove a file is malware-free.
4. **OCR and extraction:** select an approved OCR provider, configure server-side credentials and allowlisted HTTPS adapter, validate Arabic/English/mixed and scanned/digital invoice accuracy, and review privacy terms, retries, and cost.
5. **AI provider and knowledge base:** connect an approved model provider; add sourced Egyptian accounting/tax references, retrieval evaluation, prompt-injection defenses, and human approval gates. No external model provider is currently configured.
6. **Accounting/statutory completeness:** obtain qualified Egyptian accounting/tax review for tax classifications, ETA mappings and invoice rules; complete statutory cash-flow modeling and remaining scope such as FX, payroll, branch accounting, and any required cost-accounting workflows.
7. **Localization:** complete English LTR, country/currency configuration, and broader locale-specific validation.
8. **Operational readiness:** configure and rehearse backups/restore, monitoring, alerting, log retention, incident response, rate limits, load/performance, and recovery objectives. The operator procedure is documented in `docs/OPERATIONS_RUNBOOK.md`; the controls remain unconfigured/unrehearsed.
9. **Independent review and pilot:** complete independent application-security, tenant-isolation, and accounting-control reviews, then run a synthetic-data pilot with a professional accountant.
10. **Production deployment:** configure production secrets, Auth email/SMTP, redirect allowlists, API CORS, domains, hosting, backups, deployment pipelines, and recurring-cost controls. The backend Dockerfile is a packaging artifact, not a running API service.

## Deployment and data boundary

- No production frontend/backend deployment is verified.
- No production Supabase project was changed as part of this integration.
- `SUPABASE_SERVICE_ROLE_KEY` is a server-only setting required for trusted ETA evidence writes; it must never be exposed to frontend builds or clients.
- The repository remains public for development and must be made private before production.
- Do not put real company books, payroll files, identity documents, tax submissions, or payment credentials into this development environment.
- Do not use this build as the sole accounting system or file statutory returns without professional review.

## Release decision

**Not production-ready.** The core commercial accounting stack is integrated and validated on `main`, but hosted staging, the remaining tax/ETA/cash-movement integration, external providers, independent review, operational controls, and production deployment remain release gates.
