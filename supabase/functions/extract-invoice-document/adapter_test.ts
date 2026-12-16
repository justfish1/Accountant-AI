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


Deno.test("bounded OCR reader accepts a body exactly at the byte ceiling", async () => {
  const bytes = new Uint8Array(32);
  const result = await readLimitedBytes(new Response(bytes), 32);
  if (result.byteLength !== 32) throw new Error("exact-limit source was not preserved");
});

Deno.test("bounded OCR reader rejects invalid Content-Length", async () => {
  const response = new Response("x", { headers: { "content-length": "-1" } });
  let rejected = false;
  try { await readLimitedBytes(response, 32); } catch { rejected = true; }
  if (!rejected) throw new Error("invalid Content-Length was accepted");
});

Deno.test("bounded OCR reader rejects a missing body", async () => {
  let rejected = false;
  try { await readLimitedBytes(new Response(null), 32); } catch { rejected = true; }
  if (!rejected) throw new Error("empty source body was accepted");
});

Deno.test("bounded OCR reader cancels a stream after crossing the limit", async () => {
  let cancelled = false;
  const body = new ReadableStream<Uint8Array>({
    start(controller) { controller.enqueue(new Uint8Array(33)); },
    cancel() { cancelled = true; },
  });
  let rejected = false;
  try { await readLimitedBytes(new Response(body), 32); } catch { rejected = true; }
  if (!rejected || !cancelled) throw new Error("oversized stream was not rejected and cancelled");
});
