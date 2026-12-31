import { createServiceHeaders } from "../_shared/service-headers.ts";
import { validateInvoiceExtraction } from "./validation.ts";
import { readLimitedBytes, validateAdapterUrl } from "./adapter.ts";

const BUCKET = "accounting-documents";
const MAX_BYTES = 15 * 1024 * 1024;
const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};
const json = (body: Record<string, unknown>, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json", "Cache-Control": "no-store, private" },
  });

type SourceDocument = {
  id: string; organization_id: string; company_id: string;
  original_filename: string; declared_media_type: string; byte_size: number;
  category: string; status: string; storage_bucket: string;
  storage_path: string; sha256: string | null;
};

function hasAccountingRole(rows: unknown): boolean {
  if (!Array.isArray(rows) || rows.length !== 1) return false;
  const role = (rows[0] as { role?: unknown } | null)?.role;
  return role === "owner" || role === "admin" || role === "accountant";
}
function encodePath(path: string): string {
  return path.split("/").map(encodeURIComponent).join("/");
}
async function sha256Hex(bytes: Uint8Array): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", bytes.slice().buffer as ArrayBuffer);
  return Array.from(new Uint8Array(digest), value => value.toString(16).padStart(2, "0")).join("");
}
async function readJsonLimited(response: Response, maxBytes: number): Promise<unknown> {
  const declaredLength = Number(response.headers.get("content-length") ?? "0");
  if (declaredLength > maxBytes) throw new Error("Provider response too large");
  if (!response.body) throw new Error("Provider response body is empty");
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > maxBytes) {
        await reader.cancel();
        throw new Error("Provider response too large");
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }
  const merged = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    merged.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return JSON.parse(new TextDecoder().decode(merged));
}

function toBase64(bytes: Uint8Array): string {
  let binary = "";
  const chunk = 0x8000;
  for (let offset = 0; offset < bytes.length; offset += chunk) {
    binary += String.fromCharCode(...bytes.subarray(offset, Math.min(offset + chunk, bytes.length)));
  }
  return btoa(binary);
}

export type ExtractionHandlerDependencies = {
  getEnv(name: string): string | undefined;
  fetcher?: typeof fetch;
};

