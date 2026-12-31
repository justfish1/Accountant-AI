import { createInvoiceExtractionHandler } from "./handler.ts";

const baseUrl = "https://project.supabase.co";
const userId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const documentId = "30000000-0000-4000-8000-000000000031";
const organizationId = "10000000-0000-4000-8000-000000000031";
const companyId = "20000000-0000-4000-8000-000000000031";
const storagePath = organizationId + "/" + companyId + "/" + documentId + "/original";
const validPdf = new TextEncoder().encode("%PDF-1.7\n1 0 obj\n<<>>\nendobj\n%%EOF");
const digest = "45a0c9cb285de42be92202ecf987556bbed9edd6095dae9e4152cb1f477977ce";
const document = {
  id: documentId,
  organization_id: organizationId,
  company_id: companyId,
  original_filename: "invoice.pdf",
  declared_media_type: "application/pdf",
  byte_size: validPdf.length,
  category: "invoice",
  status: "uploaded",
  storage_bucket: "accounting-documents",
  storage_path: storagePath,
  sha256: digest,
};
const extraction = {
  document_language: "ar",
  supplier_name: "شركة تجريبية",
  invoice_number: "INV-001",
  issue_date: "2026-12-01",
  currency: "EGP",
  subtotal: "100.00",
  tax_total: "15.00",
  grand_total: "115.00",
  lines: [],
  evidence: [
    { field_path: "supplier_name", excerpt: "شركة تجريبية" },
    { field_path: "invoice_number", excerpt: "INV-001" },
    { field_path: "issue_date", excerpt: "2026-12-01" },
    { field_path: "currency", excerpt: "EGP" },
    { field_path: "subtotal", excerpt: "100.00" },
    { field_path: "tax_total", excerpt: "15.00" },
    { field_path: "grand_total", excerpt: "115.00" },
  ],
  warnings: [],
  confidence: 0.95,
  status: "needs_review",
};

function isOcrProviderCall(rawUrl: string): boolean {
  try {
    return new URL(rawUrl).hostname === "ocr.example.com";
  } catch {
    return false;
  }
}

function makeRequest(id = documentId, authorization = "Bearer user-token") {
  return new Request(baseUrl + "/functions/v1/extract-invoice-document", {
    method: "POST",
    headers: { Authorization: authorization, "Content-Type": "application/json" },
    body: JSON.stringify({ document_id: id }),
  });
}

function makeDependencies(options: {
  metadata?: unknown;
  authStatus?: number;
  memberships?: unknown;
  bytes?: Uint8Array;
  providerStatus?: number;
  providerResponse?: unknown;
  providerRawBody?: string;
  saveStatus?: number;
  noProviderConfig?: boolean;
  processingApproved?: boolean;
  adapterUrl?: string;
} = {}) {
  const calls: Array<{ url: string; init?: RequestInit }> = [];
  const fetcher: typeof fetch = async (input, init) => {
    const url = String(input);
    calls.push({ url, init });
    if (url.endsWith("/auth/v1/user")) {
      return Response.json({ id: userId }, { status: options.authStatus ?? 200 });
    }
    if (url.includes("/rest/v1/source_documents?")) {
      return Response.json(options.metadata ?? [document]);
    }
    if (url.includes("/rest/v1/organization_members?")) {
      return Response.json(options.memberships ?? [{ role: "accountant" }]);
    }
    if (url.includes("/storage/v1/object/accounting-documents/")) {
      const bodyBytes = (options.bytes ?? validPdf).slice();
      return new Response(bodyBytes.buffer as ArrayBuffer, { status: 200 });
    }
    if (url === (options.adapterUrl ?? "https://ocr.example.com/v1/extract")) {
      if (options.providerRawBody !== undefined) {
        return new Response(options.providerRawBody, {
          status: options.providerStatus ?? 200,
          headers: { "Content-Type": "application/json" },
        });
      }
      return Response.json(options.providerResponse ?? extraction, {
        status: options.providerStatus ?? 200,
      });
    }
    if (url.endsWith("/rest/v1/rpc/save_invoice_extraction_attempt")) {
      return Response.json([{ id: "attempt-1", status: "needs_review" }], {
        status: options.saveStatus ?? 200,
      });
    }
    return new Response("unexpected request", { status: 500 });
  };
  const getEnv = (name: string) => {
    const values: Record<string, string | undefined> = {
      SUPABASE_URL: baseUrl,
      SUPABASE_PUBLISHABLE_KEYS: JSON.stringify({ default: "publishable-test" }),
      SUPABASE_SECRET_KEYS: JSON.stringify({ default: "sb_secret_test" }),
      INVOICE_OCR_ADAPTER_URL: options.noProviderConfig ? undefined : (options.adapterUrl ?? "https://ocr.example.com/v1/extract"),
      INVOICE_OCR_ADAPTER_ALLOWED_HOST: options.noProviderConfig ? undefined : "ocr.example.com",
      INVOICE_OCR_ADAPTER_KEY: options.noProviderConfig ? undefined : "adapter-secret",
      INVOICE_OCR_DATA_PROCESSING_APPROVED: options.processingApproved === false ? "false" : "true",
      INVOICE_OCR_PROVIDER_NAME: "synthetic-test-provider",
      INVOICE_OCR_MODEL: "test-model",
    };
    return values[name];
  };
  return { dependencies: { getEnv, fetcher }, calls };
}

