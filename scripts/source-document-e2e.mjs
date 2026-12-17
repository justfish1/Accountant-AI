import assert from "node:assert/strict";
import { createHash, randomUUID } from "node:crypto";

const baseUrl = process.env.SUPABASE_URL;
const publicApiUrl = process.env.SUPABASE_PUBLIC_URL ?? baseUrl;
const publishableKey = process.env.SUPABASE_PUBLISHABLE_KEY;
const secretKey = process.env.SUPABASE_SECRET_KEY;
const password = "Local-E2E-Only-" + randomUUID() + "!aA9";

for (const [name, value] of Object.entries({ SUPABASE_URL: baseUrl, SUPABASE_PUBLIC_URL: publicApiUrl, SUPABASE_PUBLISHABLE_KEY: publishableKey, SUPABASE_SECRET_KEY: secretKey })) {
  assert.ok(value, `Missing required environment variable: ${name}`);
}

const headers = (key, token = key) => ({
  apikey: key,
  Authorization: `Bearer ${token}`,
});

async function request(path, options = {}) {
  const response = await fetch(`${baseUrl}${path}`, options);
  const raw = await response.text();
  let data = null;
  try { data = raw ? JSON.parse(raw) : null; } catch { data = raw; }
  return { response, data };
}

async function createUser(label) {
  const email = `${label}-${randomUUID()}@example.invalid`;
  const created = await request("/auth/v1/admin/users", {
    method: "POST",
    headers: { ...headers(secretKey), "Content-Type": "application/json" },
    body: JSON.stringify({ email, password, email_confirm: true }),
  });
  assert.equal(created.response.status, 200, `Local Auth user creation failed: ${created.response.status}`);
  const userId = created.data?.id;
  assert.ok(userId, "Auth did not return a user ID");

  const signedIn = await request("/auth/v1/token?grant_type=password", {
    method: "POST",
    headers: { ...headers(publishableKey), "Content-Type": "application/json" },
    body: JSON.stringify({ email, password }),
  });
  assert.equal(signedIn.response.status, 200, "Local Auth password sign-in failed");
  assert.ok(signedIn.data?.access_token, "Auth did not return an access token");
  return { userId, accessToken: signedIn.data.access_token };
}

async function insert(table, row) {
  const result = await request(`/rest/v1/${table}`, {
    method: "POST",
    headers: {
      ...headers(secretKey),
      "Content-Type": "application/json",
      Prefer: "return=minimal",
    },
    body: JSON.stringify(row),
  });
  assert.ok(result.response.ok, `Could not seed local ${table}: HTTP ${result.response.status}`);
}

async function createTenant(label, userId) {
  const organizationId = randomUUID();
  const companyId = randomUUID();
  await insert("organizations", {
    id: organizationId,
    name: `E2E ${label}`,
    default_locale: "ar-EG",
  });
  await insert("organization_members", {
    organization_id: organizationId,
    user_id: userId,
    role: "accountant",
  });
  await insert("companies", {
    id: companyId,
    organization_id: organizationId,
    legal_name: `E2E ${label} Company`,
    country_code: "EG",
    base_currency: "EGP",
    fiscal_year_start_month: 1,
  });
  return { organizationId, companyId };
}

async function callFunction(name, accessToken, body) {
  return request(`/functions/v1/${name}`, {
    method: "POST",
    headers: {
      ...headers(publishableKey, accessToken),
      "Content-Type": "application/json",
    },
    body: JSON.stringify(body),
  });
}

const uploader = await createUser("source-uploader");
const outsider = await createUser("source-outsider");
const tenant = await createTenant("Uploader", uploader.userId);
const outsiderTenant = await createTenant("Outsider", outsider.userId);

const createdDocument = await request("/rest/v1/rpc/create_source_document", {
  method: "POST",
  headers: {
    ...headers(publishableKey, uploader.accessToken),
    "Content-Type": "application/json",
  },
  body: JSON.stringify({
    p_company_id: tenant.companyId,
    p_original_filename: "e2e-source.pdf",
    p_declared_media_type: "application/pdf",
    p_byte_size: 34,
    p_category: "invoice",
  }),
});
assert.equal(createdDocument.response.status, 200, "Authenticated metadata creation RPC failed");
const document = Array.isArray(createdDocument.data) ? createdDocument.data[0] : createdDocument.data;
assert.ok(document?.id, "Document metadata RPC did not return a document ID");
assert.equal(document.status, "pending_upload");

const storagePath = `${tenant.organizationId}/${tenant.companyId}/${document.id}/original`;
const pdfBytes = Buffer.from("%PDF-1.7\n1 0 obj\n<<>>\nendobj\n%%EOF", "utf8");
assert.equal(pdfBytes.byteLength, 34, "PDF fixture byte length changed");

const upload = await request(`/storage/v1/object/accounting-documents/${storagePath}`, {
  method: "POST",
  headers: {
    ...headers(publishableKey, uploader.accessToken),
    "Content-Type": "application/pdf",
    "x-upsert": "false",
  },
  body: pdfBytes,
});
assert.ok(upload.response.ok, `Reserved-path upload failed: HTTP ${upload.response.status}`);

