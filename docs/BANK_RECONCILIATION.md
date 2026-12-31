# Bank reconciliation workflow

## Scope

The bank reconciliation module records a bank statement in the company's base currency, captures statement movements, and matches each movement to an existing posted journal line for the selected bank ledger account.

This is a manual reconciliation workflow. It does not connect to a bank feed, import CSV/PDF statements, perform fuzzy/automatic matching, or create accounting entries for bank charges or unknown movements.

## Workflow

1. Classify an active asset account as cash/bank using the existing audited account-classification action.
2. Create a draft statement with a unique statement number, date range, opening balance, and closing balance. Currency is inherited from the company's base currency.
3. Add statement lines. Positive signed amounts represent deposits/inflows; negative signed amounts represent withdrawals/outflows.
4. Match each statement line to a posted journal-entry line on the same bank account. The signed amounts must match exactly.
5. Finalize only after every statement line has one active match and opening balance plus the signed movement total equals closing balance.
6. A draft statement may be voided with a reason. Its match rows are retained with void metadata; the matched ledger lines are released for a replacement statement.

## Controls

- All statement, line, and match records are company-scoped and protected by row-level security.
- Authenticated clients have read access only; writes go through role-gated audited database functions.
- Only active asset accounts explicitly classified as cash/bank can be used.
- Only posted journal lines for the selected bank account can be matched.
- Database uniqueness constraints prevent one statement line or one ledger line from having more than one active match.
- Matching and finalization revalidate bank-account classification.
- Statement finalization locks the statement row, so line addition, matching, finalization, and voiding serialize against one another.
- Reconciled statements cannot be edited through the application workflow.
- Voiding retains match history; no accounting entry is deleted or modified.
- Bank charges, bank fees, and unidentified transactions require a separately reviewed journal draft, independent approval, and posting.

## API surface

- GET /v1/companies/{company_id}/bank-reconciliation-statements
- GET /v1/companies/{company_id}/bank-ledger-lines?bank_account_id=...
- POST /v1/organizations/{organization_id}/companies/{company_id}/bank-reconciliation-statements
- POST /v1/companies/{company_id}/bank-reconciliation-statements/{statement_id}/lines
- POST /v1/companies/{company_id}/bank-reconciliation-statements/{statement_id}/matches
- POST /v1/companies/{company_id}/bank-reconciliation-statements/{statement_id}/finalize
- POST /v1/companies/{company_id}/bank-reconciliation-statements/{statement_id}/void

## Validation boundary

The migration and API tests cover tenant isolation, restricted direct writes, exact signed-amount matching, duplicate-match prevention, base-currency inheritance, unmatched-line rejection, balance validation, statement finalization, and void-history preservation. The workflow remains development-only until all CI checks pass, the stacked PR chain is reviewed and merged deliberately, and deployment/operational controls are completed.
