import { validateAdapterUrl, readLimitedJson } from "./adapter.ts";
import { validateInvoiceExtraction } from "./validation.ts";

Deno.test("adapter URL requires the exact approved HTTPS hostname", () => {
  const valid = validateAdapterUrl("https://ocr.example.com/v1/extract", "ocr.example.com");
  if (valid.hostname !== "ocr.example.com") throw new Error("unexpected hostname");
  for (const candidate of [
    "http://ocr.example.com/extract",
    "https://evil.example.com/extract",
    "https://ocr.example.com.evil.test/extract",
    "https://user:pass@ocr.example.com/extract",
    "https://ocr.example.com:444/extract",
    "https://127.0.0.1/extract",
  ]) {
    let rejected = false;
    try { validateAdapterUrl(candidate, "ocr.example.com"); } catch { rejected = true; }
    if (!rejected) throw new Error(`unsafe adapter URL accepted: ${candidate}`);
  }
});

Deno.test("adapter host rejects local and IP literal destinations", () => {
  for (const host of ["localhost", "service.internal", "127.0.0.1", "::1", "ocr.example.com/path"]) {
    let rejected = false;
    try { validateAdapterUrl(`https://${host}/extract`, host); } catch { rejected = true; }
    if (!rejected) throw new Error(`unsafe adapter host accepted: ${host}`);
  }
});

Deno.test("limited JSON reader parses a bounded response", async () => {
  const response = new Response(JSON.stringify({ ok: true }), {
    headers: { "content-type": "application/json" },
  });
  const value = await readLimitedJson(response) as { ok?: boolean };
  if (value.ok !== true) throw new Error("response was not parsed");
});

Deno.test("limited JSON reader rejects invalid declared lengths", async () => {
  const response = new Response("{}", { headers: { "content-length": "-1" } });
  let rejected = false;
  try { await readLimitedJson(response); } catch { rejected = true; }
  if (!rejected) throw new Error("invalid content-length was accepted");
});

Deno.test("invoice extraction requires evidence for every populated key field", () => {
  let rejected = false;
  try {
    validateInvoiceExtraction({
      invoice_number: "INV-1",
      confidence: 0.9,
      status: "needs_review",
    });
  } catch { rejected = true; }
  if (!rejected) throw new Error("extraction without evidence was accepted");
});

Deno.test("invoice extraction detects arithmetic inconsistencies without auto-correcting", () => {
  const result = validateInvoiceExtraction({
    subtotal: "100.00",
    tax_total: "14.00",
    grand_total: "120.00",
    confidence: 0.9,
    status: "needs_review",
    evidence: [
      { field_path: "subtotal", excerpt: "Subtotal 100.00" },
      { field_path: "tax_total", excerpt: "Tax 14.00" },
      { field_path: "grand_total", excerpt: "Total 120.00" },
    ],
  });
  const warnings = result.warnings as string[];
  if (!warnings.includes("invoice_total_mismatch")) {
    throw new Error("total mismatch warning was not added");
  }
  if (result.grand_total !== "120.00") throw new Error("provider amount should remain unchanged for human review");
});

Deno.test("invoice extraction rejects provider attempts to approve or post", () => {
  for (const status of ["approved", "posted", "accepted"]) {
    let rejected = false;
    try {
      validateInvoiceExtraction({ confidence: 0.9, status });
    } catch { rejected = true; }
    if (!rejected) throw new Error(`unsafe status accepted: ${status}`);
  }
});

Deno.test("invoice extraction rejects unknown provider fields", () => {
  let rejected = false;
  try { validateInvoiceExtraction({ confidence: 0.9, auto_post: true }); } catch { rejected = true; }
  if (!rejected) throw new Error("unknown provider field was accepted");
});


Deno.test("limited JSON reader rejects malformed declared lengths", async () => {
  const response = new Response("{}", { headers: { "content-length": "not-a-number" } });
  let rejected = false;
  try { await readLimitedJson(response); } catch { rejected = true; }
  if (!rejected) throw new Error("malformed provider content-length was accepted");
});

Deno.test("limited JSON reader rejects streamed bodies above two MiB", async () => {
  const response = new Response(new Uint8Array(2 * 1024 * 1024 + 1));
  let rejected = false;
  try { await readLimitedJson(response); } catch { rejected = true; }
  if (!rejected) throw new Error("oversized provider response was accepted");
});


