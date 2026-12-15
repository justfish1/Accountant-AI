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
- `backend/` — initial API foundation.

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

## Accounting safeguards
1. Posted journal entries must balance.
2. Posted entries are immutable; corrections use linked reversals.
3. Closed periods reject ordinary posting.
4. AI output remains a proposal until validated and approved.
5. Every material action is auditable.

This project is under development and is not accounting, tax, legal, or audit advice. Validate statutory requirements and professional sign-off before production.
