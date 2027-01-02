# Egyptian Tax Authority eInvoicing integration

## Current implementation boundary

The backend contains transport-independent Pydantic contracts for ETA eInvoicing submission acknowledgements and later submission-status responses. The contracts preserve the distinction between:

- HTTP `202` submission acknowledgement: the submission was accepted for further processing.
- Submission processing status: `in progress`, `valid`, `partially valid`, or `invalid`.
- Per-document status: `submitted`, `valid`, `invalid`, `rejected`, or `cancelled`.

The contracts validate ETA identifiers and preserve the mapping between the ERP `internalId` and the authority-assigned document UUID. They reject duplicate internal IDs in a response page and reject treating HTTP `200` as the submission acknowledgement.

The document-type catalogue foundation models ETA document types and their version metadata, including the distinct response shape for the full version endpoint (which identifies the type through `typeName` and does not require the catalogue summary `id`). It selects a published version active at a timezone-aware instant, checks the document type's own effective window, and safely decodes the authority-provided Base64 JSON Schema. It does not hard-code a document schema or claim to validate a complete invoice against JSON Schema yet. A live implementation must retrieve the current catalogue and version schema from ETA, persist the exact type/version used for each submission, and validate the generated document against that retrieved schema before signing.

## Pre-production client (simulated only)

`backend/app/integrations/eta/client.py` implements login, submission and status checks against the pre-production hosts. It has only been tested against a fake authority with made-up invoices. It has never reached ETA, does not sign documents, and is not wired to the API or UI.

## Not implemented

This is not a live ETA integration. The application does not currently:

- Construct a complete ETA invoice/credit-note/debit-note document from the accounting subledger.
- Validate generated documents with a complete JSON Schema validator against the retrieved ETA schema.
- Implement the ETA canonicalization and CADES-BES signature process.
- Load or manage an eSeal X.509 certificate or taxpayer-system credentials.
- Call the ETA submission API from the application (the client above is not wired in).
- Persist authority submission/document UUIDs or final validation errors.
- Support eReceipt transmission, cancellation, rejection, or the full statutory document catalogue.

No taxpayer credentials, certificates, or private keys belong in source control, chat, or ordinary database rows. A future live adapter must use an approved secret manager, allowlisted HTTPS endpoints, explicit taxpayer authorization, strict request/response logging with sensitive payload redaction, idempotency, retry/backoff, and a durable outbox. Test-environment validation must precede any production transmission.

## Official protocol references

