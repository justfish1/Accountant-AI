# ETA evidence write trust boundary

## Why this boundary exists

ETA schema provenance and invoice preflight history are accounting evidence. A tenant member must not be able to manufacture a schema row that appears to have been retrieved from ETA PreProd, or write a successful preflight result without the backend having run schema validation.

The original RPCs accepted caller-supplied schema payloads, digests, validation status, and mapping snapshots while being executable by the authenticated role. Payload/digest consistency alone does not establish that a schema came from ETA, and a caller-supplied `valid` status is not proof that validation ran.

## Write path after this change

1. FastAPI authenticates the caller using the normal user JWT dependency.
2. The route checks that the caller belongs to the target organization and has the required owner/admin/accountant role.
3. For schema synchronization, the backend retrieves the schema from the configured ETA PreProd endpoint and verifies the response and digest before persistence.
4. For invoice preflight, the backend reads tenant-scoped invoice and mapping data, builds the unsigned document, validates it against the stored schema, and calculates the canonical document digest.
5. Only then does FastAPI call the server-only RPC using `SUPABASE_SERVICE_ROLE_KEY`. The verified user ID is passed as the actor.
6. The RPC sets the verified actor context for the existing private routine. That routine independently re-checks the actor's current organization membership and required role before writing evidence.

## Database permissions

- Authenticated and anonymous roles cannot execute either public ETA evidence write RPC.
- Authenticated and anonymous roles cannot execute the underlying private write routines.
- The server-only service role can execute the actor-parameterized public RPCs and the private routines.
- Authenticated members retain read access to tenant-scoped preflight history under the existing RLS policy.
- Direct table writes remain revoked. Existing schema digest/payload integrity checks and preflight mapping/invoice checks remain in place.

## Required backend configuration

Set `SUPABASE_SERVICE_ROLE_KEY` in the backend's secret manager or server environment before enabling the new migration in a running environment.

- Never place this value in `NEXT_PUBLIC_*` variables, frontend code, browser storage, logs, or client responses.
- Keep `SUPABASE_PUBLISHABLE_KEY` and the caller's access token for user-scoped reads and authorization checks.
- If the service-role key is absent, the trusted evidence write fails closed with HTTP 503; no fallback to caller-JWT writes is performed.
- Configure the secret separately in development, staging, and production. Do not copy it into the repository.

## Verification scope

The change adds:
- Backend API tests that assert the evidence RPCs use the server-only credential and pass the verified actor ID.
- pgTAP assertions that authenticated users cannot execute the write RPCs, service role can execute the trusted overloads, and the private routines still reject actors without the required organization role.
- Clean-room migration and database security tests on the exact PR head.

A passing clean-room test does not prove that a live ETA PreProd account is configured or that the backend runtime has the service-role secret. Those operational checks remain prerequisites for a controlled pilot. No live ETA submission, signing, or tax filing is performed by this workflow.
