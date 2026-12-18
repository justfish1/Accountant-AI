# ACCOUNTANT AI

AI-assisted, multi-company accounting platform. Egypt is the first target market; additional jurisdictions are planned.

> **Status: foundation stage.** This repository is not a production accounting system. Do not use it for real books, tax filings, payroll, or customer data.

## Product principles
- Arabic and English UI (RTL/LTR).
- Organization → Company → Branch tenancy.
- Deterministic accounting rules; AI prepares explainable drafts only.
- Human approval for sensitive actions.
- Tenant isolation, audit trail, and immutable posted entries.

## Planned stack
- API: Python, FastAPI, Pydantic.
- Database: PostgreSQL.
- Web: Next.js, React, TypeScript.
- AI: provider-independent LLM adapter; accounting calculations remain deterministic.
- Hosting: Railway/Supabase are candidate managed services, subject to cost approval.

## Repository
- `docs/PRODUCT_SPEC.md` — scope and V1 requirements.
- `docs/ARCHITECTURE.md` — system boundaries and data flow.
- `docs/SECURITY.md` — minimum security controls.
- `docs/ROADMAP.md` — delivery phases.
- `docs/PRODUCTION_READINESS.md` — explicit pilot/production blockers and release gates.
- `docs/DEPLOYMENT_RUNBOOK.md` — deployment environment, Auth setup, security gates, and cost approval sequence.
- `docs/DOCUMENT_INTAKE_DESIGN.md` — private evidence upload, verification, and audited download controls.
- `backend/` — authenticated FastAPI and accounting API foundation, with a non-root Docker image.
- `frontend/` — Next.js 16 Arabic RTL web application foundation.
- `supabase/functions/` — authenticated document verification, audited signed downloads, and review-first invoice extraction Edge Functions.

## Run the API locally
Requires Python 3.11+.

```bash
cd backend
python -m venv .venv
# Activate it, then:
pip install -r requirements.txt
uvicorn app.main:app --reload
```

Health check: `http://127.0.0.1:8000/health`  
API docs: `http://127.0.0.1:8000/docs`

## Web frontend

See `frontend/README.md` for local setup and Supabase Auth email confirmation configuration. The frontend requires the FastAPI API origin in `NEXT_PUBLIC_API_BASE_URL`; set the matching `FRONTEND_ORIGINS` value on the API.

## Current development scope

The current stacked development branches include customer/supplier master data, sales invoice and purchase bill drafts, independent invoice approval and journal-draft generation, credit/debit notes, customer receipts, supplier payments, invoice allocations, posted-only balances, aging reports, and spreadsheet-safe CSV exports. PR #48 adds explicit API configuration for the commercial workspaces; PR #49 adds posted-journal reversal handling that restores invoice allocations only after the reversal journal is posted. Additional development foundations cover inventory costing, budgeting, fixed assets, cash-flow activity mapping, Egyptian tax/ETA preflight, and review-first invoice extraction. These capabilities remain under review in draft pull requests and are not a released or production accounting system.

See [Production Readiness](docs/PRODUCTION_READINESS.md) for exact validation evidence, open blockers, and release gates. See [Frontend README](frontend/README.md) for the current dashboard screens.

## Accounting safeguards
1. Posted journal entries must balance.
2. Posted entries are immutable; corrections use linked reversals.
3. Closed periods reject ordinary posting.
4. AI output remains a proposal until validated and approved.
5. Every material action is auditable.

This project is under development and is not accounting, tax, legal, or audit advice. Validate statutory requirements and professional sign-off before production.
