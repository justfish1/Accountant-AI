import { createVerificationHandler } from "./handler.ts";

const baseUrl = "https://project.supabase.co";
const userId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const documentId = "30000000-0000-4000-8000-000000000011";
const organizationId = "10000000-0000-4000-8000-000000000011";
const companyId = "20000000-0000-4000-8000-000000000011";
const storagePath = organizationId + "/" + companyId + "/" + documentId + "/original";
const validPdf = new TextEncoder().encode("%PDF-1.7\n1 0 obj\n<<>>\nendobj\n%%EOF");
const document = {
  id: documentId,
  organization_id: organizationId,
  company_id: companyId,
  uploaded_by: userId,
  declared_media_type: "application/pdf",
  byte_size: validPdf.length,
  category: "invoice",
  status: "pending_upload",
  storage_bucket: "accounting-documents",
  storage_path: storagePath,
};

function makeRequest(id = documentId, authorization = "Bearer user-token") {
  return new Request(baseUrl + "/functions/v1/verify-source-document", {
    method: "POST",
    headers: { Authorization: authorization, "Content-Type": "application/json" },
    body: JSON.stringify({ document_id: id }),
  });
}

function makeDependencies(
  options: {
    metadata?: unknown;
    authStatus?: number;
    memberships?: unknown;
    bytes?: Uint8Array;
    fileStatus?: number;
    deleteStatus?: number;
    finalizeStatus?: number;
    finalizedRows?: unknown;
  } = {},
) {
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
    if (url.includes("/storage/v1/object/accounting-documents/") && init?.method === "DELETE") {
      return new Response(null, { status: options.deleteStatus ?? 200 });
    }
    if (url.includes("/storage/v1/object/accounting-documents/")) {
      if (options.fileStatus && options.fileStatus !== 200) {
        return new Response("storage error", { status: options.fileStatus });
      }
      const bodyBytes = (options.bytes ?? validPdf).slice();
      return new Response(bodyBytes.buffer as ArrayBuffer, { status: 200 });
    }
    if (url.endsWith("/rest/v1/rpc/finalize_source_document_upload")) {
      if ((options.finalizeStatus ?? 200) !== 200) {
        return new Response("finalize error", { status: options.finalizeStatus });
      }
      const payload = JSON.parse(String(init?.body));
      return Response.json(options.finalizedRows ?? [{ document_id: documentId, status: payload.p_final_status }]);
    }
    return new Response("unexpected request", { status: 500 });
  };
  const getEnv = (name: string) => ({
    SUPABASE_URL: baseUrl,
    SUPABASE_PUBLISHABLE_KEYS: JSON.stringify({ default: "publishable-test" }),
    SUPABASE_SECRET_KEYS: JSON.stringify({ default: "sb_secret_test" }),
  } as Record<string, string>)[name];
  return { dependencies: { getEnv, fetcher }, calls };
}

Deno.test("rejects unauthenticated and malformed verification requests", async () => {
  const first = makeDependencies();
  const unauthorized = await createVerificationHandler(first.dependencies)(makeRequest(documentId, ""));
  if (unauthorized.status !== 401 || first.calls.length !== 0) throw new Error("Unauthenticated request was not rejected");

  const second = makeDependencies();
  const malformed = await createVerificationHandler(second.dependencies)(makeRequest("bad-id"));
  if (malformed.status !== 400 || second.calls.length !== 1) throw new Error("Malformed ID reached metadata lookup");
});

