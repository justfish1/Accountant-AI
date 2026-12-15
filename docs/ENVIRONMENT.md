# Runtime configuration

The API reads configuration from environment variables. Do not commit real keys.

Required for authenticated routes:
- `SUPABASE_URL`: the project URL.
- `SUPABASE_PUBLISHABLE_KEY`: the project's publishable key. This is designed for client use; it is not a service-role or secret key.

For the current development project:
- `SUPABASE_URL=https://jsrlcrcullwzbrelkfit.supabase.co`

The API validates access tokens by calling Supabase Auth's `/auth/v1/user` endpoint. It does not decode unverified JWT payloads or trust user-editable metadata for authorization.

The `/health` endpoint remains public and does not reveal configuration. The `/v1/auth/me` endpoint requires `Authorization: Bearer <access-token>`.

No service-role key is required by this authentication foundation. Never put a Supabase secret or service-role key in browser code, a public repository, or a `NEXT_PUBLIC_*` variable.

The authenticated `GET /v1/organizations` route forwards the verified user's access token to PostgREST and relies on the database's membership RLS policy. It does not use a service-role key or trust a caller-supplied organization ID for membership discovery.
