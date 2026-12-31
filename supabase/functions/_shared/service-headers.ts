export function createServiceHeaders(secretKey: string, contentType?: string): Record<string, string> {
  if (!secretKey.trim()) throw new Error("A Supabase service key is required");
  const headers: Record<string, string> = { apikey: secretKey };
  if (contentType) headers["Content-Type"] = contentType;
  // New sb_secret_* keys are opaque API keys, not JWTs. Only legacy JWT-shaped
  // service_role keys belong in Authorization as Bearer credentials.
  if (secretKey.startsWith("eyJ")) headers.Authorization = `Bearer ${secretKey}`;
  return headers;
}