- [ETA Get Document Types](https://sdk.invoicing.eta.gov.eg/api/02-get-document-types/): discover available document types and their version summaries.
- [ETA Get Document Type Version](https://sdk.invoicing.eta.gov.eg/api/04-get-document-type-version/): retrieve the active version metadata and Base64 JSON Schema.
- [ETA Invoice v1.0](https://sdk.invoicing.eta.gov.eg/documents/invoice-v1-0/): published invoice structure reference; not a substitute for the taxpayer's active version schema.
- [ETA Submit Documents](https://sdk.invoicing.eta.gov.eg/einvoicingapi/01-submit-documents/): signed JSON/XML, `POST /api/v1.0/documentsubmissions/`, and HTTP `202` with a submission UUID.
- [ETA Get Submission](https://sdk.invoicing.eta.gov.eg/einvoicingapi/09-get-submission/): paged status retrieval and overall/document processing states.
- [ETA Document Signature Creation](https://sdk.invoicing.eta.gov.eg/signature-creation/): canonicalization, SHA-256, CADES-BES signature, and signature embedding.
- [ETA Integration Practices](https://sdk.invoicing.eta.gov.eg/integrationpractices/): token caching and polling workflow.

This implementation intentionally does not infer statutory tax rates, classifications, or document requirements from examples. Those must be checked against the active ETA document type/version and reviewed by qualified Egyptian tax professionals.

## Offline JSON Schema validation

The backend now validates an in-memory ETA document against the Base64 JSON Schema returned by the selected document-type version. It uses the maintained `jsonschema` library, checks the schema itself before use, supports local fragment references, enforces standard JSON Schema formats, and rejects remote `$ref`, `$dynamicRef`, and `$recursiveRef` values so validation cannot trigger outbound resource retrieval. Validation errors are returned in deterministic order with document paths, schema paths, keywords, and messages.

This is a reusable validation primitive, not yet an end-to-end ETA document pipeline: it is not wired to invoice serialization or submission, does not persist the schema/version used, and does not replace ETA sandbox acceptance or qualified tax review.

## Invoice serialization prerequisites and mapping gaps

The current commercial-invoice ledger model is not sufficient by itself to produce a legally complete ETA invoice. Before implementing a serializer or enabling a transmission route, the company must supply and approve these mappings:

- Issuer profile: ETA registration number, legal name, registered branch code, issuer address, and the correct taxpayer activity code.
- Receiver profile: ETA party type, tax/national/foreign identifier where applicable, legal name, and address subject to the authority's conditional rules.
- Every invoice line: ETA item classification (GS1 or EGS), approved item code, ETA unit-of-measure code, quantity, unit value, and any required item-level pricing details.
- Tax mapping: company tax-code snapshot to ETA tax type and subtype codes. An internal tax category or configured percentage is not, by itself, proof of a valid ETA tax code.
- Monetary policy: currency conversion source/rate where currency is not EGP, five-decimal precision, rounding policy, discount/fee treatment, and reconciliation of line and document totals.
- Document lifecycle: stable unique internalId, the exact active ETA document type/version/schema used, and durable mapping of each submission/document UUID to the ERP invoice.

These values must come from verified company/partner/product master data and approved ETA code tables. They must never be guessed from descriptions or inferred from the accounting ledger. Until these mappings exist, the product must not offer a submit-to-ETA action or represent a locally generated draft as an authority-compliant invoice.


## Typed ETA Invoice v1.0 document contract

A strict, transport-independent Pydantic contract now models the published Invoice v1.0 document fields for issuer/receiver profiles, addresses, line items, unit values, taxable items, tax totals, and document totals. It rejects unknown fields, requires a registered branch code for an Egyptian business issuer, rejects an issuer branch code on the receiver address, enforces UTC issue timestamps and five-decimal monetary precision, and requires conversion details for non-EGP unit values.

The builder accepts only a fully enriched source mapping and preserves Python `Decimal` values to avoid floating-point rounding before a later JSON encoding step. It does not map existing ERP invoice rows to ETA fields, does not compute statutory totals or tax classifications, does not add a signature, and does not transmit anything. The active authority-provided JSON Schema must still be used to validate every document after mapping. The type is a foundation for a future adapter, not evidence of ETA compliance or permission to submit.

The Invoice v1.0 contract has also been expanded to represent the optional purchase/sales order references, proforma invoice number, payment and delivery structures, line-level discounts, value differences, taxable fees, and item discounts. It now rejects duplicate tax-type entries within a line and duplicate tax totals at document level, and requires the documented identity/address fields for an Egyptian business receiver. These are structural checks only; the live version-specific ETA JSON Schema remains authoritative for all final constraints.

The typed invoice builder can now optionally be run through the offline ETA JSON Schema validator in one call using `build_and_validate_eta_invoice_v1_document`. The caller must provide the Base64 schema retrieved for the exact active document type/version. The helper performs no network requests and raises a structured validation exception containing deterministic field paths and keywords when the document fails that schema. The typed contract also checks the ETA-published monetary reconciliation equations for line sales values (quantity × EGP unit value), percentage discounts, line net totals, document sales/discount/net totals, optional item-discount totals, grouped tax totals, and gross total after document-level discount. Monetary comparisons use the published ±0.5 tolerance to avoid rejecting otherwise valid rounding differences. These checks catch inconsistent input data before the active-schema validation step; they do not calculate tax or infer missing master data. The detailed line-total formula and tax-type-specific bases remain subject to the active ETA schema and authority-side validation. The ERP-to-ETA master-data mapping and schema-version persistence are still not wired into the commercial-invoice workflow.

### Additional ETA line-level calculation checks

The offline Invoice v1.0 contract now checks the published ETA equations for percentage-based T5–T12 taxable fees and T13–T20 non-taxable fees, reconciles the optional `totalTaxableFees` aggregate to T5–T12 amounts, enforces zero rates for fixed-amount T3 and T6 items, validates T4 withholding against net total less item discounts, and validates the T2 table-tax percentage base using net total, taxable fees, value difference, and T3 fixed tax. It also reconciles each line's total against net total, the supplied tax items, withholding, and item discounts. These comparisons use the published ±0.5 tolerance. The contract does not yet locally recompute the T1 VAT formula or infer any tax subtype; those remain subject to the exact active ETA schema, approved code tables, and ETA-side validation. This calculation layer is a preflight consistency check, not tax advice or a substitute for ETA sandbox acceptance.

The offline invoice calculation preflight now also checks the published T1 VAT equation using net total, T5–T12 taxable fees, value difference, and any T2 percentage/T3 fixed table-tax amounts. This check is bounded by the ETA-published rounding tolerance and remains subordinate to the exact active JSON Schema and ETA's own validators. The implementation deliberately does not infer tax subtypes or taxpayer-specific tax treatment.


## Explicit ERP master-data mapping foundation

A new offline mapping adapter accepts a normalized ERP invoice snapshot plus explicit, taxpayer-approved ETA mappings for the issuer, receiver by partner ID, item type/code/unit by item ID, and tax type/subtype by internal tax-code ID. It refuses to build a document when any required receiver, item, or tax mapping is missing, and it rejects multiple internal tax codes collapsing to the same ETA tax type on one invoice line. Document tax totals are grouped from the supplied line tax amounts; the adapter does not calculate statutory tax or infer a subtype, item code, unit, taxpayer activity, or party identity.

This is a transport-independent mapping foundation only. It is not connected to the live commercial-invoice database/API, does not persist mapping approvals or schema versions, and does not sign or submit. The generated document must still pass the exact active ETA JSON Schema and qualified Egyptian tax review. The mapping records supplied by the caller must be verified against the taxpayer's approved ETA master data.


## Persisted ETA master-data configuration

A new database migration adds company-scoped persistence for issuer profiles, partner-to-ETA receiver mappings, inventory-item-to-ETA item/unit mappings, and internal-tax-code-to-ETA tax mappings. Each mapping begins as pending and can be approved only by a different organization owner, administrator, or approver. Approval is audited. Authenticated members receive read-only access through organization-scoped RLS; direct browser writes are denied and backend service-role writes remain server-side.

The migration also stores the exact retrieved ETA document-type version, effective window, JSON Schema payload, retrieval timestamp, and SHA-256 digest per company. This creates a durable basis for later invoice preflight to record which schema was used. It does not yet fetch the schema, validate persisted invoice snapshots, connect mapping rows to the invoice serializer, or transmit to ETA. All item/tax/party codes remain taxpayer-supplied and require review against the active authority catalogue.


### Read and approve API foundation

- `GET /v1/companies/{company_id}/eta/master-data` reads issuer, partner, item, tax, and schema-version records through the caller's JWT and organization-scoped RLS. It deliberately omits raw schema JSON from the listing response.
- `POST /v1/companies/{company_id}/eta/master-data/approve` invokes the database approval RPC for one mapping kind and ID. The database remains authoritative for organization role checks, pending-state checks, and creator/approver separation.
- API tests cover tenant-scoped query filters, authenticated forwarding, RLS denial, invalid mapping kinds, approval RPC calls, and transport failures.
- Mapping create/update API routes and a UI workflow remain outstanding. The read/approval API does not imply that mappings can already be authored through the product UI.


## Authenticated ETA mapping authoring (draft PR #38)

The mapping workspace now includes a company-scoped options endpoint for existing active partners, inventory items, and tax codes. The UI uses those records as selectors rather than asking users to paste internal UUIDs. Users can create issuer, partner, item, and tax mappings with explicit ETA-provided values. The UI also allows the original creator to edit their own pending draft.

The database write path is a restricted `SECURITY DEFINER` RPC in the private schema, exposed through an invoker wrapper. It checks the authenticated actor's organization membership and role, verifies the company and same-company source records, rejects unknown payload fields, and writes an audit event. Authenticated users still cannot write mapping tables directly. Pending drafts can only be edited by their creator; approved mappings are not editable. Every saved record remains pending until a different authorized approver approves it. The database remains authoritative; UI role checks are only presentation controls.

The API validates mapping-kind-specific payload fields and UUIDs, forwards the caller's JWT, and handles permission and transport errors. Tests cover strict payload validation, company-scoped source options, save requests, and permission denial. pgTAP tests cover creation, pending-draft edit, audit logging, creator-only edit, unknown-field rejection, and auditor denial. These checks must pass in CI before this feature is considered verified.

This authoring workflow does not retrieve ETA codes automatically and deliberately does not suggest or infer statutory classifications, item codes, unit codes, party types, tax types, or subtypes. A taxpayer must supply verified values from its own approved ETA records. Approved mappings remain immutable to preserve the audit trail.


## ETA PreProd schema synchronization

- `POST /v1/companies/{company_id}/eta/master-data/schemas/sync` retrieves one requested document type from the official ETA PreProd catalogue.
- The backend authenticates using ETA OAuth 2.0 client credentials at the PreProd identity service, lists document types, selects the highest published version active at the current timezone-aware instant, then fetches the full version schema.
- In intermediary mode, the request uses the single taxpayer ID from an approved company issuer profile in the ETA `onbehalfof` header. If approved profiles disagree or are absent, the sync is rejected.
- The decoded JSON Schema is checked offline; remote `$ref`, `$dynamicRef`, and `$recursiveRef` are rejected. The original Base64 schema and SHA-256 digest are stored with version/effective dates through a tenant-authorized, audited database RPC.
- Credentials are server-side settings only: `ETA_PREPROD_CLIENT_ID`, `ETA_PREPROD_CLIENT_SECRET`, and optionally `ETA_PREPROD_INTERMEDIARY_MODE=true`. No credentials are committed, exposed to the browser, or copied into the database.
- PreProd identity/API hosts are fixed in the backend. TLS verification remains enabled. ETA documents that PreProd uses an internally issued root certificate; operators must install the official test root CA in the backend runtime trust store rather than disabling certificate verification.
- This path only retrieves and stores schemas. It does not submit documents, create signatures, poll submissions, or contact the production ETA environment. A taxpayer must still review the selected document type and schema before relying on it.



## Commercial invoice ETA preflight (draft PR #40)

A read-only endpoint now prepares an approved EGP sales invoice for ETA Invoice v1.0 validation:

- `POST /v1/companies/{company_id}/commercial-invoices/{invoice_id}/eta-preflight`
- Requires an independently approved invoice (or one with a linked journal draft), a saved tax calculation, and an explicit inventory-item selection for every invoice line.
- Uses only approved company issuer, partner, item/unit, and tax mappings. It never infers ETA identifiers or statutory classifications.
- Selects the stored ETA Invoice schema active at the caller-supplied UTC issue timestamp, which must match the invoice's document date.
- Restricts this first iteration to EGP sales invoices. Purchase bills, foreign currency conversion, reverse charge, discounts, and unsupported ETA tax treatments remain out of scope.
- The commercial-invoice screen lets an authorized user select active inventory items with approved ETA mappings, enter the actual issue timestamp, choose an approved issuer branch, and review the unsigned document or schema errors.
- Persists each completed schema check as an immutable, tenant-scoped audit record containing the invoice/schema references, explicit approved issuer/partner/item/tax mapping IDs, schema and generated-document SHA-256 hashes, issue timestamp, result, bounded validation messages, actor, and timestamp. The full taxpayer document is not stored in the audit table.
- Returns the unsigned document preview and schema validation errors. It does not create an accounting journal, sign, transmit, or poll ETA.

This is a validation aid, not an invoice submission workflow or tax/legal approval. A qualified Egyptian accountant/tax reviewer must verify the taxpayer's mappings and the result. The exact active ETA schema remains authoritative.


### ETA invoice preflight audit history (draft PR #41)

- `GET /v1/companies/{company_id}/commercial-invoices/{invoice_id}/eta-preflight-runs`" returns the latest 1–100 immutable preflight records for one company invoice through the caller's JWT and database RLS.
- The endpoint verifies company and invoice visibility before querying audit rows and never returns the generated taxpayer document.
- The commercial-invoice workspace displays prior checks with result, issue time, recorded time, schema reference, shortened document hash, and validation-error count.
- History is read-only; it cannot edit, delete, sign, submit, or change accounting records.
- Backend tests cover scoped filtering and denial when the invoice is not visible.
