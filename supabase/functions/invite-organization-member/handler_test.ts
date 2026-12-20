import { createInvitationHandler, type InvitationEnvironment } from "./handler.ts";

const orgId = "10000000-0000-4000-8000-000000000001";
const userId = "00000000-0000-4000-8000-000000000001";
const invitationId = "20000000-0000-4000-8000-000000000001";
const env: InvitationEnvironment = {
  supabaseUrl: "https://project.example.supabase.co",
  publishableKey: "sb_publishable_test",
  secretKey: "sb_secret_test",
  redirectUrl: "https://app.example.com/accept-invitation",
};

function makeRequest(body: unknown = { organization_id: orgId, email: "  New.User@Example.com ", role: "accountant" }, authorization = "Bearer user-token") {
  return new Request("https://edge.example.com/invite", {
    method: "POST",
    headers: { Authorization: authorization, "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
}

function invitationRows() {
  return [{ invitation_id: invitationId, email: "new.user@example.com", role: "accountant", expires_at: "2027-01-01T00:00:00Z" }];
}

function isEndpoint(rawUrl: string, pathname: string): boolean {
  try {
    return new URL(rawUrl).pathname === pathname;
  } catch {
    return false;
  }
}

function successfulFetcher(captured: { calls: { url: string; init?: RequestInit }[] }) {
  return async (input: RequestInfo | URL, init?: RequestInit): Promise<Response> => {
    const url = String(input);
    captured.calls.push({ url, init });
    if (isEndpoint(url, "/auth/v1/user")) return Response.json({ id: userId });
    if (isEndpoint(url, "/rest/v1/rpc/create_organization_invitation")) return Response.json(invitationRows());
    if (isEndpoint(url, "/auth/v1/invite")) return Response.json({ id: userId });
    if (isEndpoint(url, "/rest/v1/rpc/revoke_organization_invitation")) return Response.json([{ revoked: true }]);
    return new Response(null, { status: 404 });
  };
}

Deno.test("OPTIONS preflight is supported without authentication", async () => {
  const response = await createInvitationHandler({ env })(new Request("https://edge.example.com/invite", { method: "OPTIONS" }));
  if (response.status !== 200) throw new Error("Expected preflight success");
});

Deno.test("rejects non-POST methods", async () => {
  const response = await createInvitationHandler({ env })(new Request("https://edge.example.com/invite"));
  if (response.status !== 405) throw new Error("Expected method rejection");
});

Deno.test("requires a bearer token", async () => {
  const response = await createInvitationHandler({ env })(makeRequest(undefined, ""));
  if (response.status !== 401) throw new Error("Missing bearer token was accepted");
});

Deno.test("requires server configuration", async () => {
  const response = await createInvitationHandler({ env: null })(makeRequest());
  if (response.status !== 503) throw new Error("Missing server configuration was accepted");
});

Deno.test("rejects invalid organization, email, role, and unexpected fields before network access", async () => {
  const invalid = [
    { organization_id: "bad", email: "x@example.com", role: "accountant" },
    { organization_id: orgId, email: "bad", role: "accountant" },
    { organization_id: orgId, email: "x@example.com", role: "owner" },
    { organization_id: orgId, email: "x@example.com", role: "admin", extra: true },
  ];
  for (const body of invalid) {
    let calls = 0;
    const response = await createInvitationHandler({ env, fetcher: async () => { calls++; return Response.json({}); } })(makeRequest(body));
    if (response.status !== 422 || calls !== 0) throw new Error("Invalid payload reached a service");
  }
});

Deno.test("rejects invalid caller sessions", async () => {
  const response = await createInvitationHandler({
    env,
    fetcher: async () => new Response("unauthorized", { status: 401 }),
  })(makeRequest());
  if (response.status !== 401) throw new Error("Invalid session was accepted");
});

Deno.test("uses caller JWT for invitation authorization and a secret key only for Auth Admin delivery", async () => {
  const captured = { calls: [] as { url: string; init?: RequestInit }[] };
  const response = await createInvitationHandler({ env, fetcher: successfulFetcher(captured) })(makeRequest());
  if (response.status !== 201) throw new Error("Expected invitation success");
  const dbCall = captured.calls.find(call => call.isEndpoint(url, "/rest/v1/rpc/create_organization_invitation"));
  const authCall = captured.calls.find(call => call.isEndpoint(url, "/auth/v1/invite"));
  if (!dbCall || !authCall) throw new Error("Expected both authorization and email delivery calls");
  const dbHeaders = new Headers(dbCall.init?.headers);
  const adminHeaders = new Headers(authCall.init?.headers);
  if (dbHeaders.get("Authorization") !== "Bearer user-token") throw new Error("DB authorization did not use caller JWT");
  if (adminHeaders.get("Authorization") !== "Bearer sb_secret_test") throw new Error("Auth Admin did not use the server secret");
  if (dbHeaders.get("apikey") !== env.publishableKey || adminHeaders.get("apikey") !== env.secretKey) {
    throw new Error("API keys were sent to the wrong trust boundary");
  }
  const dbBody = JSON.parse(String(dbCall.init?.body));
  if (dbBody.p_email !== "new.user@example.com" || dbBody.p_role !== "accountant") throw new Error("Invitation details were not normalized");
  const authBody = JSON.parse(String(authCall.init?.body));
  if (authBody.email !== "new.user@example.com") throw new Error("Auth Admin received the wrong email");
  const authUrl = new URL(authCall.url);
  const redirect = new URL(authUrl.searchParams.get("redirect_to") ?? "");
  if (redirect.origin !== "https://app.example.com" || redirect.pathname !== "/accept-invitation" ||
      redirect.searchParams.get("invitation_id") !== invitationId) throw new Error("Invitation redirect was not bound to the server-created invitation");
});

Deno.test("revokes the database invitation if Auth Admin delivery fails", async () => {
  const calls: string[] = [];
  const fetcher = async (input: RequestInfo | URL): Promise<Response> => {
    const url = String(input); calls.push(url);
    if (isEndpoint(url, "/auth/v1/user")) return Response.json({ id: userId });
    if (isEndpoint(url, "/rest/v1/rpc/create_organization_invitation")) return Response.json(invitationRows());
    if (isEndpoint(url, "/auth/v1/invite")) return new Response("delivery failed", { status: 422 });
    if (isEndpoint(url, "/rest/v1/rpc/revoke_organization_invitation")) return Response.json([{ revoked: true }]);
    return new Response(null, { status: 404 });
  };
  const response = await createInvitationHandler({ env, fetcher })(makeRequest());
  if (response.status !== 502) throw new Error("Failed delivery was not reported");
  if (!calls.some(url => isEndpoint(url, "/rest/v1/rpc/revoke_organization_invitation"))) {
    throw new Error("Pending invitation was not revoked after delivery failure");
  }
});

Deno.test("fails closed when the database returns an invalid invitation record", async () => {
  const fetcher = async (input: RequestInfo | URL): Promise<Response> => {
    const url = String(input);
    if (isEndpoint(url, "/auth/v1/user")) return Response.json({ id: userId });
    if (isEndpoint(url, "/rest/v1/rpc/create_organization_invitation")) return Response.json([{ invitation_id: "bad" }]);
    return new Response(null, { status: 404 });
  };
  const response = await createInvitationHandler({ env, fetcher })(makeRequest());
  if (response.status !== 502) throw new Error("Invalid invitation record was accepted");
});

Deno.test("rejects unsafe or non-allowlisted redirect configuration and revokes the pending row", async () => {
  const captured: string[] = [];
  const fetcher = async (input: RequestInfo | URL): Promise<Response> => {
    const url = String(input); captured.push(url);
    if (isEndpoint(url, "/auth/v1/user")) return Response.json({ id: userId });
    if (isEndpoint(url, "/rest/v1/rpc/create_organization_invitation")) return Response.json(invitationRows());
    if (isEndpoint(url, "/rest/v1/rpc/revoke_organization_invitation")) return Response.json([{ revoked: true }]);
    return new Response(null, { status: 404 });
  };
  const response = await createInvitationHandler({
    env: { ...env, redirectUrl: "https://evil.example.com/landing" }, fetcher,
  })(makeRequest());
  if (response.status !== 503) throw new Error("Unsafe redirect was accepted");
  if (!captured.some(url => isEndpoint(url, "/rest/v1/rpc/revoke_organization_invitation"))) {
    throw new Error("Invitation was not revoked after redirect validation failed");
  }
});

Deno.test("maps authorization and conflict failures without exposing database internals", async () => {
  for (const [status, expected] of [[403, 403], [409, 409]] as const) {
    const fetcher = async (input: RequestInfo | URL): Promise<Response> => {
      const url = String(input);
      if (isEndpoint(url, "/auth/v1/user")) return Response.json({ id: userId });
      if (isEndpoint(url, "/rest/v1/rpc/create_organization_invitation")) return new Response("private database detail", { status });
      return new Response(null, { status: 404 });
    };
    const response = await createInvitationHandler({ env, fetcher })(makeRequest());
    if (response.status !== expected) throw new Error("Unexpected database error mapping");
    if ((await response.text()).includes("private database detail")) throw new Error("Database internals leaked");
  }
});
