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
