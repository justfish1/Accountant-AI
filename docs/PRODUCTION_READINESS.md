# ACCOUNTANT AI — Production Readiness

## Current delivery state

The core commercial accounting stack and the cash-movement, company tax-code, commercial invoice tax, and ETA PreProd workflows are merged into `main` as of 2026-12-31. The PR #124 merge commit passed its main-commit Backend, Frontend, Database migration, CodeQL, and source-document end-to-end workflows. PR #127 was squash-merged as `81d98dea826c3fdfce588b8646b0c26365b931df`; its exact head passed Edge Function checks (two runs), Backend checks, CodeQL, and source-document end-to-end checks, and the post-merge workflow lookup confirmed those same checks completed successfully on the merge commit. After that documentation update, OCR extraction hardening was committed directly to `main`: bounded provider JSON parsing now rejects malformed Content-Length and invalid UTF-8; extracted monetary and quantity values must be exact decimal strings; reconciliation uses integer 1/10,000 units; and every populated monetary/line field must have matching evidence. The handler now uses the shared strict bounded JSON reader. Regression tests were added for these cases. Latest related commits: `96bc216fee24253a1301e338bf1dda58e6927cf8`, `385c66e83cf98259d35ae4a406adc036d623530f`, `2b4036282eabda43f229703f1fc9531a6eecf4ef`, and `897da498e958d45e3e483049b71cc0b7f792d058`. The external AI provider adapter was then hardened independently: it now streams responses with a 1 MiB cap, rejects malformed or oversized declared lengths, and strictly decodes UTF-8 before parsing. Regression tests cover oversized declared lengths, streamed over-limit bodies, and invalid UTF-8; the final invalid-byte fixture was corrected to contain actual invalid UTF-8 bytes in commit `51d9f8907e9a8d4f4e0973b68d9bdb0bdbc44b15`. GitHub Actions exposed two regression-test failures in the new OCR validation coverage: one older contract fixture omitted evidence for newly mandatory subtotal/tax fields, and one handler test inspected the database RPC's returned row as though it contained the extraction payload (the RPC input is the correct assertion point). Both test defects were corrected in commits `485f22b621672786964038ae6d7e739dda677fdf` and `e426ea1b30465a55fa90a91d1b8d7871e6ba06bd`. All five applicable GitHub Actions checks on corrective commit `e426ea1b30465a55fa90a91d1b8d7871e6ba06bd` have now completed successfully: both Edge Function checks, Backend, CodeQL (Python and JavaScript/TypeScript), and source-document end-to-end. The two Edge Function checks include extraction contract tests, invoice extraction handler integration tests, document verification/invitation checks, journal CSV checks, and Edge Function type-checking. The README and production-readiness documentation describe the implemented scope and release gates. This remains a development integration, not a production deployment.

## Implemented capabilities on main

- Arabic RTL Next.js application, email/password authentication, protected dashboard, organization/company management, member roles, and secure organization invitations/acceptance bound to the authenticated user's verified email.
- Core accounting: chart of accounts, periods, journals, independent approval, posting, reversal, period close/reopen, trial balance, general ledger, income statement, and balance sheet.
- Customer/supplier master data and commercial invoice drafts with audited editing, approval, configurable tax calculation snapshots, journal-draft generation, and controlled voiding. Invoice approval and journal approval/posting remain separate actions.
- AR/AP control-account mappings, receivables/payables, settlement records, allocations, receipts/payments, aging, credit/debit notes, and payment lifecycle/reversal safeguards.
- Bank reconciliation and clearing protections.
- Inventory foundation, moving weighted-average costing, valuation, and controlled inventory reversals.
- Monthly budgets, independent approval, and posted-ledger budget-versus-actual reporting.
- Fixed-asset foundation, depreciation-period controls, GL integration, and reversal safeguards.
- Direct cash-movement analysis from posted journals, with explicit company account classifications. This is not a complete statutory cash-flow statement.
- Company-configured tax codes, effective dates, input/output tax accounts, and immutable invoice tax snapshots. Statutory rates are not assumed or hard-coded.
- ETA issuer/receiver/item/unit/tax mappings, approval workflow, authenticated ETA PreProd document-schema synchronization, schema validation, and read-only invoice preflight history.
- ETA evidence persistence is restricted to server-role RPCs. Authenticated clients cannot directly invoke trusted schema/preflight evidence writes. Backend verifies the caller and membership before using server-only credentials.
- Private document storage, reserved-path upload rules, server-side signature/size/digest verification, verified-only reads, audited short-lived signed downloads, review-first extraction persistence, and human review decisions.
- Spreadsheet-safe CSV exports, audit events, tenant-scoped RLS, restricted Data API grants, and backend/Edge Function protections.

## Verified validation

