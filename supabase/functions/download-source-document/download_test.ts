import {
  buildSignedDownloadUrl,
  encodeStoragePath,
  hasReservedDocumentPath,
  isDownloadableStatus,
  isValidDocumentId,
} from "./download.ts";

const document = {
  id: "30000000-0000-4000-8000-000000000011",
  organization_id: "10000000-0000-4000-8000-000000000011",
  company_id: "20000000-0000-4000-8000-000000000011",
  storage_bucket: "accounting-documents",
  storage_path: "10000000-0000-4000-8000-000000000011/20000000-0000-4000-8000-000000000011/30000000-0000-4000-8000-000000000011/original",
};

Deno.test("accepts canonical UUID document identifiers only", () => {
  if (!isValidDocumentId(document.id)) throw new Error("Expected canonical UUID to pass");
  for (const value of ["", "not-a-uuid", null, 42, "30000000-0000-4000-8000-00000000001z"]) {
    if (isValidDocumentId(value)) throw new Error(`Unexpectedly accepted document ID: ${String(value)}`);
  }
});

Deno.test("allows only verified lifecycle states for downloads", () => {
  for (const status of ["uploaded", "processing", "processed", "archived"]) {
    if (!isDownloadableStatus(status)) throw new Error(`Expected ${status} to be downloadable`);
  }
  for (const status of ["pending_upload", "uploaded_unverified", "rejected", "quarantined", "deleted", null]) {
    if (isDownloadableStatus(status)) throw new Error(`Unexpectedly allowed status: ${String(status)}`);
  }
});

Deno.test("requires the exact reserved tenant/company/document storage path", () => {
  if (!hasReservedDocumentPath(document)) throw new Error("Expected reserved path to pass");
  if (hasReservedDocumentPath({ ...document, storage_bucket: "public" })) {
    throw new Error("Unexpectedly accepted a different bucket");
  }
  if (hasReservedDocumentPath({ ...document, storage_path: `${document.storage_path}-other` })) {
    throw new Error("Unexpectedly accepted a non-canonical path");
  }
});

Deno.test("encodes each storage path segment without changing separators", () => {
  const encoded = encodeStoragePath("tenant/company/file name.pdf");
  if (encoded !== "tenant/company/file%20name.pdf") throw new Error(`Unexpected encoded path: ${encoded}`);
});

Deno.test("builds a same-origin signed download URL and safely encodes filenames", () => {
  const url = buildSignedDownloadUrl(
    "https://project.supabase.co",
    "/object/sign/accounting-documents/tenant/file?token=abc",
    "invoice #1 & final.pdf",
    "tenant/file",
  );
  if (url !== "https://project.supabase.co/storage/v1/object/sign/accounting-documents/tenant/file?token=abc&download=invoice+%231+%26+final.pdf") {
    throw new Error(`Unexpected signed URL: ${String(url)}`);
  }
});

Deno.test("preserves existing signed URL parameters while setting the download filename", () => {
  const url = buildSignedDownloadUrl(
    "https://project.supabase.co/",
    "/object/sign/accounting-documents/tenant/file?token=abc&download=old.pdf",
    "new name.pdf",
    "tenant/file",
  );
  if (!url || !url.includes("token=abc") || !url.includes("download=new+name.pdf")) {
    throw new Error(`Unexpected signed URL parameters: ${String(url)}`);
  }
});

Deno.test("accepts an already gateway-prefixed Storage signed path without double-prefixing", () => {
  const url = buildSignedDownloadUrl(
    "https://project.supabase.co",
    "/storage/v1/object/sign/accounting-documents/tenant/file?token=abc",
    "invoice.pdf",
    "tenant/file",
  );
  if (url !== "https://project.supabase.co/storage/v1/object/sign/accounting-documents/tenant/file?token=abc&download=invoice.pdf") {
    throw new Error(`Unexpected gateway-prefixed signed URL: ${String(url)}`);
  }
});

Deno.test("rejects cross-origin, traversal, encoded separator, and malformed signed URL forms", () => {
  for (const value of [
    "https://attacker.example/file",
    "//attacker.example/object/sign/accounting-documents/file",
    "/object/sign/other-bucket/file",
    "/object/public/accounting-documents/file",
    "/object/sign/accounting-documents/../other/file",
    "/object/sign/accounting-documents/%2e%2e/other/file",
    "/object/sign/accounting-documents/tenant%2Fother/file",
    "/object/sign/accounting-documents/tenant%5Cother/file",
    "/object/sign/accounting-documents/file#fragment",
    "/object/sign/accounting-documents/tenant/other?token=abc",
    "/object/sign/accounting-documents/",
    null,
  ]) {
    if (buildSignedDownloadUrl("https://project.supabase.co", value, "file.pdf", "tenant/file") !== null) {
      throw new Error(`Unexpectedly accepted signed URL: ${String(value)}`);
    }
  }
});
