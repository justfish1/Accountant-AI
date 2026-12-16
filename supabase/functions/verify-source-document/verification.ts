export const MAX_BYTES = 15 * 1024 * 1024;

export function signatureMatches(bytes: Uint8Array, mediaType: string): boolean {
  if (mediaType === "application/pdf") {
    if (bytes.length < 10) return false;
    const header = new TextDecoder().decode(bytes.subarray(0, 5));
    const tail = new TextDecoder().decode(bytes.subarray(Math.max(0, bytes.length - 1024)));
    return header === "%PDF-" && tail.includes("%%EOF");
  }

  if (mediaType === "image/jpeg") {
    return bytes.length >= 4 &&
      bytes[0] === 0xff && bytes[1] === 0xd8 &&
      bytes[bytes.length - 2] === 0xff && bytes[bytes.length - 1] === 0xd9;
  }

  if (mediaType === "image/png") {
    const pngHeader = [137, 80, 78, 71, 13, 10, 26, 10];
    const pngEnd = [73, 69, 78, 68, 174, 66, 96, 130];
    return bytes.length >= 20 &&
      pngHeader.every((value, index) => bytes[index] === value) &&
      pngEnd.every((value, index) => bytes[bytes.length - 8 + index] === value);
  }

  return false;
}

export function validateDocumentBytes(
  bytes: Uint8Array,
  mediaType: string,
  declaredSize: number,
): string | null {
  if (bytes.byteLength < 1 || bytes.byteLength > MAX_BYTES) return "file_size_out_of_range";
  if (bytes.byteLength !== declaredSize) return "file_size_mismatch";
  if (!signatureMatches(bytes, mediaType)) return "file_signature_mismatch";
  return null;
}

export async function sha256Hex(bytes: Uint8Array): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", bytes.slice().buffer as ArrayBuffer);
  return Array.from(new Uint8Array(digest), value => value.toString(16).padStart(2, "0")).join("");
}

export function hasAccountingMembership(rows: unknown): boolean {
  if (!Array.isArray(rows) || rows.length !== 1) return false;
  const role = (rows[0] as { role?: unknown } | null)?.role;
  return role === "owner" || role === "admin" || role === "accountant";
}


// The pure helpers are tested in CI by running this module directly with Deno.
// The guard keeps test registration out of the deployed Edge Function module graph.
if (import.meta.main) {
  Deno.test("accepts a PDF with matching header and EOF marker", () => {
    const bytes = new TextEncoder().encode("%PDF-1.7\\nbody\\n%%EOF");
    if (!signatureMatches(bytes, "application/pdf")) throw new Error("Expected valid PDF signature");
    if (validateDocumentBytes(bytes, "application/pdf", bytes.length) !== null) throw new Error("Expected PDF validation success");
  });

  Deno.test("rejects a PDF with a mismatched signature", () => {
    const bytes = new TextEncoder().encode("not a PDF document");
    if (validateDocumentBytes(bytes, "application/pdf", bytes.length) !== "file_signature_mismatch") throw new Error("Expected invalid PDF rejection");
  });

  Deno.test("accepts JPEG markers and rejects truncated JPEG data", () => {
    const valid = new Uint8Array([0xff, 0xd8, 0x12, 0xff, 0xd9]);
    const truncated = new Uint8Array([0xff, 0xd8, 0x12, 0x00]);
    if (!signatureMatches(valid, "image/jpeg")) throw new Error("Expected JPEG markers");
    if (signatureMatches(truncated, "image/jpeg")) throw new Error("Expected truncated JPEG rejection");
  });

  Deno.test("accepts PNG header and IEND marker", () => {
    const bytes = new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130]);
    if (!signatureMatches(bytes, "image/png")) throw new Error("Expected PNG signature");
  });

  Deno.test("rejects empty, oversized, and size-mismatched files", () => {
    if (validateDocumentBytes(new Uint8Array(), "application/pdf", 0) !== "file_size_out_of_range") throw new Error("Expected empty file rejection");
    if (validateDocumentBytes(new Uint8Array(MAX_BYTES + 1), "application/pdf", MAX_BYTES + 1) !== "file_size_out_of_range") throw new Error("Expected oversized file rejection");
    const pdf = new TextEncoder().encode("%PDF-1.7\\n%%EOF");
    if (validateDocumentBytes(pdf, "application/pdf", pdf.length + 1) !== "file_size_mismatch") throw new Error("Expected size mismatch rejection");
  });

  Deno.test("rejects unsupported media types", () => {
    const bytes = new TextEncoder().encode("%PDF-1.7\\n%%EOF");
    if (signatureMatches(bytes, "application/x-msdownload")) throw new Error("Unexpected unsupported media type acceptance");
  });

  Deno.test("checks SHA-256 using a known test vector", async () => {
    const digest = await sha256Hex(new TextEncoder().encode("abc"));
    if (digest !== "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad") throw new Error("Unexpected SHA-256 digest");
  });

  Deno.test("accepts only current accounting roles for verification", () => {
    for (const role of ["owner", "admin", "accountant"]) {
      if (!hasAccountingMembership([{ role }])) throw new Error(`Expected ${role} to be allowed`);
    }
    for (const role of ["viewer", "approver", "unknown"]) {
      if (hasAccountingMembership([{ role }])) throw new Error(`Expected ${role} to be denied`);
    }
    if (hasAccountingMembership([]) || hasAccountingMembership([{ role: "owner" }, { role: "viewer" }])) throw new Error("Expected empty or ambiguous memberships to be denied");
  });
}
