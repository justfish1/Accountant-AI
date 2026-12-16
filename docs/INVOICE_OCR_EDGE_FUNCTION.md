# Invoice OCR Edge Function

The `extract-invoice-document` Edge Function connects the verified private-document lifecycle to a separately operated OCR adapter.

## Request

Authenticated POST request:

```json
{ "document_id": "verified-source-document-uuid" }
```

The function revalidates the caller's session and organization accounting role, reads document metadata through the caller's RLS scope, requires an uploaded invoice, checks the reserved private-storage path, retrieves the source object using the server secret, and recomputes SHA-256 before sending any bytes to the adapter.

## Required Edge Function secrets

- `INVOICE_OCR_ADAPTER_URL`: HTTPS endpoint implementing the adapter contract.
- `INVOICE_OCR_ADAPTER_ALLOWED_HOST`: exact approved hostname for the adapter (no scheme, path, port, or wildcard); the endpoint must match it exactly.
- `INVOICE_OCR_ADAPTER_KEY`: bearer credential for that adapter.
- `INVOICE_OCR_DATA_PROCESSING_APPROVED=true`: explicit operator approval to send invoice contents to the configured external processor.
- `INVOICE_OCR_PROVIDER_NAME`: optional audit label (defaults to `configured-adapter`).
- `INVOICE_OCR_MODEL`: optional model/version label.

The Supabase platform's `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEYS`, and `SUPABASE_SECRET_KEYS` are also required. Do not commit any credentials or invoice content to the repository.

## Adapter contract

The function sends JSON containing `document_id`, `file_name`, `media_type`, `sha256`, `content_base64`, `language_hint`, and `required_output`. The adapter must respond with a JSON object matching the strict invoice extraction contract. Supported document media types are PDF, JPEG, and PNG, up to 15 MiB.

The Edge Function validates all returned fields, forces `status=needs_review`, and stores each attempt through the service-role-only `save_invoice_extraction_attempt` RPC, which serializes attempt allocation per source document to avoid concurrent workers reusing an attempt number. The database trigger also verifies the source digest and emits the audit event. The database enforces the verified source digest, tenant scope, append-only evidence, and audit event. It never creates or posts a journal entry.

## Operational state

The function is deployable and tested independently, but it will return an explicit `503` until an operator configures the adapter URL, exact allowed host, key, and approves external processing. A real OCR adapter, its privacy/data-processing terms, Arabic invoice accuracy, and production credentials must be verified before enabling the approval flag.