Deno.test("rejects unauthenticated and malformed extraction requests", async () => {
  const first = makeDependencies();
  const unauthorized = await createInvoiceExtractionHandler(first.dependencies)(makeRequest(documentId, ""));
  if (unauthorized.status !== 401 || first.calls.length !== 0) throw new Error("Unauthenticated extraction was not rejected");

  const second = makeDependencies();
  const malformed = await createInvoiceExtractionHandler(second.dependencies)(makeRequest("bad-id"));
  if (malformed.status !== 400 || second.calls.length !== 0) throw new Error("Malformed document ID reached Supabase");
});

Deno.test("returns not found when caller RLS hides the source document", async () => {
  const { dependencies, calls } = makeDependencies({ metadata: [] });
  const response = await createInvoiceExtractionHandler(dependencies)(makeRequest());
  if (response.status !== 404) throw new Error("RLS-hidden document was exposed");
  if (calls.some((call) => call.url.includes("/storage/v1/") || isOcrProviderCall(call.url))) {
    throw new Error("Private file or provider was accessed for hidden metadata");
  }
});

Deno.test("requires a verified invoice with a trusted digest and reserved path", async () => {
  for (const candidate of [
    { ...document, category: "receipt" },
    { ...document, status: "pending_upload" },
    { ...document, sha256: null },
    { ...document, storage_path: "other-tenant/file" },
  ]) {
    const { dependencies, calls } = makeDependencies({ metadata: [candidate] });
    const response = await createInvoiceExtractionHandler(dependencies)(makeRequest());
    if (![409, 422].includes(response.status)) throw new Error("Invalid source metadata was accepted");
    if (calls.some((call) => isOcrProviderCall(call.url))) {
      throw new Error("Provider was called for invalid source metadata");
    }
  }
});

Deno.test("rechecks accounting membership before reading private storage", async () => {
  const { dependencies, calls } = makeDependencies({ memberships: [{ role: "auditor" }] });
  const response = await createInvoiceExtractionHandler(dependencies)(makeRequest());
  if (response.status !== 403) throw new Error("Non-accounting role was allowed to extract");
  if (calls.some((call) => call.url.includes("/storage/v1/") || isOcrProviderCall(call.url))) {
    throw new Error("Storage or provider accessed without accounting membership");
  }
});

Deno.test("fails closed when provider configuration or processing approval is missing", async () => {
  for (const options of [{ noProviderConfig: true }, { processingApproved: false }]) {
    const { dependencies, calls } = makeDependencies(options);
    const response = await createInvoiceExtractionHandler(dependencies)(makeRequest());
    if (response.status !== 503) throw new Error("Unapproved or unconfigured OCR provider was accepted");
    if (calls.some((call) => call.url.includes("/storage/v1/") || isOcrProviderCall(call.url))) {
      throw new Error("Private file or provider accessed before approval");
    }
  }
});

