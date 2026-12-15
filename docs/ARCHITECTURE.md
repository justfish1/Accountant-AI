# Architecture

## Principles
1. Accounting correctness is enforced by deterministic code and database constraints, never by an LLM.
2. Tenant isolation is enforced server-side and in PostgreSQL.
3. Draft, approved, and posted states are distinct.
4. Posted records are append-only; corrections are explicit.
5. AI, OCR, storage, and hosting are replaceable adapters.
6. Begin with a modular monolith; split services only when justified.

## Planned components
- Web: Next.js, React, TypeScript; Arabic RTL and English LTR.
- API: Python, FastAPI, Pydantic.
- Identity: managed authentication; verify tokens server-side.
- Database: PostgreSQL.
- Accounting domain: accounts, periods, journal entries, posting, ledger, reports.
- AI orchestration: structured proposals, source traceability, independent validation.
- Documents: upload checks, object storage, OCR/extraction, human review.
- Audit: append-only business events.

## Posting flow
Authenticate → resolve tenant membership → authorize company action → validate period/accounts/currency/required fields → calculate debit/credit totals using decimal arithmetic → reject imbalance → persist entry and lines in one transaction → record audit event and source → return posted identifier.

## AI proposal flow
Receive request/document → extract facts with source references → generate structured proposal → validate schema and accounting invariants in application code → present uncertainty to authorized reviewer → require approval → post through the normal accounting workflow.

## Initial data model
Organizations, organization_members, companies, branches, accounting_periods, accounts, journal_entries, journal_entry_lines, documents, approval_requests, and audit_events. Tenant-owned rows carry organization_id and relevant company_id. Foreign keys and RLS policies must prevent cross-tenant references.
