export type InvitationEnvironment = {
  supabaseUrl: string;
  publishableKey: string;
  secretKey: string;
  redirectUrl: string;
};

type Fetcher = (input: RequestInfo | URL, init?: RequestInit) => Promise<Response>;
type Dependencies = { env: InvitationEnvironment | null; fetcher?: Fetcher };

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const ALLOWED_ROLES = new Set(["admin", "accountant", "approver", "auditor"]);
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

function buildRedirectUrl(base: string, invitationId: string): string | null {
  try {
    const url = new URL(base);
    const isLocalHttp = url.protocol === "http:" && ["localhost", "127.0.0.1"].includes(url.hostname);
    if ((!isLocalHttp && url.protocol !== "https:") || url.username || url.password || url.hash ||
        !url.pathname.replace(/\/$/, "").endsWith("/accept-invitation")) return null;
    url.searchParams.set("invitation_id", invitationId);
    return url.toString();
  } catch {
    return null;
  }
}

export function createInvitationHandler({ env, fetcher = fetch }: Dependencies) {
  return async (req: Request): Promise<Response> => {
    if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
    if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
    const authorization = req.headers.get("Authorization") ?? "";
    if (!/^Bearer\s+\S+$/i.test(authorization)) return json({ error: "Authentication required" }, 401);
    if (!env || !env.supabaseUrl || !env.publishableKey || !env.secretKey || !env.redirectUrl) {
      return json({ error: "Invitation service is not configured" }, 503);
    }

    let body: Record<string, unknown>;
    try {
      const parsed = await req.json();
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return json({ error: "Invalid request body" }, 400);
      body = parsed as Record<string, unknown>;
    } catch {
      return json({ error: "Invalid JSON request" }, 400);
    }

    if (Object.keys(body).some(key => !["organization_id", "email", "role"].includes(key)) ||
        typeof body.organization_id !== "string" || !UUID_PATTERN.test(body.organization_id) ||
        typeof body.email !== "string" || body.email.length > 254 ||
        !EMAIL_PATTERN.test(body.email.trim()) ||
        typeof body.role !== "string" || !ALLOWED_ROLES.has(body.role)) {
      return json({ error: "Organization, email, or invitation role is invalid" }, 422);
    }
    const email = body.email.trim().toLowerCase();
    const baseUrl = env.supabaseUrl.replace(/\/$/, "");

    let userResponse: Response;
    try {
      userResponse = await fetcher(`${baseUrl}/auth/v1/user`, {
        headers: { apikey: env.publishableKey, Authorization: authorization },
      });
    } catch {
      return json({ error: "Authentication service unavailable" }, 503);
    }
    if (!userResponse.ok) return json({ error: "Invalid or expired session" }, 401);
    let user: { id?: unknown };
    try {
      user = await userResponse.json();
    } catch {
      return json({ error: "Invalid user session" }, 401);
    }
    if (!user || typeof user.id !== "string" || !UUID_PATTERN.test(user.id)) {
      return json({ error: "Invalid user session" }, 401);
    }

    const callerHeaders = {
      apikey: env.publishableKey,
      Authorization: authorization,
      "Content-Type": "application/json",
    };
    let invitationResponse: Response;
    try {
      invitationResponse = await fetcher(`${baseUrl}/rest/v1/rpc/create_organization_invitation`, {
        method: "POST",
        headers: callerHeaders,
        body: JSON.stringify({
          p_organization_id: body.organization_id,
          p_email: email,
          p_role: body.role,
        }),
      });
    } catch {
      return json({ error: "Invitation could not be created" }, 503);
    }
    if (!invitationResponse.ok) {
      const status = invitationResponse.status === 400 ? 422 :
        invitationResponse.status === 401 || invitationResponse.status === 403 ? 403 :
        invitationResponse.status === 409 ? 409 : 502;
      return json({ error: status === 403 ? "Organization administrator access required" :
        status === 409 ? "A conflicting invitation or membership already exists" :
        status === 422 ? "Invitation details were rejected" : "Invitation could not be created" }, status);
    }

    let rows: unknown;
    try {
      rows = await invitationResponse.json();
    } catch {
      return json({ error: "Invitation service returned an invalid response" }, 502);
    }
    if (!Array.isArray(rows) || rows.length !== 1 || !rows[0] ||
        typeof rows[0].invitation_id !== "string" || !UUID_PATTERN.test(rows[0].invitation_id) ||
        rows[0].email !== email || rows[0].role !== body.role ||
        typeof rows[0].expires_at !== "string") {
      return json({ error: "Invitation service returned an invalid response" }, 502);
    }

    const invitation = rows[0] as { invitation_id: string; email: string; role: string; expires_at: string };
    const redirectTo = buildRedirectUrl(env.redirectUrl, invitation.invitation_id);
    if (!redirectTo) {
      await revokeCreatedInvitation(fetcher, baseUrl, callerHeaders, invitation.invitation_id);
      return json({ error: "Invitation redirect URL is not configured safely" }, 503);
    }

    let authInviteResponse: Response;
    try {
      const inviteUrl = new URL("/auth/v1/invite", baseUrl);
      inviteUrl.searchParams.set("redirect_to", redirectTo);
      authInviteResponse = await fetcher(inviteUrl.toString(), {
        method: "POST",
        headers: {
          apikey: env.secretKey,
          Authorization: `Bearer ${env.secretKey}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ email }),
      });
    } catch {
      await revokeCreatedInvitation(fetcher, baseUrl, callerHeaders, invitation.invitation_id);
      return json({ error: "Invitation email could not be sent" }, 502);
    }
    if (!authInviteResponse.ok) {
      await revokeCreatedInvitation(fetcher, baseUrl, callerHeaders, invitation.invitation_id);
      return json({ error: "Invitation email could not be sent; the pending invitation was revoked" }, 502);
    }

    return json({
      invitation: {
        id: invitation.invitation_id,
        email: invitation.email,
        role: invitation.role,
        expires_at: invitation.expires_at,
      },
      delivery: "sent",
    }, 201);
  };
}

async function revokeCreatedInvitation(fetcher: Fetcher, baseUrl: string, headers: Record<string, string>, invitationId: string) {
  try {
    await fetcher(`${baseUrl}/rest/v1/rpc/revoke_organization_invitation`, {
      method: "POST",
      headers,
      body: JSON.stringify({ p_invitation_id: invitationId }),
    });
  } catch {
    // The original delivery error remains authoritative; the pending row expires automatically.
  }
}