const pendingRead = await request(`/storage/v1/object/accounting-documents/${storagePath}`, {
  headers: headers(publishableKey, uploader.accessToken),
});
assert.notEqual(pendingRead.response.status, 200, "Pending object must not be readable by browser clients");

const verify = await callFunction("verify-source-document", uploader.accessToken, { document_id: document.id });
assert.equal(verify.response.status, 200, `Verification Edge Function failed: HTTP ${verify.response.status}; response=${JSON.stringify(verify.data)}`);
assert.equal(verify.data?.status, "uploaded");
assert.equal(verify.data?.sha256, createHash("sha256").update(pdfBytes).digest("hex"));

const visibleDocument = await request(
  `/rest/v1/source_documents?select=id,status,sha256&id=eq.${document.id}`,
  { headers: headers(publishableKey, uploader.accessToken) },
);
assert.equal(visibleDocument.response.status, 200);
assert.equal(visibleDocument.data?.[0]?.status, "uploaded", "Verified status was not persisted");
assert.equal(visibleDocument.data?.[0]?.sha256, verify.data.sha256);

const verifiedRead = await request(`/storage/v1/object/accounting-documents/${storagePath}`, {
  headers: headers(publishableKey, uploader.accessToken),
});
assert.equal(verifiedRead.response.status, 200, "Uploader should read the verified object");

// OCR must remain unavailable until an operator explicitly configures and approves a provider.
const unauthenticatedExtraction = await request("/functions/v1/extract-invoice-document", {
  method: "POST",
  headers: { apikey: publishableKey, "Content-Type": "application/json" },
  body: JSON.stringify({ document_id: document.id }),
});
assert.equal(unauthenticatedExtraction.response.status, 401, "Invoice extraction must require a user session");
const gatedExtraction = await callFunction("extract-invoice-document", uploader.accessToken, { document_id: document.id });
assert.equal(gatedExtraction.response.status, 503, "OCR must remain disabled without provider configuration");
assert.equal(gatedExtraction.data?.code, "invoice_ocr_not_configured", "OCR configuration gate returned an unexpected response");

const download = await callFunction("download-source-document", uploader.accessToken, { document_id: document.id });
assert.equal(download.response.status, 200, `Download Edge Function failed: HTTP ${download.response.status}`);
assert.equal(download.data?.document_id, document.id);
assert.equal(download.data?.expires_in_seconds, 60);
assert.ok(typeof download.data?.signed_url === "string", "Download endpoint did not return a signed URL");
assert.equal(new URL(download.data.signed_url).pathname.startsWith("/storage/v1/object/sign/"), true, "Signed URL must include the public Storage API prefix");

// The Edge Runtime uses its internal Kong URL as SUPABASE_URL in local CLI runs.
// Keep the signed path and query, but request it through the public API origin used
// by this harness, just as a browser outside the Docker network would.
const signedUrl = new URL(download.data.signed_url, publicApiUrl);
const publicSignedUrl = new URL(`${signedUrl.pathname}${signedUrl.search}`, publicApiUrl);
const signedDownload = await fetch(publicSignedUrl, {
  headers: { apikey: publishableKey },
});
assert.equal(signedDownload.status, 200, "Short-lived signed URL did not return the stored object");
assert.deepEqual(Buffer.from(await signedDownload.arrayBuffer()), pdfBytes, "Downloaded bytes differ from uploaded bytes");

const outsiderRead = await request(
  `/rest/v1/source_documents?select=id&id=eq.${document.id}`,
  { headers: headers(publishableKey, outsider.accessToken) },
);
assert.equal(outsiderRead.response.status, 200);
assert.equal(outsiderRead.data?.length, 0, "A different tenant must not see source-document metadata");

const outsiderStorageRead = await request(`/storage/v1/object/accounting-documents/${storagePath}`, {
  headers: headers(publishableKey, outsider.accessToken),
});
assert.notEqual(outsiderStorageRead.response.status, 200, "A different tenant must not read stored bytes");

const outsiderVerify = await callFunction("verify-source-document", outsider.accessToken, { document_id: document.id });
assert.equal(outsiderVerify.response.status, 403, "A non-uploader must not verify another user's upload");

const outsiderDownload = await callFunction("download-source-document", outsider.accessToken, { document_id: document.id });
assert.equal(outsiderDownload.response.status, 404, "A different tenant must not receive a download URL");

const audit = await request(
  `/rest/v1/audit_events?select=id&entity_type=eq.source_document&entity_id=eq.${document.id}&event_type=eq.source_document.download_url_issued`,
  { headers: headers(secretKey) },
);
assert.equal(audit.response.status, 200);
assert.equal(audit.data?.length, 1, "Issuing a signed URL must write exactly one audit event");

console.log("Source-document local E2E passed: authenticated metadata -> reserved upload -> verification -> tenant-isolated read -> signed download -> audit.");
console.log(`Synthetic document: ${document.id}; tenant isolation checked against ${outsiderTenant.organizationId}.`);
