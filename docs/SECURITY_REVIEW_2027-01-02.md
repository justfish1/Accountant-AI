# Internal security review, 2027-01-02

A self-review by the author of part of the code. It is not a penetration test and does not replace one before real customer data is used.

## Checked on a database built from the migrations

- Row level security is on for every public table.
- Every public view runs with the caller's rights.
- Anonymous users can execute no application function.
- Every `security definer` function pins `search_path`.
- The only direct client write is the insert of invoice extraction reviews, limited by policy.

`supabase/tests/database/security_invariants.test.sql` now fails if a migration breaks any of these.

CSV export neutralises spreadsheet formulas.

## Fixed

- API documentation is off unless `API_DOCS_ENABLED=true`.
- Responses are `no-store` and send HSTS; declared bodies over 2 MiB are refused.
- The web app sends HSTS and a limited Content-Security-Policy.
- (Already in place) Dependabot watches dependencies.

## Open

- No multi-factor authentication in the application.
- No rate limiting; configure it at the hosting layer. The body limit does not cover chunked requests.
- The Content-Security-Policy does not restrict scripts.
- The repository is public.
- No independent penetration test, and no live test of the hosted configuration.
