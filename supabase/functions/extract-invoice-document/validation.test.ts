import { assertEquals, assertThrows } from "jsr:@std/assert";
import { validateInvoiceExtraction } from "./validation.ts";

Deno.test("normalizes a valid Arabic invoice extraction to needs_review", () => {
  const result = validateInvoiceExtraction({
    document_language: "ar",
    supplier_name: "شركة تجريبية",
    invoice_number: "INV-100",
    currency: "EGP",
    grand_total: "114.00",
    confidence: 0.94,
    evidence: [{ field_path: "invoice_number", excerpt: "رقم الفاتورة INV-100", page_number: 1 }],
  });
  assertEquals(result.status, "needs_review");
  assertEquals(result.document_language, "ar");
});

Deno.test("rejects provider attempts to approve or post", () => {
  assertThrows(() => validateInvoiceExtraction({ confidence: 0.9, status: "posted" }));
});

Deno.test("rejects unknown fields", () => {
  assertThrows(() => validateInvoiceExtraction({ confidence: 0.9, journal_entry_id: "forged" }));
});

Deno.test("rejects invalid calendar dates", () => {
  assertThrows(() => validateInvoiceExtraction({ confidence: 0.9, issue_date: "2026-02-31" }));
});

Deno.test("rejects mismatched or missing confidence", () => {
  assertThrows(() => validateInvoiceExtraction({ status: "needs_review" }));
});

Deno.test("requires evidence excerpts for extracted claims", () => {
  assertThrows(() => validateInvoiceExtraction({
    confidence: 0.9,
    evidence: [{ field_path: "invoice_number", excerpt: "   " }],
  }));
});

Deno.test("rejects non-finite line confidence and tax rates", () => {
  assertThrows(() => validateInvoiceExtraction({
    confidence: 0.9,
    lines: [{ description: "Item", confidence: Number.NaN }],
  }));
  assertThrows(() => validateInvoiceExtraction({
    confidence: 0.9,
    lines: [{ description: "Item", confidence: 0.9, tax_rate_percent: Number.POSITIVE_INFINITY }],
  }));
});
