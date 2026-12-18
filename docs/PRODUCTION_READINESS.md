# Accountant AI — Production Readiness

## Status and scope

This document distinguishes implemented code from verified checks and from operational controls that still require human action. A draft pull request is not a released feature. A passing local/CI test is not a production deployment or professional accounting approval.

**Current release decision: development and synthetic-data testing only. Not production-ready.**

## Implemented development capabilities

The repository and stacked development branches contain the following foundations:

- Arabic RTL Next.js application, authentication flows, organization/company administration, tenant roles, and protected dashboard.
- Chart of accounts, accounting periods, journal drafts, independent approval, posting, reversal workflow, period close/reopen, trial balance, general ledger, income statement, and balance sheet.
- Customer/supplier master data and controlled sales invoice/purchase bill drafts, editing/voiding, independent approval, linked journal drafts, and separate journal approval/posting.
- Credit/debit notes with controlled approval and journal workflow (PR #26); exact-head frontend, backend, CodeQL, and clean-room database checks passed, but GitHub reports `mergeable_state: dirty`, so merge is blocked pending conflict resolution.
- Manual bank reconciliation foundation (PR #27): statement capture, exact posted-ledger matching, balance validation, and audit history. Exact-head frontend, backend, CodeQL, and clean-room database checks passed; PR #27 remains dependent on unresolved PR #26 and must not merge ahead of it.
- Consolidated React/React DOM dependency alignment (PR #50): exact-head frontend, backend, and CodeQL checks passed; replaces closed Dependabot PRs #3 and #7.
- Additional dependency updates #5, #6, #8, #9, and #10 passed exact-head backend and CodeQL checks; #12, #13, and #15 passed exact-head frontend, backend, and CodeQL checks. These PRs remain unmerged and still require review and coordinated release.
- Inventory costing and GL journal integration, budgets versus actuals, fixed-asset register/depreciation drafts, and cash-flow activity mapping/report foundation (PRs #31–34). These are development foundations and require domain validation before production use.
- Egyptian tax-code/mapping foundations, invoice tax calculations and draft journals, ETA schema validation and master-data mapping/review, schema synchronization, invoice preflight and read-only preflight history (PRs #35–41). ETA submission/signing is not implemented or enabled.
- Private source-document upload, server-side verification, tenant-scoped verified reads, audited short-lived signed downloads, and end-to-end security tests using synthetic documents (PR #42).
- Bounded source-file download and invoice extraction response parsing, strict size limits, extraction evidence validation, decimal-safe financial arithmetic, and review-only OCR extraction gates (PRs #43–44). OCR remains unavailable unless a provider is deliberately configured and approved.
- Spreadsheet-safe CSV exports for commercial invoices, open invoice balances, aging reports, and payment registers are implemented on draft PR #47. Exact head `b0a796926bdd97374538e16a3d3e4e01131430c9` passed frontend (`50075586929`), Edge Function (`50075586884`), and backend (`50075574508`) workflows. The PR remains unmerged.
- Customer receipt/supplier payment settlement foundations with draft-first allocations, independent approval and linked journal workflow. PR #45 adds supplier-payment lifecycle tests; its clean-room migration and database assertions passed on exact head `2d015392f7905be63e9a31aaef588ec1a3ccb7a8` (run `50062771541`). The PR remains draft/open and is not merged.
- PR #48 removes the silent localhost API fallback for commercial payments, invoices, and partners, and requires explicit `NEXT_PUBLIC_API_BASE_URL` configuration. Exact head `5ce36586096151fade308fc4a230d727247ffdb1` passed frontend (`50079417272`) and backend (`50079417278`) checks. It is draft/open and stacked on PR #47.
- PR #49 adds posted-journal reversal awareness to customer receipts and supplier payments. A payment is marked reversed only when its linked reversal journal posts; invoice balances and allocations are restored at that point, with an audit event and Arabic UI/API state. Exact head `74b45a25cded8ddcba38d00af1034c3405b9c4a3` passed a clean-room migration run (`50297064950`, 195 assertions across 17 SQL test files), frontend (`50297065134`), and backend (`50297065035`). The current draft head `c384b6d325c4024c20fb4ade7f691b003abb57be` contains 58 pgTAP assertions, a backend API regression test, and fixes CI path/CodeQL branch coverage for this stacked PR; its exact-head frontend (`50298133883`), backend/tests/container (`50298134030`), CodeQL for Python plus JavaScript/TypeScript (`50298134077`), and clean-room database workflow (`50298134010`) have all passed. The clean-room run applied every migration and passed all 199 pgTAP assertions across 17 SQL test files, including the 58 payment-settlement assertions. PR #49 remains draft/open and is stacked on PR #48.

## Verification evidence and limits

- Earlier development milestones have passed backend, frontend, CodeQL, Edge Function, clean-room migration, and synthetic document E2E checks. The evidence is commit-specific; re-run required checks against the exact release candidate.
- PR #26's backend, frontend, CodeQL and clean-room database checks passed on its recorded head, but GitHub currently reports its mergeability as `dirty`; its parent PR #25 is also dirty and two commits behind its base. Both branch histories must be reconciled before merge.
- PR #42's source-document E2E, backend, and CodeQL checks passed on its application-code head; a workflow-only correction then made the Edge Function checks pass on `518b71d698d6cc664e706677e1a53516268ae9b6` (run `50062981217`).
- PR #44's Edge Function tests/type checks and isolated local Supabase E2E checks passed on its recorded head.
- PR #45's earlier clean-room runs exposed a test-fixture identity issue, SQL dollar-quote syntax error, and an incorrect pgTAP plan. These were corrected; the exact latest head passed the full clean-room migration and database assertion workflow (`50062771541`).
- PR #47's exact current head `b0a796926bdd97374538e16a3d3e4e01131430c9` passed frontend, Edge Function, and backend workflows (`50075586929`, `50075586884`, `50075574508`).
- PR #48's exact head `5ce36586096151fade308fc4a230d727247ffdb1` passed frontend and backend workflows (`50079417272`, `50079417278`).
- PR #49's exact tested application head `c384b6d325c4024c20fb4ade7f691b003abb57be` passed frontend (`50298133883`), backend/tests/container (`50298134030`), CodeQL for Python and JavaScript/TypeScript (`50298134077`), and clean-room migration/database checks (`50298134010`). The clean-room workflow applied all migrations and passed 199 pgTAP assertions across 17 SQL test files, including 58 commercial-payment settlement assertions. The current head `4dcbabbd53568523076df73babb06c194be30d10` also removes duplicate database workflow path filters and has passed exact-head frontend (`50298738115`), backend (`50298738085`), CodeQL (`50298738139`), and clean-room database (`50298738094`) checks. All migrations applied and all 199 pgTAP assertions across 17 SQL test files passed. PR #49 remains draft/open and unmerged.
- PRs #47–#49 are stacked in dependency order (#47 → #48 → #49), draft/open/unmerged. Review and merge order must respect their base-branch dependencies. No CI result should be attributed to a different commit SHA.

## Latest stacked delivery update — 2026-12-18

The following parent-refresh PRs were created to reconcile dependent feature branches without merging or rewriting the original feature history. All remain draft/open/unmerged. Exact-head GitHub Actions runs for each listed head completed successfully for backend, frontend, CodeQL, and clean-room database migration checks:

- PR #53 `697052a358c2bc66d21850fee703c289ab64be1d`: AR/AP settlement refresh, based on the latest invoice-editing parent.
- PR #54 `2da94936194b4e869e61a9d4badd7a039d1d81a6`: credit/debit note refresh, based on #53.
- PR #55 `e40b31a449f4a83154c6d448829e8af0d5ad8e13`: bank-reconciliation refresh, based on #54.
- PR #56 `bb30928c736660b5fa736e8c49f04fb3cb4e5ee6`: inventory foundation refresh, based on #55.
- PR #57 `d12c03b0a2f51234072cadcd358351252e09ac9b`: inventory costing/GL refresh, based on #56.
- PR #58 `d5e2e4bad11ccb7a9c01eee3d48f1bebb3d5bca7`: budgeting refresh, based on #57.
- PR #59 `4b59342b88a95be5cbced17edd6ca7de3e8b4253`: fixed-asset foundation refresh, based on #56.
- PR #60 `381d7bbf5bed81054c9c539242effac404eabf23`: fixed-asset depreciation/GL refresh, based on #59.

The dependency graph is #53 → #54 → #55 → #56 → (#57 → #58) and (#59 → #60). These are parallel dependent stacks after #56; do not merge #58 as a prerequisite for #59 or #60. GitHub currently reports each of #53–#60 as mergeable, but passing CI and mergeability do not constitute code review, accounting approval, or release authorization. Preserve the dependency order during any later review/merge.

PR #46 (this document refresh) is based on the supplier-payment lifecycle test branch; its current exact head passed the frontend workflow. The current PR #49 head `4dcbabbd53568523076df73babb06c194be30d10` passed frontend, backend, CodeQL, and clean-room database workflows; the clean-room run applied all migrations and passed 199 pgTAP assertions across 17 SQL test files.

## Outstanding branch reconciliation — 2026-12-18

The refreshed feature stacks supersede several older draft PRs; do not merge both versions of the same feature:

- PR #53 is the refreshed AR/AP settlement implementation corresponding to the older, currently non-mergeable PR #25.
- PR #54 is the refreshed credit/debit-note implementation corresponding to older, currently non-mergeable PR #26.
- PR #58 is the refreshed budgeting implementation corresponding to older PR #32, which is currently reported non-mergeable.
- PR #43 remains an independent source-document streaming-safety change. Its head is 10 commits ahead and 3 commits behind its base branch, and GitHub reports it non-mergeable. It needs a reviewed parent refresh and exact-head CI before it can enter the delivery stack. Do not silently close or merge the old branch as part of another feature stack.

These are branch-management facts, not feature acceptance. The refreshed PRs still require code review and dependency-ordered integration. No PR was merged or closed during this reconciliation.

## Required before a controlled pilot

1. **Finish CI on exact heads:** rerun backend, frontend, CodeQL, Edge Function, clean-room database and source-document E2E workflows on the final stacked PR heads. Resolve failures rather than suppressing tests.
2. **Independent security review:** review authentication, authorization, RLS, tenant isolation, file handling, secrets, dependency vulnerabilities, audit integrity, and API abuse controls. Test with at least two independent synthetic organizations and multiple roles.
3. **Document safety:** add malware scanning and robust parsing/sandboxing for uploaded PDFs and images. Signature, size and digest validation do not prove that a file is safe.
4. **Accounting validation:** have a qualified accountant review chart-of-accounts behavior, posting/reversal controls, invoice/credit/debit note flows, allocations, inventory costing, depreciation, budgets, financial statements, and reconciliation behavior using synthetic scenarios.
5. **Egyptian tax and ETA validation:** obtain qualified local tax review against current official requirements. Validate tax rates, exemptions, invoice/credit-note cases, rounding, reporting periods, required master data, and ETA schema/version behavior. ETA preflight is not submission; do not represent it as a filing integration.
6. **OCR/AI provider decision:** select an approved provider only after reviewing price, data region, privacy/retention/training terms, Arabic and mixed-language accuracy, retry behavior, and data-processing agreements. Keep extraction disabled until the operator explicitly configures and approves the provider. Human review remains mandatory.
7. **Operational controls:** configure production-grade backups for database and Storage objects, define RPO/RTO and retention, complete an isolated restore rehearsal, and configure tested monitoring, alerts, incident ownership, log retention and rate limits.
8. **Production environment:** create separate staging and production projects; reconcile the existing development project's migration history before any migration push; configure hosting, domains, Auth email/SMTP and redirect URLs, CORS, secrets and deployment pipelines.
9. **Legal and business readiness:** review privacy notice, terms, data processing, support process, customer onboarding, access removal, data export/deletion, retention and incident notification obligations.
10. **Cost approval:** estimate fixed and usage-based hosting, database, storage, email, OCR and model costs. Do not enable paid resources or external providers without explicit approval.
11. **Pilot acceptance:** run a limited synthetic-data pilot and then a deliberately approved, supervised pilot with a qualified accountant. Reconcile outputs independently before any real books or statutory filings depend on the product.

## Production deployment boundary

- The frontend is not confirmed deployed as a public application.
- The backend Dockerfile is a packaging artifact, not proof of a running API service.
- The active Supabase project is a development environment, not production.
- The development project's migration history has a known baseline mismatch. Do not run `supabase db push` against it until a deliberate reconciliation plan is reviewed and approved.
- No production database migration, production deployment, ETA submission/signing, payment transfer, or autonomous accounting posting is authorized by this readiness document.
- The repository is public for development. Make it private before adding sensitive configuration or customer information; repeat secret scans before release.

## Release decision

**Not production-ready.** Continue development with synthetic data. Do not use this build as the sole accounting system, submit statutory returns, transfer funds, or remove professional review. Production readiness requires passing commit-specific tests plus the independent reviews and operational actions above.


## Additional code-review blockers — 2026-12-18

Static review of the refreshed accounting stack found four material integrity gaps that are now tracked as open GitHub issues:

- **Issue #63 — depreciation period coverage:** the depreciation engine records one monthly installment per run while allowing one run per accounting period, including a 12-month FY period. Define whether the module supports monthly-only periods or multi-month periods, then implement and test the correct period coverage and partial-month policy.
- **Issue #64 — payment/credit-note ordering:** payment allocation validation does not subtract existing non-voided credit notes, although credit-note creation checks existing payment allocations. The invariant is order-dependent and can permit payment allocations plus credit notes to exceed the source invoice.
- **Issue #65 — bank reconciliation date integrity:** a statement line can be matched to a future-dated posted bank-account journal line dated after the statement period end when the signed amounts match. Legitimate prior-period clearings must remain allowed.

Treat all four as release blockers for the affected modules. Passing migration and API tests does not close these accounting correctness gaps. Add regression tests for both transaction orderings and boundary dates before merge.

## Bounded invoice extraction refresh — 2026-12-18

- Original PR #43 remains open and dirty and is superseded by refreshed PR #66; do not merge PR #43 in its current state.
- PR #66 is the refreshed draft on the latest source-document E2E base. Exact head: `22eb95acdd2b93b7121435a0235a39464ff2cb2f`.
- The refreshed work consolidates bounded JSON reading for both incoming extraction requests and OCR provider responses, caps incoming request bodies at 16 KiB, cancels oversized streams, and preserves the 15 MiB source-file ceiling, digest verification, storage timeout, and review-only extraction boundary.
- Exact-head validation passed on PR #66: Edge Function checks (run `50307985968`) and isolated source-document E2E (run `50307985919`) both completed successfully.
- PRs #61 and #62 were closed as superseded by newer refreshed drafts; their code branches were retained. No merge or deployment occurred.

- **Issue #67 — linked-document reversals:** the generic journal reversal flow leaves the original journal marked posted, while several subledger modules continue to treat that original status as sufficient. A posted reversal can therefore leave inventory, depreciation, AR/AP and related document balances inconsistent with the GL. Require coordinated module reversals or block generic reversals for linked journals.


## Generic journal reversal safeguard — 2026-12-18

- PR #68 adds a private database trigger that blocks generic reversal of journals linked to commercial invoices, payments, credit/debit notes, fixed-asset depreciation runs, and inventory adjustments.
- The inventory link is checked dynamically because its GL-link migration is on a parallel branch.
- Regression assertions were added to the invoice, payment, note, fixed-asset, and journal workflow tests.
- This is an interim fail-closed safeguard. It does not replace atomic module-specific reversal workflows, so Issue #67 remains open until those workflows exist.
- Exact-head validation passed on `c89c2bd87abf11080adae915512c4f1b8189561f`: database run `50312146010`, backend run `50312146149`, and CodeQL run `50312146094`.
- PR #68 remains Draft/unmerged; no hosted Supabase migration or production database change was made.

## Payment and credit/debit note balance safeguard — 2026-12-18

- PR #72 updates payment allocation validation so non-voided credit notes reserve invoice headroom regardless of whether the note or payment is created first.
- Posted debit notes increase the settleable balance; pending debit notes do not increase it before their journal posts.
- The invoice-balance view exposes `reserved_credit_note_amount` and subtracts it from `available_to_allocate`, keeping the UI aligned with database enforcement.
- Both payment and credit-note creation lock the source invoice row, serializing concurrent changes to the same balance.
- Regression coverage now includes draft, approved, voided credit notes and a posted debit note. The payment test plan is 41 assertions.
- Exact-head validation passed on PR #70 head `df2d9756a1d2616805a03c05eb5bd895c0b70f04`: database run `50311823237`, backend run `50311823196`, and CodeQL run `50311823316`. PR #72 remains Draft/unmerged.


## Bank reconciliation and depreciation guards — 2026-12-18

- PR #74 rejects matching a journal entry dated after the bank statement period end, while preserving prior-period clearing. Exact-head checks passed on `09120755fef925823c3729c7e81fbef522a8e5c3`: database `50311844400`, backend `50311844424`, CodeQL `50311844516`. PR #74 remains Draft/unmerged.
- PR #76 enforces monthly-only depreciation periods, requires the month-end date, defers mid-month in-service assets to the next full month, and caps the final installment at remaining depreciable basis. This is an interim book-depreciation policy; daily partial-month proration and Egyptian tax depreciation remain outside scope and require accounting review. On exact head `948a280aa0c4e528a7ffdcf41c941e1500c0307a`, database runs `50314119259` / `50314109734`, backend run `50314119542`, and CodeQL run `50314119944` all passed.
- All four accounting issues (#63, #64, #65, #67) remain release blockers until their draft PRs are reviewed and integrated. No PR has been merged and no hosted Supabase migration has been applied.

## Subledger reversal guard and payment allocation — 2026-12-18

### PR #68 — generic reversal guard
- Draft PR #68 head `c89c2bd87abf11080adae915512c4f1b8189561f`.
- Exact-head pull-request workflows passed: database migration checks (`50312146010`), backend checks (`50312146149`), and CodeQL (`50312146094`).
- Clean-room database workflow applied all migrations and passed database security assertions.
- Generic journal reversal is blocked when the journal is linked to a commercial invoice, payment, credit/debit note, fixed-asset depreciation run, or inventory adjustment.
- This is a fail-closed safeguard, not a complete module-specific reversal workflow.

### PR #72 — payment allocation and credit/debit note balance
- Draft PR #72 head `e34ea6fd18191477877cbc5c0dfbde0d924608e6`, based on the latest PR #68 head.
- Exact-head push workflows passed: database migration checks (`50312209829`), backend checks (`50312209844`), and CodeQL (`50312212357`).
- Both exact-head clean-room database workflows passed: push run `50312209829` and pull-request run `50312228372`; each applied all migrations to a fresh local Supabase database and passed database security assertions.
- Non-voided credit notes reserve allocation headroom; debit-note effects apply only after their linked journal is posted. Payment and credit-note creation serialize on the source invoice row.
- Payment settlement regression test plan: 41 assertions, independently checked against 41 actual assertions.

### PR housekeeping
- PR #70 was closed as superseded by PR #72. The migration and test blobs are identical; PR #72 preserves the work on the corrected parent.
- Issue #64 now points to PR #72.
- No PR was merged, no hosted Supabase migration was applied, and no production deployment or data change occurred.

- PR #72 is the current payment/credit-note settlement PR; exact-head database, backend and CodeQL checks all passed on `e34ea6fd18191477877cbc5c0dfbde0d924608e6`.
- PR #74 is the current bank-reconciliation future-date guard; backend and CodeQL passed on `f2236ec28a963450be67fe17ae34747114f52418`, with clean-room database validation still running.
- PR #76 is the current monthly depreciation guard; exact-head database, backend and CodeQL checks all passed on `948a280aa0c4e528a7ffdcf41c941e1500c0307a`.

### PR #74 — bank reconciliation date integrity
- Draft PR #74 head `f2236ec28a963450be67fe17ae34747114f52418`, rebuilt on PR #72.
- Exact-head database migration checks passed (push `50313133398`, PR `50313152333`); backend passed (push `50313133327`, PR `50313152420`); CodeQL passed (push `50313133379`, PR `50313152293`).
- Clean-room database runs applied all migrations and passed security assertions.
- Future-dated journal entries are rejected from earlier statement periods while valid prior-period clearings remain allowed.
- Regression plan: 22 assertions, verified 22/22.

### PR #76 — fixed-asset monthly period policy
- Draft PR #76 is rebuilt on PR #74 and includes the monthly-only depreciation period guard and mid-month service-date deferral.
- Regression plan: 23 assertions, verified 23/23; the fixed-asset test also retains PR #68's generic-reversal guard assertion.
- Corrected exact head `948a280aa0c4e528a7ffdcf41c941e1500c0307a` passed database migration checks (push `50314109734`, PR `50314119259`), backend checks (push `50314109712`, PR `50314119542`), and CodeQL (push `50314109768`, PR `50314119944`). Both clean-room runs applied all migrations and passed all database security assertions. The initial test-fixture issue was corrected before this passing run.
- Interim book-depreciation policy only; daily proration and Egyptian tax-depreciation policy remain out of scope pending accounting review.

### PR #78 — bank reconciliation reversal safeguard
- Draft PR #78 extends the private generic-reversal guard to active bank reconciliation matches by joining matched journal lines back to their original journal entry.
- Regression coverage verifies a matched bank movement cannot be generically reversed; bank reconciliation pgTAP plan is 23/23.
- Corrected exact head `67e86ae25ca857849ca7265a4239d2d7030ecd51` passed all six exact-head push and pull-request workflows: database `50315461325` / `50315469165`, backend `50315461311` / `50315469335`, and CodeQL `50315461363` / `50315469132`.
- No hosted Supabase migration or production data was changed.


### PR #78 — bank reconciliation reversal safeguard (corrected exact-head validation)
- Draft PR #78 extends the private generic-reversal guard to active bank reconciliation matches by joining matched journal lines back to their original journal entry. Voided reconciliation matches are excluded.
- Regression coverage verifies a posted bank movement with an active reconciliation match cannot be generically reversed. Bank reconciliation pgTAP plan: 23 assertions, verified 23/23.
- Corrected exact head: `67e86ae25ca857849ca7265a4239d2d7030ecd51`.
- Exact-head push workflows all passed: database clean-room migration/security checks (run `50315461325`), backend checks (`50315461311`), and CodeQL (`50315461363`).
- Exact-head pull-request workflows all passed: database clean-room migration/security checks (run `50315469165`), backend checks (`50315469335`), and CodeQL (`50315469132`).
- Both clean-room database runs applied all migrations to a fresh local Supabase stack and completed database security assertions successfully.
- An earlier head failed database parsing due to malformed dollar quoting in the new test assertion; the named SQL delimiter corrected the issue, and the corrected exact head passed both database runs.
- PR #78 remains Draft/open/unmerged. No hosted Supabase migration, production deployment, or production-data change occurred.


## Atomic fixed-asset depreciation reversal — 2026-12-18

- Draft PR #79 adds a controlled reversal path for a posted fixed-asset depreciation run, stacked on PR #78.
- A private, transaction-scoped authorization lets the module-specific RPC create the linked reversal journal draft without reopening generic journal reversal for fixed-asset journals.
- The asset subledger remains unchanged while the reversal journal is awaiting independent approval and posting.
- When the linked reversal journal posts, one database transaction restores the exact opening accumulated-depreciation amounts for all assets in the run, records reversal metadata on the original run, and writes an audit event.
- Reversal is allowed only in an open accounting period, not before the depreciation run date, and only when each affected asset still has the run's recorded closing balance. Later posted depreciation runs affecting the same assets must be reversed first.
- Generic reversal of the module-specific reversal journal is also blocked.
- Regression plan: fixed-asset database test now has 46 planned/actual assertions, including a two-period chronological reversal scenario.
- Corrected exact head `96cb29e0d136fff8982f0ee53ba2dc6b03daac50` passed backend (`50318118936`), CodeQL Python and JavaScript/TypeScript (`50318118931`), and clean-room database migration/security checks (`50318119076`). The clean-room run applied all migrations and passed 309 assertions across 22 SQL test files; fixed-asset coverage passed 35/35.
- The first clean-room run had two stale expected error strings in tests. They were corrected, and the corrected exact head passed.
- PR #79 remains Draft/open/unmerged. No hosted Supabase migration, production deployment, or production-data change occurred.

The reversal workflow is an initial module-specific implementation, not completion of all subledger reversal work. Commercial invoices, payments, credit/debit notes, inventory adjustments, and bank reconciliation still need their own controlled reversal/cancellation semantics and independent accounting review.


### PR #79 — chronological reversal regression extension (latest exact head)
- Latest test-only extension adds a January 2027 depreciation run after the December 2026 run on the same asset.
- It verifies the earlier run cannot be reversed while a later run remains posted, then reverses the later run first and verifies the asset balance returns to the earlier run's closing balance.
- The fixed-asset pgTAP plan was reconciled to the actual assertion count: 46/46 (35 existing plus 11 new chronological assertions).
- An initial chronology-test head `5fef0ed30004b1210615bb1945c2cfb2b2bef392` passed Backend `50320304812` and CodeQL `50320304962`; its clean-room DB run `50320304850` applied all migrations but failed in the test fixture because a scalar assertion returned two asset rows. The query was corrected to scope the intended asset.
- Corrected exact head: `8bba9bd5c19d83b472f5c9b62455b8b21d2e957c` passed Backend `50320833847`, CodeQL `50320833869`, and clean-room database migration/security checks `50320833855`.
- The corrected clean-room run applied every migration and passed 320 assertions across 22 SQL test files, zero failures; the fixed-asset test passed 46/46. The chronology scenario covers both the primary asset and the additional mid-month asset in the run.
- PR #79 remains Draft/open/unmerged. No hosted Supabase migration, production deployment, or production-data change occurred.


## Atomic commercial payment reversal — 2026-12-18

- Draft PR #80 adds a controlled reversal path for posted customer receipts and supplier payments, stacked on the fixed-asset reversal work in PR #79.
- The module-specific RPC creates a balanced reversal journal draft through a private transaction-scoped authorization. The generic journal reversal path remains blocked for payment journals and for the module reversal journal itself.
- Original payment allocation rows remain stored as audit evidence. The invoice balance view and payment-allocation validation exclude payments in `reversed` state.
- The payment remains settled while the reversal journal is draft/approved. When the linked reversal journal posts, one database transaction marks the payment reversed, records the reversal journal and posting actor/timestamp, releases the invoice settlement/reservation effect, and writes an audit event.
- Reversal is blocked while the original payment journal has an active bank reconciliation match. The bank-match function now locks journal lines and refuses to match a payment with a pending or completed reversal; reversal creation/posting takes the same locks and rechecks for active matches.
- The replacement bank-match function retains the existing future-date guard and prior-period clearing behavior.
- Regression test plan for commercial payments: 57 assertions (up from 41).
- Corrected exact head `6482bdeb7dbe2619f785a59f5d079653488a0b4f` passed backend (`50321089738`), CodeQL (`50321089736`), clean-room database push (`50321089761`), and clean-room database PR (`50321096682`).
- The push clean-room run applied all migrations and passed 325 assertions across 22 SQL test files. The PR merge-head run applied all migrations and passed 336 assertions across 22 files, including the latest parent-branch depreciation regression coverage.
- Initial validation found a dropped future-date guard and malformed SQL test delimiters; both were corrected. A stale merge-ref test issue from the parent branch was refreshed, and the corrected exact head passed both push and PR checks.
- PR #80 remains Draft/open/unmerged. No hosted Supabase migration, production deployment, or production-data change occurred.

The payment reversal workflow is still subject to independent accounting review, especially foreign-currency settlement, partially allocated payments, supplier disbursement timing, bank-clearing policy, and tax-credit-note interactions. It does not authorize live financial operations.


## Reversal workflow limitations — 2026-12-18
- PRs #79 and #80 implement atomic GL/subledger reversal for fixed-asset depreciation and commercial payments respectively. Both remain Draft/unmerged.
- Draft PR #82 adds audited cancellation for unposted fixed-asset and commercial-payment reversal journals (draft or approved); it deletes only the unposted journal/request, leaves the source balance unchanged, and allows a fresh request. Posted reversals cannot be cancelled. PR #81's commercial-invoice reversal cancellation path remains a follow-up.
- Atomic reversal workflows for commercial invoices/credit/debit notes, inventory adjustments when GL-linked, and bank reconciliation-linked workflows remain future work.


## Atomic commercial invoice reversal — PR #81 (stacked on PR #80)
- Draft PR #81 adds a controlled module-specific reversal for posted commercial invoices, now stacked on PR #80's commercial payment reversal workflow (which itself includes PR #79's fixed-asset reversal).
- The invoice reversal is refused while active payment allocations, non-voided credit/debit notes, or active bank reconciliation matches remain linked. Payments in `reversed` or `voided` status no longer block invoice reversal; their allocation rows remain retained as history.
- New payment allocations and credit/debit notes are blocked while the invoice reversal journal is pending; the invoice remains posted until the reversal journal is independently approved and posted.
- Posting the reversal journal marks the invoice reversed, stores actor/journal metadata, and records an audit event. The existing invoice-balance view excludes the reversed document.
- Regression plan: 42 assertions in `invoice_approval_journal_link.test.sql`, covering active payment-allocation and credit-note dependency blocking, pending-state write protection, balanced reversal, independent approval/posting, invoice state, balance view and audit trail.
- Previous exact head `ff1c876dcaa70e1fa69bd5eecb9e993712796027` passed Backend `50322021722`, CodeQL `50322021602`, and clean-room database `50322021704` (22 files, 336 assertions, zero failures; invoice 37/37, fixed-asset 46/46).
- Latest rebased exact head `866d05bd68e3a5f31b6d85ce67e3469557e7927b` adds payment-allocation dependency cases and merges invoice authorization into PR #80's payment-aware generic-reversal guard. Backend `50323743745`, CodeQL `50323743819`, and clean-room database `50323743806` all passed. The clean-room run applied all migrations and passed 357 assertions across 22 SQL files, zero failures; invoice 42/42, fixed-assets 46/46, payments 57/57.
- PR #81 remains Draft/unmerged. No hosted migration or production data was changed.


## PR #80 parent refresh — 2026-12-18
- PR #79 advanced to exact head `2b2f9f383234fb67df7db72364d45bd6a6453b5d`, making the original PR #80 branch diverged and non-mergeable.
- PR #80 was refreshed onto the latest parent. New exact head: `81aa75af56d7819f7d642c1d91cfaeda61c1104f`; GitHub reports the refreshed PR mergeable.
- Refreshed-head Backend (`50322521767`) is in progress; Database (`50322521776`) and CodeQL (`50322521806`) are queued.
- Earlier passing PR #80 results on `6482bdeb7dbe2619f785a59f5d079653488a0b4f` (325 push assertions / 336 PR merge-head assertions) are historical and do not replace validation of the refreshed head.


### CI workflow branch coverage for stacked accounting PRs
- Updated Backend, CodeQL, and Database migration workflow branch filters on PR #79's base branch to include `feat/fixed-asset-depreciation-atomic-reversal`, so stacked PR #81 receives exact-head validation.
- The workflow-only PR #79 head `2b2f9f383234fb67df7db72364d45bd6a6453b5d` passed Backend `50321968699`, CodeQL `50321968539`, and clean-room database `50321968509` (22 SQL files, 320 assertions, zero failures).


### PR #80 refreshed exact-head validation
- Corrected parent-based head `81aa75af56d7819f7d642c1d91cfaeda61c1104f` passed Backend (`50322521767`), CodeQL Python and JavaScript/TypeScript (`50322521806`), and clean-room Database (`50322521776`) checks.
- The PR merge-head clean-room run applied all migrations to a fresh local Supabase database and passed 336 assertions across 22 SQL test files, including the latest PR #79 depreciation chronology tests and PR #80 payment reversal assertions.
- PR #80 remains Draft/open/unmerged and GitHub reports it mergeable. No hosted migration or production data was changed.


## Latest fixed-asset reversal parent validation — 2026-12-18
- PR #79 latest exact head: `2b2f9f383234fb67df7db72364d45bd6a6453b5d`.
- Backend `50321968699`, CodeQL `50321968539`, and clean-room database `50321968509` all passed.
- The clean-room run applied all migrations and passed 320 assertions across 22 SQL test files; fixed-asset chronology/reversal coverage passed 46/46.
- PR #79 remains Draft/open/unmerged. No hosted migration or production data was changed.


### PR #80 CI branch coverage update
- Added `feat/commercial-payment-atomic-reversal` to the Backend, CodeQL, and Database migration workflow push/pull-request branch filters so stacked PR #81 can receive exact-head validation.
- Updated PR #80 head: `e93070ccf302f58120a84726540f7fc3b0727e21`. Push Backend `50323417235`, CodeQL `50323417137`, Database `50323417360`, and pull-request Backend `50323427433`, CodeQL `50323427521`, Database `50323427342` all passed. The PR clean-room run passed 336 assertions across 22 SQL test files, zero failures.


## Unposted reversal draft cancellation — PR #82
- Draft PR #82 adds public module-specific cancellation RPCs for fixed-asset depreciation reversal drafts and commercial-payment reversal drafts.
- Cancellation is allowed only while the linked reversal journal is draft or approved and has not posted. It locks the journal, request, and source record in the same order as the posting triggers.
- The cancellation transaction deletes the unposted reversal journal lines and journal, removes the private pending request, and writes a durable audit event containing the deleted journal ID. The source run/payment and balances remain unchanged; a new reversal request can be created afterward.
- Exact head `3388767f6191fd27d6d6c2b5e33b00c6bc133f03` passed Backend push/PR (`50324389119` / `50324402520`), CodeQL (`50324402111`), and clean-room Database push/PR (`50324389303` / `50324402194`).
- Both clean-room runs applied all migrations and passed 345 assertions across 22 SQL test files; fixed-assets 50/50 and commercial payments 62/62.
- PR #82 remains Draft/open/unmerged and mergeable. No hosted migration or production data changed.


## Commercial invoice reversal draft cancellation — PR #83
- Draft PR #83 adds audited cancellation for commercial-invoice reversal journals while their status is `draft` or `approved`, before posting.
- Cancellation locks journal -> private request -> invoice, removes the pending request and unposted reversal journal/lines, records an audit event, and leaves the source invoice and original posted journal unchanged.
- The invoice regression test now has 52 assertions, covering cancellation in draft and approved states, journal deletion, unchanged invoice state, audit records, successful retry, and rejection after posting.
- Corrected exact head `2747ed3bd6815285502b0598ddad8bcd2969e2e3` passed Backend push/PR (`50327712490` / `50327721442`), CodeQL push/PR (`50327712479` / `50327721422`), and clean-room Database push/PR (`50327712564` / `50327721478`). Both database runs applied all migrations and passed 367 assertions across 22 SQL test files, zero failures; invoice reversal 52/52.
- An initial run found a pgTAP plan mismatch (52 assertions executed vs 51 planned); the plan was corrected and both clean-room reruns passed.
- PR #83 remains Draft/unmerged. No hosted migration, production database, or production data was changed.


## Commercial credit/debit note atomic reversal — PR #85
- Draft PR #85 adds controlled reversals for posted sales/purchase credit and debit notes. The original note and journal remain historical; the note subledger changes to `reversed` only after the independent reversal journal posts.
- Reversal is fail-closed while payment allocations remain linked to the source invoice or active bank matches remain on the note journal. New payment allocations and notes are blocked while reversal is pending.
- Reversed notes no longer affect invoice balances or credit-note headroom and no longer block invoice reversal. Generic reversal remains blocked for original note journals and note-reversal journals.
- Regression coverage expands `commercial_credit_debit_notes_workflow.test.sql` from 43 to 68 assertions.
- Exact head `82b097017017e651512f5a986c440aa6c23a919c` passed Backend push/PR (`50329032466` / `50329065712`), CodeQL push/PR (`50329032496` / `50329065715`), and clean-room Database push/PR (`50329032438` / `50329065898`). Both clean-room runs passed 392 assertions across 22 SQL test files, zero failures; note reversal 68/68.
- Cancellation of an unposted note-reversal draft remains a separate follow-up. PR #85 remains Draft/unmerged. No hosted migration or production data changed.


## Credit/debit note reversal draft cancellation — PR #86
- Draft PR #86 adds audited cancellation for note-reversal journals while draft or approved and before posting. It locks journal -> request -> source invoice -> note, removes only the unposted reversal journal/lines and private request, and leaves the original note and invoice unchanged.
- The note workflow regression test expands from 68 to 79 assertions, covering draft and approved cancellation, audit events, retry, and rejection after posting.
- Exact head `0f075bdf4b21c554e79026142e5a34cb5cefa0b1` passed Backend push/PR (`50329926824` / `50329955437`), CodeQL push/PR (`50329926706` / `50329955399`), and clean-room Database push/PR (`50329926637` / `50329955391`). Both database runs passed 403 assertions across 22 SQL test files, zero failures; note reversal/cancellation 79/79.
- PR #86 remains Draft/unmerged. No hosted migration or production data changed.


## Inventory adjustment atomic reversal — PR #87
- Draft PR #87 adds offsetting quantity adjustments for posted inventory movements, with exact inverse receipt/issue lines, independent approval/posting, and audited cancellation of unposted reversal adjustments.
- Original movements remain in the on-hand ledger as history; the posted offset nets them to zero. Reversing a receipt fails closed if the units have since been consumed and the offset would create negative stock.
- Scope is the current quantity-only inventory subledger. Inventory costing and general-ledger journal integration are not implemented by this PR.
- Exact head `49b51f19d0620edb19cfa3c4a872a128c975e331` passed Backend push/PR (`50331291933` / `50331321828`), CodeQL push/PR (`50331291917` / `50331321838`), and clean-room Database push/PR (`50331291767` / `50331321711`). Both database runs passed 437 assertions across 23 SQL files, zero failures; inventory reversal 34/34.
- PR #87 remains Draft/unmerged. No hosted migration or production data changed.
