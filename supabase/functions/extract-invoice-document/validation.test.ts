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
    evidence: [
      { field_path: "supplier_name", excerpt: "المورد: شركة تجريبية", page_number: 1 },
      { field_path: "invoice_number", excerpt: "رقم الفاتورة INV-100", page_number: 1 },
      { field_path: "currency", excerpt: "جنيه مصري EGP", page_number: 1 },
      { field_path: "grand_total", excerpt: "الإجمالي 114.00", page_number: 1 },
    ],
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

Deno.test("requires evidence for every populated key invoice field", () => {
  assertThrows(() => validateInvoiceExtraction({
    confidence: 0.9,
    invoice_number: "INV-200",
  }));
});

Deno.test("adds a review warning when invoice totals do not reconcile", () => {
  const result = validateInvoiceExtraction({
    confidence: 0.9,
    subtotal: "100.00",
    tax_total: "14.00",
    grand_total: "120.00",
    evidence: [
      { field_path: "subtotal", excerpt: "100.00" },
      { field_path: "tax_total", excerpt: "14.00" },
      { field_path: "grand_total", excerpt: "120.00" },
    ],
  });
  assertEquals((result.warnings as string[]).includes("invoice_total_mismatch"), true);
  assertEquals(result.status, "needs_review");
});

Deno.test("requires evidence for invoice line descriptions", () => {
  assertThrows(() => validateInvoiceExtraction({
    confidence: 0.9,
    lines: [{ description: "Item A", confidence: 0.9 }],
  }));
});
