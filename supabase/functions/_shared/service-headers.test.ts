import { createServiceHeaders } from "./service-headers.ts";

Deno.test("opaque Supabase secret keys are sent as apikey without Bearer JWT", () => {
  const headers = createServiceHeaders("sb_secret_server_only", "application/json");
  if (headers.apikey !== "sb_secret_server_only" || "Authorization" in headers ||
      headers["Content-Type"] !== "application/json") {
    throw new Error("Opaque secret key was incorrectly sent as a JWT");
  }
});

Deno.test("legacy JWT-shaped service-role keys retain Bearer compatibility", () => {
  const headers = createServiceHeaders("eyJlegacy.service.role.jwt");
  if (headers.apikey !== "eyJlegacy.service.role.jwt" ||
      headers.Authorization !== "Bearer eyJlegacy.service.role.jwt") {
    throw new Error("Legacy service-role JWT compatibility was lost");
  }
});

Deno.test("service header builder rejects an empty secret", () => {
  let rejected = false;
  try { createServiceHeaders(" "); } catch { rejected = true; }
  if (!rejected) throw new Error("Empty service key was accepted");
});
