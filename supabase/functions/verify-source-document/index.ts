import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { hasAccountingMembership, readLimitedDocumentBytes, sha256Hex, validateDocumentBytes } from "./verification.ts";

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

const BUCKET = "accounting-documents";
const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

type SourceDocument = {
  id: string;
  organization_id: string;
  company_id: string;
  uploaded_by: string;
  declared_media_type: string;
  byte_size: number;
  category: string;
  status: string;
  storage_bucket: string;
  storage_path: string;
};

function storageObjectUrl(baseUrl: string, path: string): string {
  const encodedPath = path.split("/").map(encodeURIComponent).join("/");
  return `${baseUrl}/storage/v1/object/${BUCKET}/${encodedPath}`;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authorization = req.headers.get("Authorization") ?? "";
  if (!authorization.startsWith("Bearer ")) return json({ error: "Authentication required" }, 401);

  const baseUrl = Deno.env.get("SUPABASE_URL");
  if (!baseUrl) return json({ error: "Service configuration unavailable" }, 503);

  let publishableKey: string;
  let secretKey: string;
  try {
    const publishableKeys = JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") ?? "{}");
    const secretKeys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
    publishableKey = publishableKeys.default;
    secretKey = secretKeys.default;
    if (typeof publishableKey !== "string" || typeof secretKey !== "string") throw new Error("Missing API keys");
  } catch {
    return json({ error: "Service configuration unavailable" }, 503);
  }

  let user: { id?: string };
  try {
    const authResponse = await fetch(`${baseUrl}/auth/v1/user`, {
      headers: { apikey: publishableKey, Authorization: authorization },
      signal: AbortSignal.timeout(15_000),
    });
    if (!authResponse.ok) return json({ error: "Invalid or expired session" }, 401);
    user = await authResponse.json();
    if (typeof user.id !== "string") return json({ error: "Invalid user session" }, 401);
  } catch {
    return json({ error: "Authentication service unavailable" }, 503);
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

  const adminHeaders = { apikey: secretKey, Authorization: `Bearer ${secretKey}` };
  let document: SourceDocument;
  try {
    const query = new URLSearchParams({
      select: "id,organization_id,company_id,uploaded_by,declared_media_type,byte_size,category,status,storage_bucket,storage_path",
      id: `eq.${documentId}`,
      limit: "1",
    });
    const response = await fetch(`${baseUrl}/rest/v1/source_documents?${query}`, {
      headers: adminHeaders,
      signal: AbortSignal.timeout(15_000),
    });
    if (!response.ok) return json({ error: "Document metadata unavailable" }, 502);
    const rows = await response.json();
    if (!Array.isArray(rows) || rows.length !== 1) return json({ error: "Document not found" }, 404);
    document = rows[0] as SourceDocument;
  } catch {
    return json({ error: "Document metadata service unavailable" }, 503);
  }

  if (document.uploaded_by !== user.id) return json({ error: "Document uploader mismatch" }, 403);

  // Re-check current membership and accounting role; an old upload intent must
  // not remain usable after the uploader loses organization access.
  try {
    const membershipQuery = new URLSearchParams({
      select: "role",
      organization_id: `eq.${document.organization_id}`,
      user_id: `eq.${user.id}`,
      limit: "1",
    });
    const membershipResponse = await fetch(`${baseUrl}/rest/v1/organization_members?${membershipQuery}`, {
      headers: { apikey: publishableKey, Authorization: authorization },
    });
    if (!membershipResponse.ok) return json({ error: "Document permission check failed" }, 502);
    const memberships = await membershipResponse.json();
    if (!hasAccountingMembership(memberships)) {
      return json({ error: "Current accounting membership is required" }, 403);
    }
  } catch {
    return json({ error: "Document permission service unavailable" }, 503);
  }

  if (document.status === "uploaded" || document.status === "processing" ||
      document.status === "processed" || document.status === "archived") {
    return json({ document_id: document.id, status: document.status, already_verified: true });
  }
  if (document.status !== "pending_upload") return json({ error: "Document is not awaiting upload verification" }, 409);

  const expectedPath = `${document.organization_id}/${document.company_id}/${document.id}/original`;
  if (document.storage_bucket !== BUCKET || document.storage_path !== expectedPath) {
    return json({ error: "Reserved document path is invalid" }, 409);
  }

  let fileResponse: Response;
  try {
    fileResponse = await fetch(storageObjectUrl(baseUrl, document.storage_path), {
      headers: adminHeaders,
      signal: AbortSignal.timeout(30_000),
    });
  } catch {
    return json({ error: "Stored file could not be checked" }, 503);
  }
  if (fileResponse.status === 404) return json({ error: "Upload file not found; upload it before verification" }, 409);
  if (!fileResponse.ok) return json({ error: "Stored file could not be checked" }, 502);

  let bytes: Uint8Array;
  try {
    bytes = await readLimitedDocumentBytes(fileResponse);
  } catch {
    return json({ error: "Stored file could not be read" }, 502);
  }

  const rejectionReason = validateDocumentBytes(bytes, document.declared_media_type, Number(document.byte_size));

  if (rejectionReason) {
    let finalStatus = "quarantined";
    try {
      const removeResponse = await fetch(storageObjectUrl(baseUrl, document.storage_path), {
        method: "DELETE",
        headers: adminHeaders,
      });
      if (removeResponse.ok) finalStatus = "rejected";
    } catch {
      // A failed removal remains quarantined and is hidden by the Storage read policy.
    }

    try {
      const finalizeResponse = await fetch(`${baseUrl}/rest/v1/rpc/finalize_source_document_upload`, {
        method: "POST",
        headers: { ...adminHeaders, "Content-Type": "application/json" },
        body: JSON.stringify({
          p_document_id: document.id,
          p_actor_user_id: user.id,
          p_final_status: finalStatus,
          p_sha256: null,
          p_reason: rejectionReason,
        }),
      });
      if (!finalizeResponse.ok) return json({ error: "Invalid file was blocked but its status could not be finalized" }, 502);
    } catch {
      return json({ error: "Invalid file was blocked but its status could not be finalized" }, 502);
    }
    return json({ document_id: document.id, status: finalStatus, error: "File type or size validation failed" }, 422);
  }

  const digest = await sha256Hex(bytes);
  try {
    const finalizeResponse = await fetch(`${baseUrl}/rest/v1/rpc/finalize_source_document_upload`, {
      method: "POST",
      headers: { ...adminHeaders, "Content-Type": "application/json" },
      body: JSON.stringify({
        p_document_id: document.id,
        p_actor_user_id: user.id,
        p_final_status: "uploaded",
        p_sha256: digest,
        p_reason: null,
      }),
    });
    if (!finalizeResponse.ok) return json({ error: "Upload verification could not be finalized" }, 502);
    const rows = await finalizeResponse.json();
    if (!Array.isArray(rows) || rows.length !== 1 || rows[0].status !== "uploaded") {
      return json({ error: "Document status changed during verification" }, 409);
    }
  } catch {
    return json({ error: "Upload verification service unavailable" }, 503);
  }

  return json({
    document_id: document.id,
    status: "uploaded",
    sha256: digest,
    signature_verified: true,
    malware_scanned: false,
  });
});
