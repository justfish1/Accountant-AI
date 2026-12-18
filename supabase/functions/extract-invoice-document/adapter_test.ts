import { readLimitedBytes } from "./adapter.ts";

Deno.test("bounded source reader accepts bytes within the declared ceiling", async () => {
  const source = new TextEncoder().encode("invoice bytes");
  const result = await readLimitedBytes(new Response(source), 32);
  if (new TextDecoder().decode(result) !== "invoice bytes") {
    throw new Error("source bytes were not preserved");
  }
});

Deno.test("bounded source reader rejects an oversized Content-Length", async () => {
  const response = new Response("x", {
    headers: { "content-length": String(33) },
  });
  let rejected = false;
  try { await readLimitedBytes(response, 32); } catch { rejected = true; }
  if (!rejected) throw new Error("oversized declared source was accepted");
});

Deno.test("bounded source reader rejects streamed content above the ceiling", async () => {
  const response = new Response(new Uint8Array(33));
  let rejected = false;
  try { await readLimitedBytes(response, 32); } catch { rejected = true; }
  if (!rejected) throw new Error("oversized streamed source was accepted");
});

Deno.test("bounded source reader rejects invalid byte ceilings", async () => {
  let rejected = false;
  try { await readLimitedBytes(new Response("x"), 15 * 1024 * 1024 + 1); } catch { rejected = true; }
  if (!rejected) throw new Error("invalid byte ceiling was accepted");
});