Deno.test("rejects an adapter URL outside the explicitly approved HTTPS hostname", async () => {
  const { dependencies, calls } = makeDependencies({ adapterUrl: "https://attacker.example/extract" });
  const response = await createInvoiceExtractionHandler(dependencies)(makeRequest());
  if (response.status !== 503) throw new Error("Unapproved adapter hostname was accepted");
  if (calls.some((call) => call.url.includes("/storage/v1/") || call.url.includes("attacker.example"))) {
    throw new Error("Storage or unapproved provider was accessed");
  }
});

Deno.test("rejects stored content whose size or digest differs from verified metadata", async () => {
  const { dependencies, calls } = makeDependencies({ bytes: new TextEncoder().encode("different bytes") });
  const response = await createInvoiceExtractionHandler(dependencies)(makeRequest());
  if (response.status !== 422 && response.status !== 409) throw new Error("Mismatched source content was accepted");
  if (calls.some((call) => isOcrProviderCall(call.url))) {
    throw new Error("Provider was called with content that failed integrity checks");
  }
});

Deno.test("validates provider output and saves append-only review evidence without creating journals", async () => {
  const { dependencies, calls } = makeDependencies();
  const response = await createInvoiceExtractionHandler(dependencies)(makeRequest());
  const body = await response.json();
  if (response.status !== 201 || body.human_review_required !== true) {
    throw new Error("Valid extraction was not returned as review-required");
  }
  if (body.extraction.status !== "needs_review") throw new Error("Provider output escaped review-only status");
  const authCall = calls.find((call) => call.url.endsWith("/auth/v1/user"));
  const metadataCall = calls.find((call) => call.url.includes("/rest/v1/source_documents?"));
  const membershipCall = calls.find((call) => call.url.includes("/rest/v1/organization_members?"));
  if (new Headers(authCall?.init?.headers).get("Authorization") !== "Bearer user-token" ||
      new Headers(metadataCall?.init?.headers).get("Authorization") !== "Bearer user-token" ||
      new Headers(membershipCall?.init?.headers).get("Authorization") !== "Bearer user-token") {
    throw new Error("Caller JWT was not used for identity, RLS, and membership checks");
  }
  const providerCall = calls.find((call) => call.url === "https://ocr.example.com/v1/extract");
  if (!providerCall || new Headers(providerCall.init?.headers).get("Authorization") !== "Bearer adapter-secret") {
    throw new Error("Approved provider was not called with its adapter credential");
  }
  const providerPayload = JSON.parse(String(providerCall.init?.body));
  if (providerPayload.sha256 !== digest || providerPayload.language_hint !== "ar,en" ||
      providerPayload.required_output.includes("status must be needs_review") !== true) {
    throw new Error("Provider request omitted digest, language, or review-only contract");
  }
  const saveCall = calls.find((call) => call.url.endsWith("/rest/v1/rpc/save_invoice_extraction_attempt"));
  if (!saveCall || new Headers(saveCall.init?.headers).get("apikey") !== "sb_secret_test" ||
      new Headers(saveCall.init?.headers).has("Authorization")) {
    throw new Error("Opaque Supabase secret key was not used for privileged RPC");
  }
  const savePayload = JSON.parse(String(saveCall.init?.body));
  if (savePayload.p_source_document_id !== documentId || savePayload.p_source_sha256 !== digest ||
      savePayload.p_provider_name !== "synthetic-test-provider" || savePayload.p_provider_model !== "test-model") {
    throw new Error("Saved extraction provenance did not bind provider and source");
  }
  if (calls.some((call) => call.url.includes("/journal_entries") || call.url.includes("post_journal"))) {
    throw new Error("Invoice extraction attempted to create or post a journal");
  }
});

