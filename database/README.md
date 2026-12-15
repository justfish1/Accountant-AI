# Database schema baseline

The canonical initial PostgreSQL schema is in `schema.sql`.

## Scope
Organizations, memberships, companies, branches, accounting periods, accounts, journal entries, journal lines, and audit events.

## Security model
- RLS is enabled on every public table.
- Authenticated browser users can read rows only when they have a matching organization membership.
- No browser-side write policies are created. Writes must pass through the authenticated application API.
- Membership provisioning and role changes are privileged server-side operations.
- Do not expose service-role or database-owner credentials to the browser.

## Important implementation notes
- The schema is a reviewed starting point, not yet applied to a hosted database.
- Journal line constraints enforce positive debit XOR positive credit.
- Cross-company foreign keys prevent linking a journal line to an account in another company.
- A cross-row balance invariant cannot be expressed as a simple CHECK constraint. The posting service must sum debit and credit using Decimal/numeric arithmetic and post in one transaction; a database posting routine/trigger can be added after integration tests.
- Posted-entry immutability, period status enforcement, sequence allocation, and audit event creation must be enforced in the transaction layer before production.
- No Data API grants are added. Supabase changed the default exposure behavior for new tables in 2026; if the browser Data API is later needed, explicitly review GRANTs together with RLS.

## Provisioning
Do not apply this schema until the owner approves the Supabase organization, region, and current project cost. Apply in a disposable development project first, then verify policies and constraints with test identities.
