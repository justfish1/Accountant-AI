# Pull Request Stack and Safe Review Order

## Purpose

This document records the currently open development PR dependency graph. It is a review aid, not permission to merge. All PRs below were observed as open and unmerged on 2026-12-18. Most are draft PRs. A passing workflow does not make a branch deployable or production-ready.

## Commercial invoices, settlements, and notes

`#20 → #21 → #23 → #24 → #25 → #26 → #27 → #28`

- #20: customer/supplier master data (base: `main`).
- #21: sales invoice and purchase bill drafts (base: #20 branch).
- #23: independent invoice approval and linked journal drafts (base: #21 branch).
- #24: audited invoice draft editing (base: #23 branch).
- #25: AR/AP receipts, payments, and invoice allocations (base: #24 branch). **Blocked:** GitHub reports `mergeable: false` / `dirty`; compare reports two commits behind its base; the recorded PR head has no exact-head CI result. A later branch revision passed CI but must not be substituted for exact-head evidence.
- #26: credit/debit notes and controlled journal workflow (base: #25 branch). Its recorded base SHA `1a94a8ad48a8fd1461ab6521f07cd96b5d3cfd22` is two commits behind PR #25's recorded head `092a777966cdd3a40378d303bba9f08eced52077`; its frontend, backend, CodeQL, and clean-room database checks passed on the recorded head, but GitHub reports `mergeable: false` / `dirty`. Refresh #26 against the current #25 head, resolve any resulting conflict, and rerun all exact-head checks before merge.
- #27: manual bank reconciliation (base: #26 branch). Its exact-head frontend, backend, CodeQL, and clean-room database checks passed. It must remain unmerged until #26 is resolved and the branch is refreshed against the resolved parent.
- #28: inventory item/warehouse/stock-adjustment foundation (base: #27 branch). Its exact-head frontend, backend, CodeQL, and database checks passed.

Do not bypass the #25/#26 mergeability blockers to merge #27 or #28.

## Inventory and fixed assets

- #29: fixed-asset foundation (base: #28 branch); frontend/database and backend/CodeQL checks passed on its recorded head.
- #30: fixed-asset depreciation-to-GL integration (base: #29 branch); frontend, backend, CodeQL, and database checks passed.
- #31: inventory costing and GL journal integration (base: #28 branch); frontend, backend, CodeQL, and database checks passed.
- #32: budgeting and budget-vs-actual reporting (base: #31 branch); backend, CodeQL, and database checks passed on its recorded head.
- #33: fixed-asset register and straight-line depreciation (base: #32 branch); frontend, backend, CodeQL, and database checks passed.
- #34: cash-flow activity mapping and monthly movement report (base: #33 branch); frontend, backend, CodeQL, and database checks passed.

Review #29/#30 and #33 together for overlapping fixed-asset scope before deciding which implementation is canonical. Do not merge both simply because their CI is green.

## Egyptian tax and ETA workflow

`#35 → #36 → #37 → #38 → #39 → #40 → #41 → #42 → #43 → #44`

- #35: Egyptian tax codes and invoice tax calculation.
- #36–#38: ERP-to-ETA master-data mapping, persistence, approval, and authoring.
- #39: authenticated ETA PreProd schema synchronization.
- #40–#41: invoice preflight and read-only preflight history.
- #42: local source-document end-to-end test harness.
- #43: bounded source download and streaming safety tests. The current PR head does not have an exact-head workflow result in the queried PR event; a workflow ran on a different branch/merge SHA. Rerun on the exact PR head before merge.
- #44: bounded OCR response parsing, evidence validation, decimal-safe arithmetic, and review-only extraction gates. Exact-head Edge Function and source-document E2E checks passed. No OCR provider is enabled.

ETA submission/signing is not implemented. Preflight and schema validation are not filing integration.

## Supplier-payment tests and commercial exports

- #45: supplier-payment lifecycle tests (base: #25 branch). The exact-head clean-room database workflow passed.
- #46: production-readiness and roadmap documentation (base: #45 branch). Frontend dependency audit, type-check, and production build passed on documentation head `8a32db0c1b0d185dfa5be0e22f067ddda736342f` (`50301296414`); later changes in this documentation branch are Markdown-only and do not alter application code.
- #47: spreadsheet-safe commercial CSV exports (base: #45 branch); frontend, Edge Function, and backend checks passed.
- #48: explicit API configuration for commercial workspaces (base: #47 branch); frontend and backend checks passed.
- #49: posted payment-reversal settlement lifecycle (base: #48 branch); exact-head frontend, backend, CodeQL, and clean-room database checks passed, including all 199 pgTAP assertions across 17 SQL test files.

Keep #47 → #48 → #49 in order. #46 is a documentation branch parallel to #47, not an application dependency of #47.

## Independent dependency updates

- #5, #6, #8, #9, and #10: backend dependency updates; exact-head backend and CodeQL checks passed.
- #12, #13, and #15: frontend dependency updates; exact-head frontend, backend, and CodeQL checks passed.
- #3 and #7 were closed as superseded by #50.
- #50: consolidated React/React DOM and type-package versions; exact-head frontend (`npm ci`, audit, type-check, build), backend, and CodeQL checks passed.

These PRs are still unmerged. Review changelogs and compatibility, then merge deliberately rather than assuming that green CI alone is sufficient.

## Merge/release gates

1. Resolve #25 and #26 mergeability/history blockers; refresh dependent branches in order.
2. Rerun all relevant workflows on each final exact PR head, not merely on an earlier head or merge SHA.
3. Review fixed-asset overlap between #29/#30 and #33.
4. Keep all production Supabase migrations, hosted schema changes, provider activation, and deployments out of this development merge sequence.
5. Obtain independent accounting, Egyptian tax, security, and operational reviews before a supervised pilot.
6. Do not merge or deploy any PR solely because this document lists passing checks.
## Refreshed canonical replacement stack (2026-12-18)

`#53 → #54 → #55` is the clean replacement chain after detecting stale parent snapshots in the original #25/#26/#27 stack:

- #53 refreshes AR/AP settlements on the latest PR #24 head. Exact head `697052a358c2bc66d21850fee703c289ab64be1d` passed frontend (`50303097427`), backend (`50303097446`), CodeQL (`50303097459`), and clean-room database checks (`50303097434`).
- #54 refreshes credit/debit notes on #53. Exact head `2da94936194b4e869e61a9d4badd7a039d1d81a6` passed frontend (`50303290369`), backend (`50303290439`), CodeQL (`50303290292`), and clean-room database checks (`50303290304`).
- #55 refreshes bank reconciliation on #54. Exact head `e40b31a449f4a83154c6d448829e8af0d5ad8e13` passed frontend (`50303480819`), backend (`50303480807`), CodeQL (`50303480833`), and clean-room database checks (`50303480856`). The clean-room run applied the full migration chain, passed all database assertions, and stopped the local stack.
- #51/#52 were intermediate refreshes based on the older PR #25 parent snapshot. They are not the canonical replacement stack.
- Keep original #25/#26/#27 and intermediate #51/#52 open until #53/#54/#55 finish exact-head validation and review. Then close the superseded PRs without merging duplicates.
- PR #25's original branch is dirty and behind its updated base; #53 starts from the current PR #24 head. This avoids force-pushing or rewriting the old branch.
