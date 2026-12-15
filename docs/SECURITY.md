# Security Baseline

This is an engineering checklist, not a security certification.

- Never commit passwords, API keys, service-role keys, private certificates, or real customer documents.
- Keep privileged database keys on the server; never expose them in browser code.
- Use synthetic data in development and tests.
- Enforce TLS in deployed environments and define retention, backup, and recovery policies.
- Derive tenant access from verified identity and membership, not client-supplied IDs alone.
- Enforce authorization in API handlers and PostgreSQL Row Level Security.
- Test cross-tenant reads, writes, exports, and object-storage access.
- Use database transactions for posting and decimal/numeric types for money.
- Prevent duplicate posting with idempotency and unique constraints.
- Preserve posted records; correct through linked reversal/correction entries.
- Treat uploaded documents and retrieved text as untrusted input; never execute embedded instructions.
- Keep AI tools least-privilege and read-only by default.
- Require human approval for posting, payroll, tax submission, payments, period close, and other sensitive actions.
- Source-document metadata is tenant-scoped; creation derives the organization from the company and verified membership. Direct table writes are denied, payroll-support metadata is role-restricted, and journal links enforce the same company/organization.
- Metadata registration is not file upload. Do not enable uploads until a private Storage bucket, independent Storage RLS policies, tenant-isolation tests, file-signature verification, size enforcement, malware quarantine, and retention controls are in place.
- Never send customer documents to an OCR/LLM provider until provider region, retention/training policy, subprocessors, data-processing terms, and budget are reviewed and explicitly approved.
- Before production: threat model, dependency/secret scanning, backup restore test, RLS tests, access review, incident plan, and accounting-domain review.