Deno.test("rejects an uploader mismatch before membership or Storage access", async () => {
  const { dependencies, calls } = makeDependencies({
    metadata: [{ ...document, uploaded_by: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb" }],
  });
  const response = await createVerificationHandler(dependencies)(makeRequest());
  if (response.status !== 403) throw new Error("Uploader mismatch was accepted");
  if (calls.some((call) => call.url.includes("/storage/v1/object/"))) throw new Error("Storage was accessed for another uploader");
});

Deno.test("rechecks active accounting membership using the caller JWT", async () => {
  for (const memberships of [[], [{ role: "auditor" }], [{ role: "accountant" }, { role: "owner" }]]) {
    const { dependencies, calls } = makeDependencies({ memberships });
    const response = await createVerificationHandler(dependencies)(makeRequest());
    if (response.status !== 403) throw new Error("Missing or ambiguous membership was accepted");
    if (calls.some((call) => call.url.includes("/storage/v1/object/"))) throw new Error("Storage was accessed without membership");
  }
});

Deno.test("uses caller token for membership and service credentials for privileged file access", async () => {
  const { dependencies, calls } = makeDependencies();
  const response = await createVerificationHandler(dependencies)(makeRequest());
  const body = await response.json();
  if (response.status !== 200 || body.status !== "uploaded" || body.signature_verified !== true) {
    throw new Error("Valid document was not finalized");
  }
  const membershipCall = calls.find((call) => call.url.includes("/rest/v1/organization_members?"));
  if (new Headers(membershipCall?.init?.headers).get("Authorization") !== "Bearer user-token") {
    throw new Error("Membership check did not use caller JWT");
  }
  const storageCall = calls.find((call) => call.url.includes("/storage/v1/object/"));
  if (new Headers(storageCall?.init?.headers).get("apikey") !== "sb_secret_test" ||
      new Headers(storageCall?.init?.headers).has("Authorization")) {
    throw new Error("Opaque Supabase secret key was not used for Storage verification");
  }
  const finalizeCall = calls.find((call) => call.url.endsWith("/rest/v1/rpc/finalize_source_document_upload"));
  const payload = JSON.parse(String(finalizeCall?.init?.body));
  if (payload.p_actor_user_id !== userId || payload.p_document_id !== documentId || payload.p_final_status !== "uploaded") {
    throw new Error("Finalization did not bind verified uploader and document");
  }
  if (payload.p_sha256 !== body.sha256 || !/^[0-9a-f]{64}$/.test(body.sha256)) {
    throw new Error("Finalization digest did not match verified response");
  }
});

Deno.test("rejects invalid file signatures and finalizes rejected status after successful deletion", async () => {
  const invalid = new TextEncoder().encode("not a PDF");
  const { dependencies, calls } = makeDependencies({ bytes: invalid });
  const response = await createVerificationHandler(dependencies)(makeRequest());
  const body = await response.json();
  if (response.status !== 422 || body.status !== "rejected") throw new Error("Invalid file was not rejected");
  if (!calls.some((call) => call.url.includes("/storage/v1/object/") && call.init?.method === "DELETE")) {
    throw new Error("Invalid object was not removed");
  }
  const finalizeCall = calls.find((call) => call.url.endsWith("/rest/v1/rpc/finalize_source_document_upload"));
  const payload = JSON.parse(String(finalizeCall?.init?.body));
  if (payload.p_final_status !== "rejected" || payload.p_sha256 !== null) {
    throw new Error("Rejected document was not finalized without a digest");
  }
});

Deno.test("keeps invalid objects quarantined when Storage deletion fails", async () => {
  const { dependencies } = makeDependencies({
    bytes: new TextEncoder().encode("invalid"),
    deleteStatus: 500,
  });
  const response = await createVerificationHandler(dependencies)(makeRequest());
  const body = await response.json();
  if (response.status !== 422 || body.status !== "quarantined") {
    throw new Error("Failed deletion did not retain quarantine status");
  }
});

Deno.test("does not finalize an object at a non-reserved storage path", async () => {
  const { dependencies, calls } = makeDependencies({
    metadata: [{ ...document, storage_path: "other-tenant/object" }],
  });
  const response = await createVerificationHandler(dependencies)(makeRequest());
  if (response.status !== 409) throw new Error("Mismatched reserved path was accepted");
  if (calls.some((call) => call.url.includes("/storage/v1/object/"))) {
    throw new Error("Storage was accessed for a mismatched path");
  }
});

Deno.test("does not re-verify already verified documents", async () => {
  const { dependencies, calls } = makeDependencies({
    metadata: [{ ...document, status: "uploaded" }],
  });
  const response = await createVerificationHandler(dependencies)(makeRequest());
  const body = await response.json();
  if (response.status !== 200 || body.already_verified !== true) throw new Error("Verified document was not idempotent");
  if (calls.some((call) => call.url.includes("/storage/v1/object/"))) {
    throw new Error("Storage was re-read for an already verified document");
  }
});

Deno.test("blocks finalization when the database RPC fails or returns an unexpected state", async () => {
  const failed = makeDependencies({ finalizeStatus: 500 });
  const failedResponse = await createVerificationHandler(failed.dependencies)(makeRequest());
  if (failedResponse.status !== 502) throw new Error("Finalize RPC failure was not surfaced");

  const unexpected = makeDependencies({ finalizedRows: [{ document_id: documentId, status: "rejected" }] });
  const unexpectedResponse = await createVerificationHandler(unexpected.dependencies)(makeRequest());
  if (unexpectedResponse.status !== 409) throw new Error("Unexpected final status was accepted");
});

Deno.test("does not report invalid-file rejection unless the database confirms the exact final state", async () => {
  const { dependencies } = makeDependencies({
    bytes: new TextEncoder().encode("invalid"),
    finalizedRows: [{ document_id: documentId, status: "uploaded" }],
  });
  const response = await createVerificationHandler(dependencies)(makeRequest());
  if (response.status !== 409) throw new Error("Unexpected finalization state was accepted");
});