Deno.test("rejects provider errors and malformed extraction contracts without persistence", async () => {
  const providerFailure = makeDependencies({ providerStatus: 500 });
  const failedResponse = await createInvoiceExtractionHandler(providerFailure.dependencies)(makeRequest());
  if (failedResponse.status !== 502) throw new Error("Provider error was not surfaced");
  if (providerFailure.calls.some((call) => call.url.endsWith("/rest/v1/rpc/save_invoice_extraction_attempt"))) {
    throw new Error("Provider failure was persisted");
  }

  const invalid = makeDependencies({ providerResponse: { status: "posted", confidence: 1 } });
  const invalidResponse = await createInvoiceExtractionHandler(invalid.dependencies)(makeRequest());
  if (invalidResponse.status !== 502) throw new Error("Invalid or posting-capable extraction was accepted");
  if (invalid.calls.some((call) => call.url.endsWith("/rest/v1/rpc/save_invoice_extraction_attempt"))) {
    throw new Error("Invalid extraction was persisted");
  }
});

Deno.test("blocks oversized provider output and persistence failures", async () => {
  const oversized = makeDependencies({ providerRawBody: " ".repeat(2 * 1024 * 1024 + 1) });
  const oversizedResponse = await createInvoiceExtractionHandler(oversized.dependencies)(makeRequest());
  if (oversizedResponse.status !== 502) throw new Error("Oversized provider response was accepted");

  const failedSave = makeDependencies({ saveStatus: 500 });
  const saveResponse = await createInvoiceExtractionHandler(failedSave.dependencies)(makeRequest());
  if (saveResponse.status !== 502) throw new Error("Persistence failure was not surfaced");
});


Deno.test("rejects JSON numbers for exact invoice monetary values", async () => {
  for (const field of ["subtotal", "tax_total", "grand_total"]) {
    const { dependencies } = makeDependencies({
      providerResponse: { confidence: 0.9, [field]: 12.34 },
    });
    const response = await createInvoiceExtractionHandler(dependencies)(makeRequest());
    if (response.status !== 502) throw new Error(`Numeric ${field} was accepted`);
  }
});

Deno.test("requires evidence for every populated monetary field and invoice line value", async () => {
  const missingAmountEvidence = makeDependencies({
    providerResponse: {
      subtotal: "100.00",
      tax_total: "14.00",
      confidence: 0.9,
      evidence: [{ field_path: "subtotal", excerpt: "Subtotal 100.00" }],
    },
  });
  const first = await createInvoiceExtractionHandler(missingAmountEvidence.dependencies)(makeRequest());
  if (first.status !== 502) throw new Error("Monetary value without evidence was accepted");

  const missingLineEvidence = makeDependencies({
    providerResponse: {
      lines: [{
        description: "Consulting",
        quantity: "2",
        unit_price: "50.00",
        net_amount: "100.00",
        confidence: 0.9,
      }],
      confidence: 0.9,
      evidence: [{ field_path: "lines.0.description", excerpt: "Consulting" }],
    },
  });
  const second = await createInvoiceExtractionHandler(missingLineEvidence.dependencies)(makeRequest());
  if (second.status !== 502) throw new Error("Invoice line values without evidence were accepted");
});

Deno.test("uses exact decimal arithmetic for large invoice values", async () => {
  const { dependencies, calls } = makeDependencies({
    providerResponse: {
      subtotal: "9999999999999999.9000",
      grand_total: "9999999999999999.8000",
      confidence: 0.9,
      evidence: [
        { field_path: "subtotal", excerpt: "Subtotal 9999999999999999.9000" },
        { field_path: "grand_total", excerpt: "Total 9999999999999999.8000" },
      ],
    },
  });
  const response = await createInvoiceExtractionHandler(dependencies)(makeRequest());
  if (response.status !== 201) {
    throw new Error("Large-value invoice extraction was not persisted");
  }
  const saveCall = calls.find(call => call.url.endsWith("/rest/v1/rpc/save_invoice_extraction_attempt"));
  if (!saveCall?.init?.body || typeof saveCall.init.body !== "string") {
    throw new Error("Invoice extraction persistence payload was not captured");
  }
  const savedPayload = JSON.parse(saveCall.init.body);
  if (!savedPayload.p_extraction_payload?.warnings?.includes("invoice_total_mismatch")) {
    throw new Error("Large-value decimal mismatch was lost during arithmetic");
  }
});
