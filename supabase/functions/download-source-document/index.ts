import "jsr:@supabase/functions-js/edge-runtime.d.ts";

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
const URL_TTL_SECONDS = 60;
const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

type DocumentAccessRow = {
  id: string;
  organization_id: string;
  company_id: string;
  original_filename: string;
  category: string;
  status: string;
  storage_bucket: string;
  storage_path: string;
};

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

  let userId: string;
  try {
    const response = await fetch(`${baseUrl}/auth/v1/user`, {
      headers: { apikey: publishableKey, Authorization: authorization },
      signal: AbortSignal.timeout(15_000),
    });
    if (!response.ok) return json({ error: "Invalid or expired session" }, 401);
    const user = await response.json();
    if (typeof user.id !== "string") return json({ error: "Invalid user session" }, 401);
    userId = user.id;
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

  let sourceDocument: DocumentAccessRow;
  try {
    const query = new URLSearchParams({
      select: "id,organization_id,company_id,original_filename,category,status,storage_bucket,storage_path",
      id: `eq.${documentId}`,
      limit: "1",
    });
    const response = await fetch(`${baseUrl}/rest/v1/source_documents?${query}`, {
      headers: { apikey: publishableKey, Authorization: authorization },
    });
    if (!response.ok) return json({ error: "Document access check failed" }, 502);
    const rows = await response.json();
    if (!Array.isArray(rows) || rows.length !== 1) return json({ error: "Document not found or access denied" }, 404);
    sourceDocument = rows[0] as DocumentAccessRow;
  } catch {
    return json({ error: "Document access service unavailable" }, 503);
  }

  if (!["uploaded", "processing", "processed", "archived"].includes(sourceDocument.status)) {
    return json({ error: "Document is not available for download" }, 409);
  }

  const expectedPath = `${sourceDocument.organization_id}/${sourceDocument.company_id}/${sourceDocument.id}/original`;
  if (sourceDocument.storage_bucket !== BUCKET || sourceDocument.storage_path !== expectedPath) {
    return json({ error: "Reserved document path is invalid" }, 409);
  }

  const encodedPath = sourceDocument.storage_path.split("/").map(encodeURIComponent).join("/");
  let signedUrl: string;
  try {
    const signResponse = await fetch(
      `${baseUrl}/storage/v1/object/sign/${BUCKET}/${encodedPath}`,
      {
        method: "POST",
        headers: { apikey: secretKey, Authorization: `Bearer ${secretKey}`, "Content-Type": "application/json" },
        body: JSON.stringify({ expiresIn: URL_TTL_SECONDS }),
        signal: AbortSignal.timeout(15_000),
      },
    );
    if (!signResponse.ok) return json({ error: "Could not create a temporary download link" }, 502);
    const signData = await signResponse.json();
    if (typeof signData.signedURL !== "string" || !signData.signedURL.startsWith("/object/sign/")) {
      return json({ error: "Storage returned an invalid download link" }, 502);
    }
    const downloadQuery = `download=${encodeURIComponent(sourceDocument.original_filename)}`;
    signedUrl = `${baseUrl}${signData.signedURL}${signData.signedURL.includes("?") ? "&" : "?"}${downloadQuery}`;
  } catch {
    return json({ error: "Temporary download service unavailable" }, 503);
  }

  try {
    const auditResponse = await fetch(`${baseUrl}/rest/v1/rpc/log_source_document_download`, {
      method: "POST",
      headers: { apikey: secretKey, "Content-Type": "application/json" },
      body: JSON.stringify({
        p_document_id: sourceDocument.id,
        p_actor_user_id: userId,
        p_expires_in: URL_TTL_SECONDS,
      }),
      signal: AbortSignal.timeout(15_000),
    });
    if (!auditResponse.ok) return json({ error: "Download audit could not be recorded" }, 502);
  } catch {
    return json({ error: "Download audit service unavailable" }, 503);
  }

  return json({
    document_id: sourceDocument.id,
    signed_url: signedUrl,
    expires_in_seconds: URL_TTL_SECONDS,
  });
});
