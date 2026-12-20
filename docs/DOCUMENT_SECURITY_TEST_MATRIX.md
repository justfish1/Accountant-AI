# Document security test matrix

This matrix distinguishes deterministic handler tests from database policy tests and live hosted integration. A passing mock-based test does not prove that the hosted Supabase project, browser session, Storage service, or email/OCR provider is correctly configured.

## Automated coverage in PR #105

| Area | Coverage | Validation |
|---|---|---|
| File verification primitives | PDF/JPEG/PNG signatures, declared size, maximum size, SHA-256, accounting-role allowlist | Deno tests |
| Verification handler | Caller authentication, uploader binding, current membership re-check, reserved path, pending/verified lifecycle, Storage read/delete, invalid-file rejection/quarantine, service-role finalization, digest provenance | Injectable-handler Deno tests |
| Download URL contract | Document UUID, allowed lifecycle status, exact tenant/company/document path, path encoding, filename encoding, signed URL origin and path validation | Deno tests |
| Download handler | Caller JWT for metadata/RLS, hidden metadata denial, lifecycle and path gates, privileged Storage signing, exact signed-object path binding, verified actor and TTL in audit call, audit-failure fail-closed behavior | Injectable-handler Deno tests |
| Invoice extraction handler | Verified invoice metadata, current accounting role, source digest, provider host and processing-consent gates, bounded provider output, evidence validation, review-only persistence, no journal creation | Injectable-handler Deno tests |
| Database download audit RPC | Auditor vs payroll access, accountant payroll access, organization membership, status gate, 60-second maximum expiry, audit actor/document/TTL, execute grants | Clean-room pgTAP test |
| CI trigger | Database tests run when supabase/tests/** changes in a pull request | GitHub Actions workflow |

## Explicitly not covered yet

- Live two-user/two-organization browser/API tests against a running Supabase Auth, PostgREST, and Storage stack.
- Real Storage signed URL issuance and retrieval through the hosted/local Storage service.
- Membership removal races during a real browser upload/download session.
- Malware scanning and deep PDF/image parsing. Signature checks and SHA-256 are not antivirus scanning.
- Real OCR provider credentials, Arabic/English invoice accuracy, provider privacy terms, and end-to-end extraction evaluation. Handler tests use a synthetic provider response only.
- Independent application-security review.

## Release boundary

Do not treat these tests as production certification. The application remains a development foundation until the live integration matrix, operational recovery controls, independent accounting/security review, and statutory/localization requirements are complete.