export function createInvoiceExtractionHandler(dependencies: ExtractionHandlerDependencies) {
  const fetcher = dependencies.fetcher ?? globalThis.fetch;
  const getEnv = dependencies.getEnv;
  return async (req: Request): Promise<Response> => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  const authorization = req.headers.get("Authorization") ?? "";
  if (!authorization.startsWith("Bearer ")) return json({ error: "Authentication required" }, 401);

  const baseUrl = getEnv("SUPABASE_URL");
  let publishableKey: string, secretKey: string;
  try {
    const publishable = JSON.parse(getEnv("SUPABASE_PUBLISHABLE_KEYS") ?? "{}");
    const secrets = JSON.parse(getEnv("SUPABASE_SECRET_KEYS") ?? "{}");
    publishableKey = publishable.default;
    secretKey = secrets.default;
    if (!baseUrl || typeof publishableKey !== "string" || typeof secretKey !== "string") throw new Error("Missing configuration");
  } catch {
    return json({ error: "Service configuration unavailable" }, 503);
  }

  let documentId: string;
  try {
    const body = await req.json();
    documentId = body?.document_id;
    if (typeof documentId !== "string" || !UUID_PATTERN.test(documentId)) {
      return json({ error: "A valid document_id is required" }, 400);
    }
  } catch {
    return json({ error: "Invalid JSON request" }, 400);
  }

  let userId: string;
  try {
    const authResponse = await fetcher(`${baseUrl}/auth/v1/user`, {
      headers: { apikey: publishableKey, Authorization: authorization },
      signal: AbortSignal.timeout(15_000),
    });
    if (!authResponse.ok) return json({ error: "Invalid or expired session" }, 401);
    const user = await authResponse.json();
    if (typeof user.id !== "string") return json({ error: "Invalid user session" }, 401);
    userId = user.id;
  } catch {
    return json({ error: "Authentication service unavailable" }, 503);
  }

  const userHeaders = { apikey: publishableKey, Authorization: authorization };
  let document: SourceDocument;
  try {
    const query = new URLSearchParams({
      select: "id,organization_id,company_id,original_filename,declared_media_type,byte_size,category,status,storage_bucket,storage_path,sha256",
      id: `eq.${documentId}`, limit: "1",
    });
    const response = await fetcher(`${baseUrl}/rest/v1/source_documents?${query}`, { headers: userHeaders, signal: AbortSignal.timeout(15_000) });
    if (!response.ok) return json({ error: "Document access check failed" }, 502);
    const rows = await response.json();
    if (!Array.isArray(rows) || rows.length !== 1) return json({ error: "Document not found or access denied" }, 404);
    document = rows[0] as SourceDocument;
  } catch {
    return json({ error: "Document access service unavailable" }, 503);
  }
  if (document.category !== "invoice" || document.status !== "uploaded") {
    return json({ error: "Only verified uploaded invoices can be extracted" }, 409);
  }
  if (!document.sha256 || document.byte_size < 1 || document.byte_size > MAX_BYTES ||
      !["application/pdf", "image/jpeg", "image/png"].includes(document.declared_media_type)) {
    return json({ error: "Invoice source metadata is invalid" }, 422);
  }
  const expectedPath = `${document.organization_id}/${document.company_id}/${document.id}/original`;
  if (document.storage_bucket !== BUCKET || document.storage_path !== expectedPath) {
    return json({ error: "Reserved document path is invalid" }, 409);
  }

  try {
    const membershipQuery = new URLSearchParams({
      select: "role", organization_id: `eq.${document.organization_id}`,
      user_id: `eq.${userId}`, limit: "1",
    });
    const response = await fetcher(`${baseUrl}/rest/v1/organization_members?${membershipQuery}`, { headers: userHeaders, signal: AbortSignal.timeout(15_000) });
    if (!response.ok) return json({ error: "Document permission check failed" }, 502);
    if (!hasAccountingRole(await response.json())) return json({ error: "Accounting membership is required" }, 403);
  } catch {
    return json({ error: "Document permission service unavailable" }, 503);
  }

  const adapterUrl = getEnv("INVOICE_OCR_ADAPTER_URL");
  const adapterAllowedHost = getEnv("INVOICE_OCR_ADAPTER_ALLOWED_HOST");
  const adapterKey = getEnv("INVOICE_OCR_ADAPTER_KEY");
  const processingApproved = getEnv("INVOICE_OCR_DATA_PROCESSING_APPROVED") === "true";
  const providerName = getEnv("INVOICE_OCR_PROVIDER_NAME") ?? "configured-adapter";
  const providerModel = getEnv("INVOICE_OCR_MODEL") ?? null;
  if (!adapterUrl || !adapterAllowedHost || !adapterKey) {
    return json({ error: "Invoice OCR provider is not configured", code: "invoice_ocr_not_configured" }, 503);
  }
  if (!processingApproved) {
    return json({ error: "External invoice processing has not been approved by an operator", code: "invoice_ocr_processing_not_approved" }, 503);
  }
  let parsedAdapterUrl: URL;
  try {
    parsedAdapterUrl = validateAdapterUrl(adapterUrl, adapterAllowedHost);
  } catch {
    return json({ error: "Invoice OCR provider URL must match the explicitly approved HTTPS hostname" }, 503);
  }

  const adminHeaders = createServiceHeaders(secretKey);
  let bytes: Uint8Array;
  try {
    const fileResponse = await fetcher(`${baseUrl}/storage/v1/object/${BUCKET}/${encodePath(document.storage_path)}`, {
      headers: adminHeaders,
      signal: AbortSignal.timeout(30_000),
    });
    if (!fileResponse.ok) return json({ error: "Verified invoice file could not be retrieved" }, 502);
    bytes = await readLimitedBytes(fileResponse, Math.min(document.byte_size, MAX_BYTES));
    if (bytes.byteLength !== document.byte_size) {
      return json({ error: "Stored invoice size does not match verified metadata" }, 422);
    }
  } catch {
    return json({ error: "Invoice storage service unavailable" }, 503);
  }
  const digest = await sha256Hex(bytes);
  if (digest !== document.sha256.toLowerCase()) return json({ error: "Invoice digest no longer matches verified upload" }, 409);

  let providerResponse: Response;
  try {
    providerResponse = await fetcher(parsedAdapterUrl, {
      method: "POST",
      headers: { "Content-Type": "application/json", "Authorization": `Bearer ${adapterKey}` },
      body: JSON.stringify({
        document_id: document.id,
        file_name: document.original_filename,
        media_type: document.declared_media_type,
        sha256: digest,
        content_base64: toBase64(bytes),
        language_hint: "ar,en",
        required_output: "InvoiceExtraction-v1; JSON only; status must be needs_review; include field-level evidence and confidence",
      }),
      signal: AbortSignal.timeout(90_000),
      redirect: "error",
    });
  } catch {
    return json({ error: "Invoice OCR provider is unavailable", code: "invoice_ocr_provider_unavailable" }, 503);
  }
  if (!providerResponse.ok) return json({ error: "Invoice OCR provider rejected the request", code: "invoice_ocr_provider_error" }, 502);
  let extraction: Record<string, unknown>;
  try {
    extraction = validateInvoiceExtraction(await readJsonLimited(providerResponse, 2 * 1024 * 1024));
  } catch {
    return json({ error: "Invoice OCR provider returned an invalid extraction contract", code: "invoice_ocr_invalid_response" }, 502);
  }

  try {
    const saveResponse = await fetcher(`${baseUrl}/rest/v1/rpc/save_invoice_extraction_attempt`, {
      method: "POST",
      headers: createServiceHeaders(secretKey, "application/json"),
      body: JSON.stringify({
        p_organization_id: document.organization_id,
        p_company_id: document.company_id,
        p_source_document_id: document.id,
        p_provider_name: providerName.trim().slice(0, 80) || "configured-adapter",
        p_provider_model: providerModel?.trim().slice(0, 120) || null,
        p_schema_version: "1",
        p_source_sha256: digest,
        p_confidence: extraction.confidence,
        p_extraction_payload: extraction,
      }),
      signal: AbortSignal.timeout(15_000),
    });
    if (!saveResponse.ok) return json({ error: "Invoice extraction could not be safely saved", code: "invoice_ocr_persistence_error" }, 502);
    const saved = await saveResponse.json();
    if (!Array.isArray(saved) || saved.length !== 1) return json({ error: "Invoice extraction save could not be confirmed" }, 502);
    return json({ document_id: document.id, extraction: saved[0], human_review_required: true }, 201);
  } catch {
    return json({ error: "Invoice extraction persistence service unavailable" }, 503);
  }
  };
}
