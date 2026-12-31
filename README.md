# ACCOUNTANT AI

Arabic-first, multi-company accounting platform under active development. Egypt is the first target market; additional jurisdictions are planned.

> **Release status: development integration — not production-ready.** Do not use this repository as the system of record for real books, statutory tax filings, payroll, payment credentials, identity documents, or customer data.

## Product principles

- Organization → Company → Branch tenancy, with company-scoped accounting data.
- Arabic RTL application first; English LTR and broader localization remain release work.
- Deterministic accounting rules and immutable posted-ledger history.
- AI-assisted proposals only; sensitive accounting actions require human review and approval.
- Independent approval and posting workflows for material accounting operations.
- Tenant isolation, audit history, least-privilege database access, and private document handling.

## Current implemented scope

The current `main` branch includes:

- **General ledger:** chart of accounts, accounting periods, journal drafts, independent approval, posting, reversal controls, period close/reopen, trial balance, general ledger, income statement, and balance sheet.
- **Commercial accounting:** customer/supplier master data, sales and purchase invoice drafts, configurable tax snapshots, credit/debit notes, receivables/payables, payment and receipt records, settlement allocations, and aging.
- **Banking:** bank reconciliation and clearing protections.
- **Inventory:** inventory foundation, moving weighted-average costing, valuation, and controlled quantity-adjustment reversals.
- **Fixed assets:** asset register, monthly depreciation controls, general-ledger integration, and reversal safeguards.
- **Planning and analysis:** monthly budgets, budget-versus-actual reporting, and posted-journal cash-movement analysis. Cash-movement analysis is not yet a complete statutory cash-flow statement.
- **Egypt integration foundation:** company-configured tax codes and ETA issuer/receiver/item/unit/tax mappings, authenticated PreProd schema synchronization, validation, and read-only invoice preflight. No ETA document submission endpoint is implemented.
- **Documents:** private source-document storage, server-side signature/size/digest verification, verified-only access, audited short-lived downloads, and review-first invoice extraction persistence.
- **Security:** tenant-scoped RLS, restricted Data API grants, role-gated server operations, audit events, and backend/Edge Function protections.

The list describes code integrated into source control. It does not imply that every workflow has been validated against a hosted staging tenant or approved for statutory use.

## Architecture

- Web: Next.js 16, React, TypeScript, Arabic RTL application.
- API: Python 3.12+, FastAPI, Pydantic.
- Data and authentication: PostgreSQL/Supabase with row-level security and authenticated organization membership.
- Edge Functions: Deno-based source-document verification, signed-download auditing, and review-first invoice extraction.
- AI: provider adapter and guarded proposal workflows exist in the codebase, but **no external model provider is currently configured**. Accounting calculations and posting controls must remain deterministic.
- Deployment: container and runbook assets are present; no production frontend/API deployment is verified.

## Repository guide

- `docs/PRODUCT_SPEC.md` — product scope and requirements.
- `docs/ARCHITECTURE.md` — system boundaries and data flow.
- `docs/SECURITY.md` — security controls and threat boundaries.
- `docs/ROADMAP.md` — delivery phases.
- `docs/PRODUCTION_READINESS.md` — verified delivery state and outstanding pilot/production gates.
- `docs/DEPLOYMENT_RUNBOOK.md` — deployment configuration and security gates.
- `docs/DOCUMENT_INTAKE_DESIGN.md` — private evidence upload, verification, and audited download controls.
- `backend/` — FastAPI service and accounting API.
- `frontend/` — Next.js web application.
- `supabase/functions/` — authenticated document and invoice-extraction Edge Functions.
- `supabase/migrations/` — database schema, policies, and RPC workflows.

## Run the API locally

Requires Python 3.12+.

```bash
cd backend
python -m venv .venv
# Activate it, then:
pip install -r requirements-dev.txt
uvicorn app.main:app --reload
```

Health check: `http://127.0.0.1:8000/health`  
API docs: `http://127.0.0.1:8000/docs`

## Run the web frontend

See `frontend/README.md` for local setup and Supabase Auth email-confirmation configuration. Configure `NEXT_PUBLIC_API_BASE_URL` with the FastAPI API origin and set the matching `FRONTEND_ORIGINS` value on the API. Do not place server-only Supabase secret/service-role credentials in frontend environment variables.

## Accounting safeguards

1. Posted journal entries must balance.
2. Posted entries are immutable; corrections use controlled, linked reversal workflows.
3. Closed periods reject ordinary posting.
4. Invoice approval, journal approval, and journal posting are separate controls.
5. AI output remains a proposal until validated and approved by an authorized person.
6. Material actions must be auditable and scoped to the correct organization/company.
7. Do not bypass module-specific reversal controls with generic journal reversal.

## Before pilot or production

The following remain release gates and must not be represented as complete:

- Hosted two-tenant API/Storage security and isolation testing.
- Malware scanning and deeper PDF/image parsing for uploaded documents.
- Selection, configuration, and accuracy evaluation of an approved Arabic/English OCR provider.
- Configuration of an approved AI model provider and a sourced Egyptian accounting/tax knowledge base, with prompt-injection defenses and human approval.
- Qualified Egyptian accounting/tax review of classifications, ETA mappings, invoice rules, and statutory reporting.
- Remaining accounting scope as required, including complete statutory cash flow, FX, payroll, branch accounting, and cost-accounting workflows.
- English LTR, country/currency configuration, and broader locale validation.
- Configured and rehearsed backups/restores, monitoring, alerting, incident response, performance/load testing, and recovery objectives.
- Independent security, tenant-isolation, and accounting-control review, followed by a synthetic-data pilot.
- Production secrets, Auth email/SMTP, redirect allowlists, API CORS, domains, hosting, backups, and recurring-cost controls.
- Make the development repository private before production use.

See `docs/PRODUCTION_READINESS.md` for the detailed release decision. The current decision is **not production-ready**.

This project is under development and is not accounting, tax, legal, or audit advice. Validate statutory requirements and obtain qualified professional sign-off before relying on the system.
