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

## Web frontend

The Next.js frontend lives in `frontend/`. Copy `frontend/.env.example` to `.env.local` and set:
- `NEXT_PUBLIC_SUPABASE_URL`: same Supabase project URL.
- `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`: publishable key only.
- `NEXT_PUBLIC_API_BASE_URL`: FastAPI origin, e.g. `http://localhost:8000`.

The API accepts browser requests only from comma-separated origins in `FRONTEND_ORIGINS`; its development default is `http://localhost:3000`. Set the exact deployed frontend origin before hosting. Do not use a wildcard origin.

## Backend container

The backend can be packaged from the repository's `backend/` directory:

```bash
docker build -t accountant-ai-api:local ./backend
docker run --rm -p 8000:8000 \
  -e SUPABASE_URL="https://your-project.supabase.co" \
  -e SUPABASE_PUBLISHABLE_KEY="your-publishable-key" \
  -e FRONTEND_ORIGINS="https://your-frontend.example" \
  accountant-ai-api:local
```

The image runs Uvicorn as a non-root user and exposes a `/health` health check. The Docker build context excludes local environment files, virtual environments, tests, and Git metadata. Supply environment values through the hosting platform's secret/environment settings; never bake keys into the image or commit real values. The container definition is a packaging foundation, not evidence that the API has been deployed or security-reviewed for production.
