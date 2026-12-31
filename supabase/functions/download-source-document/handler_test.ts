import { createDownloadHandler } from "./handler.ts";

const baseUrl = "https://project.supabase.co";
const userId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const document = {
  id: "30000000-0000-4000-8000-000000000011",
  organization_id: "10000000-0000-4000-8000-000000000011",
  company_id: "20000000-0000-4000-8000-000000000011",
  original_filename: "invoice #1.pdf",
  category: "invoice",
  status: "uploaded",
  storage_bucket: "accounting-documents",
  storage_path: "10000000-0000-4000-8000-000000000011/20000000-0000-4000-8000-000000000011/30000000-0000-4000-8000-000000000011/original",
};

function makeRequest(body: unknown = { document_id: document.id }, authorization = "Bearer user-token") {
  return new Request(baseUrl + "/functions/v1/download-source-document", {
    method: "POST",
    headers: { Authorization: authorization, "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
}

function makeDependencies(
  documentRows: unknown = [document],
  options: { authStatus?: number; signedURL?: unknown; signStatus?: number; auditStatus?: number; auditResult?: unknown } = {},
) {
  const calls: Array<{ url: string; init?: RequestInit }> = [];
  const fetcher: typeof fetch = async (input, init) => {
    const url = String(input);
    calls.push({ url, init });
    if (url.endsWith("/auth/v1/user")) {
      return Response.json(options.authStatus === 401 ? { message: "invalid" } : { id: userId }, {
        status: options.authStatus ?? 200,
      });
    }
    if (url.includes("/rest/v1/source_documents?")) return Response.json(documentRows);
    if (url.includes("/storage/v1/object/sign/")) {
      return Response.json({ signedURL: options.signedURL ?? "/object/sign/accounting-documents/10000000-0000-4000-8000-000000000011/20000000-0000-4000-8000-000000000011/30000000-0000-4000-8000-000000000011/original?token=abc" }, {
        status: options.signStatus ?? 200,
      });
    }
    if (url.endsWith("/rest/v1/rpc/log_source_document_download")) {
      return Response.json(options.auditResult ?? true, { status: options.auditStatus ?? 200 });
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

Deno.test("rejects unauthenticated requests without contacting Supabase", async () => {
  const { dependencies, calls } = makeDependencies();
  const handler = createDownloadHandler(dependencies);
  const response = await handler(makeRequest(undefined, ""));
  if (response.status !== 401 || calls.length !== 0) throw new Error("Unauthenticated request was not rejected early");
});

Deno.test("rejects non-POST methods", async () => {
  const { dependencies } = makeDependencies();
  const response = await createDownloadHandler(dependencies)(new Request(baseUrl, { method: "GET" }));
  if (response.status !== 405) throw new Error("Expected method-not-allowed response");
});

Deno.test("rejects expired sessions before querying document metadata", async () => {
  const { dependencies, calls } = makeDependencies([document], { authStatus: 401 });
  const response = await createDownloadHandler(dependencies)(makeRequest());
  if (response.status !== 401 || calls.length !== 1) throw new Error("Expired session reached metadata lookup");
});

Deno.test("rejects malformed document IDs", async () => {
  const { dependencies, calls } = makeDependencies();
  const response = await createDownloadHandler(dependencies)(makeRequest({ document_id: "not-a-uuid" }));
  if (response.status !== 400 || calls.length !== 1) throw new Error("Malformed ID reached metadata lookup");
});

Deno.test("returns the same not-found response when RLS hides cross-tenant or payroll metadata", async () => {
  for (const rows of [[], null]) {
    const { dependencies, calls } = makeDependencies(rows);
    const response = await createDownloadHandler(dependencies)(makeRequest());
    if (response.status !== 404) throw new Error("RLS-hidden metadata was not treated as unavailable");
    if (calls.some((call) => call.url.includes("/storage/v1/object/sign/"))) {
      throw new Error("A signed URL was issued for an RLS-hidden document");
    }
  }
});

Deno.test("does not sign pending or rejected documents", async () => {
  for (const status of ["pending_upload", "rejected", "quarantined", "deleted"]) {
    const { dependencies, calls } = makeDependencies([{ ...document, status }]);
    const response = await createDownloadHandler(dependencies)(makeRequest());
    if (response.status !== 409) throw new Error("Unexpectedly accepted status " + status);
    if (calls.some((call) => call.url.includes("/storage/v1/object/sign/"))) {
      throw new Error("Storage signing attempted for status " + status);
    }
  }
});

Deno.test("does not sign documents whose reserved tenant path does not match metadata", async () => {
  const { dependencies, calls } = makeDependencies([{ ...document, storage_path: "another-tenant/file" }]);
  const response = await createDownloadHandler(dependencies)(makeRequest());
  if (response.status !== 409) throw new Error("Unexpectedly accepted mismatched storage path");
  if (calls.some((call) => call.url.includes("/storage/v1/object/sign/"))) {
    throw new Error("Storage signing attempted for mismatched path");
  }
});

Deno.test("uses caller JWT for RLS lookup and service credentials only for signing and audit", async () => {
  const { dependencies, calls } = makeDependencies();
  const response = await createDownloadHandler(dependencies)(makeRequest());
  const body = await response.json();
  if (response.status !== 200) throw new Error("Expected successful download response");
  if (body.document_id !== document.id || body.expires_in_seconds !== 60) throw new Error("Unexpected response payload");
  if (body.signed_url !== baseUrl + "/storage/v1/object/sign/accounting-documents/10000000-0000-4000-8000-000000000011/20000000-0000-4000-8000-000000000011/30000000-0000-4000-8000-000000000011/original?token=abc&download=invoice+%231.pdf") {
    throw new Error("Unexpected signed download URL");
  }

  const authCall = calls.find((call) => call.url.endsWith("/auth/v1/user"));
  const metadataCall = calls.find((call) => call.url.includes("/rest/v1/source_documents?"));
  const signCall = calls.find((call) => call.url.includes("/storage/v1/object/sign/"));
  const auditCall = calls.find((call) => call.url.endsWith("/rest/v1/rpc/log_source_document_download"));
  if (authCall?.init?.headers && new Headers(authCall.init.headers).get("Authorization") !== "Bearer user-token") {
    throw new Error("Auth lookup did not use caller token");
  }
  if (metadataCall?.init?.headers && new Headers(metadataCall.init.headers).get("Authorization") !== "Bearer user-token") {
    throw new Error("Metadata lookup did not preserve caller RLS context");
  }
  for (const call of [signCall, auditCall]) {
    if (!call || new Headers(call.init?.headers).get("apikey") !== "sb_secret_test" ||
        new Headers(call.init?.headers).has("Authorization")) {
      throw new Error("Opaque Supabase secret key was not sent through apikey only");
    }
  }
  const auditBody = JSON.parse(String(auditCall?.init?.body));
  if (auditBody.p_actor_user_id !== userId || auditBody.p_document_id !== document.id || auditBody.p_expires_in !== 60) {
    throw new Error("Audit event did not bind verified actor, document, and TTL");
  }
});

Deno.test("rejects unexpected signed URL origins and never records a download audit", async () => {
  const { dependencies, calls } = makeDependencies([document], {
    signedURL: "https://attacker.example/steal",
  });
  const response = await createDownloadHandler(dependencies)(makeRequest());
  if (response.status !== 502) throw new Error("Unexpected signed URL was accepted");
  if (calls.some((call) => call.url.endsWith("/rest/v1/rpc/log_source_document_download"))) {
    throw new Error("Audit was written for an invalid signed URL");
  }
});

Deno.test("withholds signed URL when the audit service fails", async () => {
  const { dependencies } = makeDependencies([document], { auditStatus: 500 });
  const response = await createDownloadHandler(dependencies)(makeRequest());
  if (response.status !== 502) throw new Error("Expected audit failure to block download response");
  const body = await response.json();
  if ("signed_url" in body) throw new Error("Signed URL leaked despite audit failure");
});

Deno.test("returns service unavailable when signing cannot be completed", async () => {
  const { dependencies } = makeDependencies([document], { signStatus: 500 });
  const response = await createDownloadHandler(dependencies)(makeRequest());
  if (response.status !== 502) throw new Error("Expected signing failure response");
});

Deno.test("withholds the signed URL when the audit RPC returns false", async () => {
  const { dependencies } = makeDependencies([document], { auditResult: false });
  const response = await createDownloadHandler(dependencies)(makeRequest());
  if (response.status !== 502) throw new Error("Unconfirmed audit result was accepted");
  const body = await response.json();
  if ("signed_url" in body) throw new Error("Signed URL leaked despite an unconfirmed audit");
});
