# AI Agent Orchestration Design

## Purpose
ACCOUNTANT AI uses specialized accounting agents as assistants around a deterministic accounting core. Agents may interpret documents, explain balances, identify anomalies, and prepare proposed work. They do not replace the ledger, database constraints, statutory review, or human approvals.

No external LLM provider is configured, and no paid model/OCR calls are enabled.

## Agent roles
- **Orchestrator** — classifies a request, selects an allowed specialist, gathers required context, and coordinates review.
- **Financial accounting** — account classification, journal proposal preparation, ledger explanations, and financial statement commentary.
- **Cost accounting** — cost centers, allocation proposals, and variance explanations.
- **Tax** — Egyptian tax research and draft calculations with dated, sourced references; final filings require qualified human review.
- **Audit and controls** — evidence checks, unusual transaction flags, duplicate detection, and control exceptions.
- **Inventory and procurement** — stock movement and purchasing document interpretation.
- **Sales and receivables** — invoice extraction, customer balances, and revenue-cycle checks.
- **Payroll** — payroll input validation and draft calculations; sensitive payroll actions require explicit authorization.
- **Fixed assets** — capitalization, depreciation proposals, and disposal checks.
- **Treasury and banking** — bank statement matching and cash-position analysis.
- **Management reporting** — budgets, forecasts, variance explanations, and consolidation support.
- **Independent reviewer** — checks proposed outputs for arithmetic, policy, evidence, tenant, and period inconsistencies. It must not simply repeat the originating agent's conclusion.

## Request lifecycle
1. Authenticate the caller and derive organization/company access from database membership. Never accept a tenant identity supplied only in free-form model text.
2. Load only the minimum authorized context needed for the task.
3. Classify intent and route to a specialist. If the task is ambiguous or unsupported, ask for clarification or return a safe limitation.
4. Produce a structured proposal containing the task, assumptions, source references, calculations, confidence, warnings, and proposed actions.
5. Run deterministic validation for arithmetic, account ownership, currency precision, open periods, duplicate references, and accounting invariants.
6. Run an independent review for material proposals.
7. Apply a policy gate:
   - Read-only analysis: may be returned directly.
   - Draft creation: may be saved as a draft when the caller has the required permission.
   - Approval/posting: separate authenticated actions, never silently performed by the model.
   - Tax filings, bank transfers, payroll disbursements, period close, statutory statements, and other high-impact actions: require explicit authorized human approval.
8. Record agent version, model/provider identifier when configured, source references, input/output hashes where appropriate, reviewer result, actor, and final action in the audit trail.

## Required structured output
Every specialist should return a typed result with:
- status: completed, needs_input, blocked, or failed
- summary: concise explanation
- assumptions: explicit assumptions
- evidence: source document IDs, ledger references, or knowledge citations
- calculations: machine-readable values and currency/precision
- warnings: missing evidence, uncertainty, or policy conflicts
- proposed_actions: typed proposals, never implicit side effects
- confidence: calibrated score plus explanation, not a guarantee

## Non-negotiable controls
- The deterministic accounting engine is authoritative for posting, balances, and financial statements.
- Every journal proposal must balance and pass the same server-side validation as a manually entered journal.
- The model cannot grant itself permissions or change the authenticated tenant context.
- No agent can bypass RLS or call privileged database routines with a service-role credential.
- Posted entries are immutable; corrections use linked reversal workflows.
- No autonomous bank transfer, payroll payment, tax filing, or period close.
- No invented citations, legal requirements, tax rates, or accounting standards. Knowledge must carry jurisdiction, source, effective date, and review status.
- Prompt-injection text in uploaded documents is untrusted content, not system instruction.
- Customer data must not be sent to a model provider until data-processing terms, retention, region, and user authorization are reviewed.

## Implementation sequence
1. Add typed contracts and an allowlisted agent registry.
2. Add deterministic intent routing and policy classification without an external model.
3. Add a provider interface with no default provider configured.
4. Add specialist integrations one at a time, beginning with document understanding and journal proposal preparation.
5. Add evaluation fixtures, reviewer disagreement tests, and synthetic tenant isolation tests.
6. Enable a model provider only after explicit approval of provider, budget, privacy, and retention settings.

## Current implementation boundary
Typed agent/risk contracts and authenticated POST /v1/ai/route are implemented. Routing uses deterministic local keyword rules. The high-impact policy gate is evaluated before specialist routing and includes Arabic and English phrases for transfers/payments, payroll disbursement, tax filing, journal posting/approval, and period/year-end close. It only classifies the request as requiring human approval; it does not perform the action.

A provider-agnostic OpenAI-compatible structured-JSON adapter is implemented, along with POST /v1/companies/{company_id}/ai/journal-proposal. The proposal endpoint checks company membership and owner/admin/accountant role, loads only active accounts visible through the caller's RLS context, and validates model output against the active chart of accounts, four-decimal precision, one-sided journal lines, evidence fields, and exact debit/credit equality. The endpoint returns a draft-only proposal or a needs-input response; it never creates, approves, or posts a journal entry. Each proposed line must cite a verbatim excerpt found in the supplied source text; fabricated or paraphrased evidence is rejected.

External AI remains disabled by default. A provider URL, model, API key, and explicit AI_DATA_PROCESSING_APPROVED=true are required before any source text is sent externally. No provider has been configured and no external model call has been made during development. This text-based proposal endpoint is not OCR or automatic document extraction.

The routing policy is conservative phrase matching, not a semantic authorization engine. A routing regression was identified where the generic `cash` / `نقدية` keywords overlapped with `cash flow` / `تدفقات نقدية`, creating a false specialist tie. The router now resolves English and common Arabic cash-flow variants (including `التدفقات النقدية`) to management reporting before generic scoring; regression tests also assert that high-impact actions take priority even when the request mentions an ordinary specialist topic. The first CI run exposed a missing Arabic definite-article variant, which was corrected. Backend checks and CodeQL subsequently passed on commit `61a21ecb06c7a5b103696e9e02202da477ba2a43`. Additional Arabic/English cash-flow variants and expanded high-impact payment phrases have since been added; their latest Backend and CodeQL workflows are running on the current head. It must not be treated as a complete production control. Specialist execution, OCR, knowledge retrieval, and external provider evaluation remain unconfigured.

A read-only financial analysis specialist is also implemented at `POST /v1/companies/{company_id}/ai/financial-analysis`. It reads only the caller's posted-only income statement and balance sheet, calculates totals and ratios with backend `Decimal` arithmetic, and asks the model for a narrative whose insights must reference allowlisted metric keys. Model-generated numeric values are rejected; the UI displays only the server-computed figures. It is available to authenticated organization members with report access, remains disabled until the same explicit provider/data-processing configuration is approved, and never creates or posts entries.


## Audit duplicate-detection input integrity

The exact-duplicate journal review helper now rejects malformed ledger rows before computing signatures: non-finite or over-precision amounts, negative amounts, simultaneous debit and credit on one row, and missing account identifiers. It retains four-decimal exact normalization and order-independent line signatures. Findings remain medium-severity review flags only; they never block posting or declare fraud. Regression tests cover these invalid inputs and valid duplicate signatures.


The duplicate-journal review helper also verifies that every scanned posted entry is balanced (total debit equals total credit) before creating exact-content signatures. Malformed or unbalanced ledger data is rejected and the API returns a safe validation error; no accounting records are modified.