Deno.test("limited JSON reader rejects malformed UTF-8 instead of replacing bytes", async () => {
  const response = new Response(new Uint8Array([0xff, 0xfe]));
  let rejected = false;
  try { await readLimitedJson(response); } catch { rejected = true; }
  if (!rejected) throw new Error("malformed provider UTF-8 was accepted");
});


Deno.test("limited JSON reader rejects a declared provider body above two MiB", async () => {
  const response = new Response("{}", {
    headers: { "content-length": String(2 * 1024 * 1024 + 1) },
  });
  let rejected = false;
  try { await readLimitedJson(response); } catch { rejected = true; }
  if (!rejected) throw new Error("oversized declared provider response was accepted");
});


Deno.test("invoice extraction requires evidence for every populated financial amount", () => {
  let rejected = false;
  try {
    validateInvoiceExtraction({
      subtotal: "100.00",
      tax_total: "14.00",
      confidence: 0.9,
      evidence: [{ field_path: "subtotal", excerpt: "Subtotal 100.00" }],
    });
  } catch { rejected = true; }
  if (!rejected) throw new Error("financial amount without evidence was accepted");
});

Deno.test("invoice extraction requires evidence for populated line amounts and quantity", () => {
  let rejected = false;
  try {
    validateInvoiceExtraction({
      lines: [{
        description: "Consulting",
        quantity: "2",
        unit_price: "50.00",
        net_amount: "100.00",
        confidence: 0.9,
      }],
      confidence: 0.9,
      evidence: [{ field_path: "lines.0.description", excerpt: "Consulting" }],
    });
  } catch { rejected = true; }
  if (!rejected) throw new Error("invoice line values without evidence were accepted");
});

Deno.test("invoice extraction rejects evidence for absent fields", () => {
  let rejected = false;
  try {
    validateInvoiceExtraction({
      confidence: 0.9,
      evidence: [{ field_path: "grand_total", excerpt: "Total 100.00" }],
    });
  } catch { rejected = true; }
  if (!rejected) throw new Error("orphan evidence was accepted");
});


Deno.test("invoice extraction rejects JSON numbers for exact financial values", () => {
  for (const field of ["subtotal", "tax_total", "grand_total"]) {
    let rejected = false;
    try {
      validateInvoiceExtraction({ [field]: 12.34, confidence: 0.9 });
    } catch { rejected = true; }
    if (!rejected) throw new Error(`numeric ${field} bypassed exact decimal-string validation`);
  }
});

Deno.test("invoice line quantity and amounts must use exact decimal strings", () => {
  let rejected = false;
  try {
    validateInvoiceExtraction({
      lines: [{
        description: "Consulting",
        quantity: 2,
        unit_price: "50.00",
        net_amount: "100.00",
        confidence: 0.9,
      }],
      confidence: 0.9,
      evidence: [
        { field_path: "lines.0.description", excerpt: "Consulting" },
        { field_path: "lines.0.quantity", excerpt: "2" },
        { field_path: "lines.0.unit_price", excerpt: "50.00" },
        { field_path: "lines.0.net_amount", excerpt: "100.00" },
      ],
    });
  } catch { rejected = true; }
  if (!rejected) throw new Error("numeric invoice-line quantity was accepted");
});


Deno.test("invoice arithmetic preserves small differences at large magnitudes", () => {
  const result = validateInvoiceExtraction({
    subtotal: "9999999999999999.9000",
    grand_total: "9999999999999999.8000",
    confidence: 0.9,
    evidence: [
      { field_path: "subtotal", excerpt: "Subtotal 9999999999999999.9000" },
      { field_path: "grand_total", excerpt: "Total 9999999999999999.8000" },
    ],
  });
  if (!(result.warnings as string[]).includes("invoice_total_mismatch")) {
    throw new Error("large-value decimal mismatch was lost during arithmetic");
  }
});

Deno.test("invoice quantity must be strictly positive using exact decimal parsing", () => {
  for (const quantity of ["0", "0.0000"]) {
    let rejected = false;
    try {
      validateInvoiceExtraction({
        lines: [{ description: "Service", quantity, confidence: 0.9 }],
        confidence: 0.9,
        evidence: [
          { field_path: "lines.0.description", excerpt: "Service" },
          { field_path: "lines.0.quantity", excerpt: quantity },
        ],
      });
    } catch { rejected = true; }
    if (!rejected) throw new Error("zero quantity was accepted");
  }
});
