# ACCOUNTANT AI — Current Delivery Status

Snapshot date: 2026-12-18  
Default branch: `main`  
Supabase development project: `ACCOUNTANT-AI` (Frankfurt)  
Release decision: **development and synthetic-data testing only — not production-ready**

## Why this document exists

A large part of the current implementation is held in stacked draft pull requests. Code in an open PR is not part of `main`, is not a released feature, and must not be counted as delivered merely because an earlier commit passed CI. This snapshot separates merged baseline, unmerged development, exact-head evidence, and release blockers.

## Merged baseline

- PR #84 (live tenant-isolation review) was merged into `main` on 2026-12-18 as commit `aea49f69d706096d76b3d7a3b352df6dcf984dbf`. Backend, Python CodeQL, JavaScript/TypeScript CodeQL, and test checks passed on its exact head.
- The main branch contains the Arabic RTL Next.js authentication/dashboard foundation, FastAPI backend, PostgreSQL accounting core, organization/company membership, chart of accounts, accounting periods, journal draft/approval/posting/reversal controls, posted-only ledger and financial reports, private document intake/verification/download, and review-first invoice-extraction scaffolding.
- The live development Supabase project was checked read-only. All 12 exposed application tables have RLS and membership-scoped SELECT policies. Authenticated table grants are read-only except INSERT on the narrowly constrained invoice-extraction review table; no anon table grants were returned. See `docs/TENANT_ISOLATION_REVIEW.md`.
- Supabase was reported ACTIVE_HEALTHY. No migrations, data writes, deployments, or provider activation were performed during this status review.

## Current stacked commercial and operational development

The following branches are open and unmerged. They are development candidates, not released product capabilities.

### Canonical commercial/inventory/fixed-asset stack

- `#20 → #21 → #23 → #24 → #53 → #54 → #55 → #56`: customer/supplier foundation, sales/purchase invoice drafts and approval, invoice editing, refreshed AR/AP settlements, refreshed credit/debit notes, refreshed bank reconciliation, and refreshed inventory foundation.
- From #56, one branch continues `#57 → #58` for inventory costing/GL and budgeting.
- A second branch continues `#59 → #60` for fixed-asset foundation and depreciation/GL.
- The next operational safeguards continue `#60 → #68 → #72 → #74 → #76 → #78 → #79 → #80`: block generic subledger reversals, include notes in allocations, reject future-dated reconciliation matches, require monthly depreciation periods, block generic reversal of reconciled bank journals, and add fixed-asset depreciation/payment reversal workflows.
- PR #82 is a separate cancellation branch based on #80, covering unposted fixed-asset and payment reversal drafts.
- PR #81 is also based on #80 and adds atomic commercial-invoice reversal. Its child PR #83 adds cancellation for unposted invoice reversals.
- The latest extension is `#83 → #85 → #86 → #87`: atomic credit/debit note reversal, cancellation of unposted note reversals, then atomic inventory-adjustment reversal.

Do not merge child PRs before their parents. Do not merge old and refreshed implementations of the same feature. The refreshed #53/#54/#55 chain supersedes stale #25/#26/#27; #58 is the refreshed budgeting path; #66 refreshes bounded invoice-source streaming work on the current source-document E2E base.

### Other parallel stacks

- `#45 → #47 → #48 → #49`: supplier-payment lifecycle tests, spreadsheet-safe commercial CSV exports, explicit API configuration for commercial workspaces, and posted-payment-reversal settlement handling.
- PR #46 is a documentation-only refresh based on #45; it is not an application dependency of #47.
- PR #66 is the current bounded invoice-source read/streaming and OCR-response-safety refresh on the source-document E2E base. Do not merge the stale/non-mergeable PR #43 instead.
- PR #50 is an independent React/React DOM dependency-alignment PR based on main.
- Dependabot PRs #5, #6, #8, #9, #10, #12, #13, and #15 remain separate dependency updates requiring changelog/compatibility review.

## Exact-head CI evidence at this snapshot

- PR #83 head `90f2a700b`: Backend, CodeQL Python, CodeQL JavaScript/TypeScript, and clean-room database migration checks passed.
- PR #85 head `12e80dfe1`: Backend, CodeQL Python, CodeQL JavaScript/TypeScript, and clean-room database migration checks passed.
- PR #84 head `17296a604c6248df33d00ab69b1a3eadf3c4bd75`: all four checks passed; this PR is merged.
- PR #87 previously passed Backend, CodeQL, and database migration checks on ancestor commit `49b51f19d`, but subsequent commits changed the stack. The current PR #87 head was advanced to `f30001443a2eb6ad4955d59b7ec5e5e862687ba4` to add a cross-tenant reversal-denial assertion (35 planned pgTAP assertions). No workflow result was available for this exact head at the time of this snapshot.
- PR #86 current head `5d32bf87298bc0fdc12f686c64ab063cccf17500` has no exact-head CI result available in this snapshot. Earlier ancestor `34cc299e9` had Backend and CodeQL runs, but that does not validate the current head or its database migration.
- Do not infer success for a current PR head from a prior ancestor, a merge SHA, or another stacked PR.

## Supabase migration boundary

The hosted development database was assembled iteratively and its recorded migration history does not yet represent the complete ordered baseline in the repository. The clean-room CI database is separate from the hosted project. Do not run `supabase db push`, apply the full repository baseline, or deploy reversal migrations to the hosted project until a deliberate migration-baseline reconciliation and reviewed staging plan exist.

## Release blockers

1. Reconcile and review the stacked PR graph; validate exact final heads and merge in dependency order.
2. Complete hosted end-to-end security tests with two synthetic tenants across Data API, API routes, document upload/list/read/download, signed URLs, payroll restrictions, and membership removal/session behavior.
3. Add malware scanning and safe/deep PDF/image parsing; signature, size, and hash checks are not antivirus.
4. Select and approve OCR and model providers, data-processing terms, credentials, privacy controls, budgets, retries, and Arabic/English/mixed-document evaluation. Providers remain disabled unless explicitly configured and approved.
5. Add sourced Egyptian accounting/tax references, effective-dated rules, independent professional review, and validated Egyptian e-invoicing requirements. ETA schema/preflight is not an ETA submission/signing integration.
6. Complete the agreed V1 product scope, including customer/supplier workflows, controlled invoices and settlements, English LTR, invitations, reports, and the remaining accounting controls.
7. Rehearse backups/restores, monitoring, alerting, incident response, rate limits, load/performance, and recovery objectives.
8. Complete independent accounting, Egyptian tax, security, and operational reviews before a supervised pilot.
9. Deploy and test a controlled staging environment before any production release.
10. The GitHub repository is currently public; it must be made private before production. No repository-visibility change was made in this work.

## Safe next sequence

1. Obtain exact-head CI for PRs #86 and #87 after the latest changes; fix failures rather than weakening tests.
2. Review #85–#87 SQL, authorization, reversal state transitions, audit events, lock ordering, and cancellation behavior; keep these changes on their current stack.
3. Continue dependency-ordered validation of #80–#83 and the parent branches, without merging stale duplicates.
4. Reconcile the hosted Supabase migration baseline separately from feature-branch development.
5. Refresh this document whenever the main branch, exact PR heads, CI evidence, or hosted database state changes.

No production deployment, hosted schema mutation, provider activation, or real-customer data processing is authorized by this document.