The pre-merge PR #124 head `24c1d77124e7e39df409457749a4cfc6cf8109b2` passed:
- Backend: **323 tests passed**.
- Clean-room database: **35 SQL test files, 691 assertions, all passed**.
- Frontend: production compile succeeded; dependency audit and type checks passed.
- CodeQL for Python and JavaScript/TypeScript.
- Local synthetic source-document two-tenant Storage E2E.

PR #124 was squash-merged into main as commit `18329813f8e5c7e54506b70ab957df85217d8d68`. Its main-commit workflows were checked: Backend, Frontend, Database migration checks, CodeQL, and Source document end-to-end all completed successfully. The later Supabase secret-key authorization fix at `c67265f46e07b49d8561493ce18be38b1520f3ad` also passed Backend and CodeQL. The database workflow was not triggered by that backend-only change because its path filter excludes unrelated files.

## Merged security hardening

PR #127 (`Harden source-document reads and Supabase service-key headers`) is now merged into `main` as `81d98dea826c3fdfce588b8646b0c26365b931df`. Its exact head `5bd600ebf2b04422c8ee9c98819db4555b97ee36` passed Edge Function checks (two runs), Backend checks, CodeQL, and source-document end-to-end checks before merge. The merge added shared Supabase service-header handling, bounded streaming reads for verification and invoice extraction, and request timeouts. Post-merge CI on the merge commit has completed successfully for Backend, CodeQL, both Edge Function checks, and Source document end-to-end.

## Remaining before a controlled pilot

1. **Ongoing CI verification:** the PR #124 main merge commit passed clean-room migrations, backend, frontend, CodeQL, and local source-document E2E. The OCR corrective commit `e426ea1b30465a55fa90a91d1b8d7871e6ba06bd` also passed all five applicable checks (both Edge Function runs, Backend, CodeQL, and source-document E2E). Continue checking the applicable workflows for subsequent main commits; path-filtered workflows do not rerun when their inputs have not changed.
2. **Hosted end-to-end security matrix:** run the full two-tenant API and Storage matrix against a dedicated hosted staging environment, including direct database access, upload/list/read, pending-file verification, signed downloads, overwrite/delete restrictions, and cross-tenant denial. Local synthetic E2E is not a substitute for hosted staging.
3. **Document safety:** add antivirus scanning and deep PDF/image parsing. Current signature, size, and digest checks do not prove a file is malware-free.
4. **OCR and extraction:** select an approved OCR provider, configure server-side credentials and allowlisted HTTPS adapter, validate Arabic/English/mixed and scanned/digital invoice accuracy, and review privacy terms, retries, and cost.
5. **AI provider and knowledge base:** connect an approved model provider; add sourced Egyptian accounting/tax references, retrieval evaluation, prompt-injection defenses, and human approval gates. No external model provider is currently configured. The provider adapter now reads response bodies through a bounded stream (1 MiB maximum), rejects malformed or oversized declared lengths, and strictly decodes UTF-8 before JSON parsing; regression coverage is running in the latest Backend and CodeQL workflows.
6. **Accounting/statutory completeness:** obtain qualified Egyptian accounting/tax review for tax classifications, ETA mappings and invoice rules; complete statutory cash-flow modeling and remaining scope such as FX, payroll, branch accounting, and any required cost-accounting workflows.
7. **Localization:** complete English LTR, country/currency configuration, and broader locale-specific validation.
8. **Operational readiness:** configure and rehearse backups/restore, monitoring, alerting, log retention, incident response, rate limits, load/performance, and recovery objectives. The operator procedure is documented in `docs/OPERATIONS_RUNBOOK.md`; the controls remain unconfigured/unrehearsed.
9. **Independent review and pilot:** complete independent application-security, tenant-isolation, and accounting-control reviews, then run a synthetic-data pilot with a professional accountant.
10. **Production deployment:** configure production secrets, Auth email/SMTP, redirect allowlists, API CORS, domains, hosting, backups, deployment pipelines, and recurring-cost controls. The backend Dockerfile is a packaging artifact, not a running API service.

## Deployment and data boundary

- No production frontend/backend deployment is verified.
- No production Supabase project was changed as part of this integration.
- `SUPABASE_SERVICE_ROLE_KEY` is a server-only setting required for trusted ETA evidence writes; it must never be exposed to frontend builds or clients.
- ETA PreProd client credentials are server-only and must be configured only in a secure backend secret manager. No ETA submission endpoint is implemented; preflight is read-only and never signs or submits a document.
- The repository remains public for development and must be made private before production.
- Do not put real company books, payroll files, identity documents, tax submissions, or payment credentials into this development environment.
- Do not use this build as the sole accounting system or file statutory returns without professional review.

## Release decision

**Not production-ready.** The feature stack is integrated in source control. Hosted staging, external providers, independent review, statutory accounting validation, operational controls, and production deployment remain release gates.
