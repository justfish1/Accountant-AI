import { assertEquals, assertRejects, assertThrows } from "jsr:@std/assert";
import { readLimitedBytes, readLimitedJson, validateAdapterUrl } from "./adapter.ts";

Deno.test("adapter URL must match the explicitly approved HTTPS host", () => {
  assertEquals(
    validateAdapterUrl("https://ocr.example.com/v1/extract", "ocr.example.com").hostname,
    "ocr.example.com",
  );
  assertThrows(() => validateAdapterUrl("https://evil.example/v1", "ocr.example.com"));
  assertThrows(() => validateAdapterUrl("http://ocr.example.com/v1", "ocr.example.com"));
  assertThrows(() => validateAdapterUrl("https://user:pass@ocr.example.com/v1", "ocr.example.com"));
  assertThrows(() => validateAdapterUrl("https://ocr.example.com:8443/v1", "ocr.example.com"));
  assertThrows(() => validateAdapterUrl("https://127.0.0.1/v1", "127.0.0.1"));
  assertThrows(() => validateAdapterUrl("https://localhost/v1", "localhost"));
  assertThrows(() => validateAdapterUrl("https://ocr.internal/v1", "ocr.internal"));
});

Deno.test("adapter JSON response is bounded even without content-length", async () => {
  const result = await readLimitedJson(new Response('{"confidence":0.9}', {
    headers: { "Content-Type": "application/json" },
  }));
  assertEquals((result as { confidence: number }).confidence, 0.9);
  const oversized = new Response(new ReadableStream({
    start(controller) {
      controller.enqueue(new Uint8Array(2 * 1024 * 1024 + 1));
      controller.close();
    },
  }));
  await assertRejects(() => readLimitedJson(oversized));
});


Deno.test("invoice source reader accepts content within the ceiling", async () => {
  const result = await readLimitedBytes(new Response(new TextEncoder().encode("invoice")), 32);
  if (new TextDecoder().decode(result) !== "invoice") throw new Error("Source bytes were not preserved");
});

Deno.test("invoice source reader rejects oversized declared and streamed bodies", async () => {
  for (const response of [
    new Response("x", { headers: { "content-length": "33" } }),
    new Response(new Uint8Array(33)),
  ]) {
    let rejected = false;
    try { await readLimitedBytes(response, 32); } catch { rejected = true; }
    if (!rejected) throw new Error("Oversized source was accepted");
  }
});

Deno.test("invoice source reader rejects malformed length, empty body, and invalid ceiling", async () => {
  const cases: Array<[Response, number]> = [
    [new Response("x", { headers: { "content-length": "NaN" } }), 32],
    [new Response(null), 32],
    [new Response("x"), 15 * 1024 * 1024 + 1],
  ];
  for (const [response, limit] of cases) {
    let rejected = false;
    try { await readLimitedBytes(response, limit); } catch { rejected = true; }
    if (!rejected) throw new Error("Invalid source read was accepted");
  }
});


Deno.test("invoice OCR response reader rejects malformed declared lengths", async () => {
  await assertRejects(() => readLimitedJson(new Response("{}", {
    headers: { "content-length": "not-a-number" },
  })));
});

Deno.test("invoice OCR response reader rejects invalid UTF-8", async () => {
  await assertRejects(() => readLimitedJson(new Response(new Uint8Array([0xff, 0xfe]))));
});

Deno.test("invoice OCR response reader rejects declared bodies above two MiB", async () => {
  await assertRejects(() => readLimitedJson(new Response("{}", {
    headers: { "content-length": String(2 * 1024 * 1024 + 1) },
  })));
});
