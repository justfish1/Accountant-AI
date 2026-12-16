import { assertEquals, assertRejects, assertThrows } from "jsr:@std/assert";
import { readLimitedJson, validateAdapterUrl } from "./adapter.ts";

Deno.test("adapter URL must match the explicitly approved HTTPS host", () => {
  assertEquals(
    validateAdapterUrl("https://ocr.example.com/v1/extract", "ocr.example.com").hostname,
    "ocr.example.com",
  );
  assertThrows(() => validateAdapterUrl("https://evil.example/v1", "ocr.example.com"));
  assertThrows(() => validateAdapterUrl("http://ocr.example.com/v1", "ocr.example.com"));
  assertThrows(() => validateAdapterUrl("https://user:pass@ocr.example.com/v1", "ocr.example.com"));
  assertThrows(() => validateAdapterUrl("https://ocr.example.com:8443/v1", "ocr.example.com"));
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
