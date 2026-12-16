import {
  MAX_BYTES,
  readLimitedDocumentBytes,
  hasAccountingMembership,
  sha256Hex,
  signatureMatches,
  validateDocumentBytes,
} from "./verification.ts";

Deno.test("accepts a PDF signature and EOF marker", () => {
  const bytes = new TextEncoder().encode("%PDF-1.7\n1 0 obj\n<<>>\nendobj\n%%EOF");
  if (!signatureMatches(bytes, "application/pdf")) throw new Error("Expected PDF signature to pass");
  if (validateDocumentBytes(bytes, "application/pdf", bytes.length) !== null) throw new Error("Expected valid PDF bytes");
});

Deno.test("rejects a truncated PDF", () => {
  const bytes = new TextEncoder().encode("%PDF-1.7\nmissing end marker");
  if (signatureMatches(bytes, "application/pdf")) throw new Error("Truncated PDF must fail");
});

Deno.test("accepts a JPEG start and end marker", () => {
  const bytes = new Uint8Array([0xff, 0xd8, 0xff, 0xd9]);
  if (!signatureMatches(bytes, "image/jpeg")) throw new Error("Expected JPEG signature to pass");
});

Deno.test("rejects a truncated JPEG", () => {
  const bytes = new Uint8Array([0xff, 0xd8, 0xff, 0x00]);
  if (signatureMatches(bytes, "image/jpeg")) throw new Error("Truncated JPEG must fail");
});

Deno.test("accepts PNG signature and IEND trailer", () => {
  const bytes = new Uint8Array([
    137, 80, 78, 71, 13, 10, 26, 10,
    0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130,
  ]);
  if (!signatureMatches(bytes, "image/png")) throw new Error("Expected PNG signature to pass");
});

Deno.test("rejects mismatched declared content type", () => {
  const bytes = new Uint8Array([0xff, 0xd8, 0xff, 0xd9]);
  if (validateDocumentBytes(bytes, "image/png", bytes.length) !== "file_signature_mismatch") {
    throw new Error("Mismatched content type must fail");
  }
});

Deno.test("rejects declared size mismatches and oversized files", () => {
  const small = new TextEncoder().encode("%PDF-1.7\n%%EOF");
  if (validateDocumentBytes(small, "application/pdf", small.length + 1) !== "file_size_mismatch") {
    throw new Error("Declared size mismatch must fail");
  }
  const large = new Uint8Array(MAX_BYTES + 1);
  if (validateDocumentBytes(large, "application/pdf", large.length) !== "file_size_out_of_range") {
    throw new Error("Oversized files must fail");
  }
});

Deno.test("calculates a stable SHA-256 digest", async () => {
  const bytes = new TextEncoder().encode("abc");
  const digest = await sha256Hex(bytes);
  if (digest !== "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad") {
    throw new Error("Unexpected SHA-256 digest");
  }
});

Deno.test("accepts only active owner, admin, or accountant membership", () => {
  for (const role of ["owner", "admin", "accountant"]) {
    if (!hasAccountingMembership([{ role }])) throw new Error(`Expected ${role} membership to be allowed`);
  }
});

Deno.test("rejects missing, non-accounting, or ambiguous memberships", () => {
  for (const rows of [[], [{ role: "auditor" }], [{ role: "approver" }], [{ role: "accountant" }, { role: "owner" }], null]) {
    if (hasAccountingMembership(rows)) throw new Error("Non-accounting membership must be rejected");
  }
});


Deno.test("bounded document reader accepts content within the limit", async () => {
  const bytes = new TextEncoder().encode("small document");
  const result = await readLimitedDocumentBytes(new Response(bytes), 32);
  if (new TextDecoder().decode(result) !== "small document") {
    throw new Error("Document bytes were not preserved");
  }
});

Deno.test("bounded document reader rejects oversized declared length", async () => {
  const response = new Response("x", { headers: { "content-length": String(MAX_BYTES + 1) } });
  let rejected = false;
  try { await readLimitedDocumentBytes(response); } catch { rejected = true; }
  if (!rejected) throw new Error("Oversized declared document was accepted");
});

Deno.test("bounded document reader rejects streamed bodies that exceed the limit", async () => {
  const response = new Response(new Uint8Array(33));
  let rejected = false;
  try { await readLimitedDocumentBytes(response, 32); } catch { rejected = true; }
  if (!rejected) throw new Error("Oversized streamed document was accepted");
});

Deno.test("bounded document reader rejects invalid limits", async () => {
  let rejected = false;
  try { await readLimitedDocumentBytes(new Response("x"), MAX_BYTES + 1); } catch { rejected = true; }
  if (!rejected) throw new Error("Invalid maximum was accepted");
});
