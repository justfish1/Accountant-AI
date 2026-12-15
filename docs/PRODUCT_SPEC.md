# Product Specification

## Vision
An AI-assisted accounting platform for businesses, beginning with Egypt and designed for additional jurisdictions. It is an accounting system with AI assistance, not a chatbot that invents balances or silently posts transactions.

## Tenancy and roles
Hierarchy: Organization → Company → Branch. Roles: platform administrator, organization owner, accountant, finance approver, auditor (read-only), and explicitly authorized external accountant. Every tenant-owned record must be scoped and isolated.

## V1 scope
- Authentication, organization/company setup, memberships, and role-based access.
- Company base currency, fiscal year, and locale.
- Chart of accounts and accounting periods.
- Journal-entry drafts, validation, approval, and posting.
- General ledger, trial balance, basic income statement and balance sheet.
- Supporting document upload and metadata.
- AI extraction and suggested account mapping; draft journal proposals with evidence and uncertainty.
- Human review, approval, and audit history.

## Later modules
Cost accounting, inventory, purchasing, sales, fixed assets, payroll, treasury and bank reconciliation, budgeting, contracting/project accounting, consolidation, tax workflows, and management reporting.

## AI boundaries
AI may explain, extract, classify, and prepare drafts. It must not fabricate facts, override accounting validation, or perform sensitive actions without authorization and required approval. AI output is a proposal, not authoritative ledger data.

## Egypt-first localization
Egyptian accounting, tax, e-invoicing, payroll, and regulatory requirements must be checked against current official sources and reviewed by qualified professionals before implementation. Do not hard-code unverified rates or legal interpretations. Rules must be jurisdiction-specific, versioned, and effective-dated.

## Acceptance criteria
- Posted journal entries balance at configured precision.
- Closed periods reject ordinary posting.
- Posted entries cannot be silently edited or deleted; corrections use linked reversal/correction entries.
- Every material action records actor, timestamp, company, period, and source.
- Cross-tenant access is denied server-side and by database policy.
- AI drafts are clearly distinguished from approved and posted entries.
- Reports are reproducible from posted ledger data.

## Out of scope for V1
Automatic tax filing, bank transfers, autonomous closing, guaranteed error-free accounting, or replacing legally required professional review.
