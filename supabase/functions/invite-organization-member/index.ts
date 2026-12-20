import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createInvitationHandler } from "./handler.ts";

function readKeyMap(name: string): string | null {
  try {
    const value = JSON.parse(Deno.env.get(name) ?? "{}");
    return typeof value.default === "string" && value.default.length > 0 ? value.default : null;
  } catch {
    return null;
  }
}

const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
const publishableKey = readKeyMap("SUPABASE_PUBLISHABLE_KEYS");
const secretKey = readKeyMap("SUPABASE_SECRET_KEYS");
const redirectUrl = Deno.env.get("INVITATION_REDIRECT_URL") ?? "";

Deno.serve(createInvitationHandler({
  env: supabaseUrl && publishableKey && secretKey && redirectUrl
    ? { supabaseUrl, publishableKey, secretKey, redirectUrl }
    : null,
}));
