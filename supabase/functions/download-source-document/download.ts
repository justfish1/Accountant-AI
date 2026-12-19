export const DOCUMENT_BUCKET = "accounting-documents";

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const DOWNLOADABLE_STATUSES = new Set(["uploaded", "processing", "processed", "archived"]);

export type DownloadDocumentPath = {
  id: string;
  organization_id: string;
  company_id: string;
  storage_bucket: string;
  storage_path: string;
};

export function isValidDocumentId(value: unknown): value is string {
  return typeof value === "string" && UUID_PATTERN.test(value);
}

export function isDownloadableStatus(status: unknown): boolean {
  return typeof status === "string" && DOWNLOADABLE_STATUSES.has(status);
}

export function hasReservedDocumentPath(document: DownloadDocumentPath, bucket = DOCUMENT_BUCKET): boolean {
  const expectedPath = `${document.organization_id}/${document.company_id}/${document.id}/original`;
  return document.storage_bucket === bucket && document.storage_path === expectedPath;
}

export function encodeStoragePath(path: string): string {
  return path.split("/").map(encodeURIComponent).join("/");
}

export function buildSignedDownloadUrl(
  baseUrl: string,
  signedPath: unknown,
  originalFilename: string,
): string | null {
  if (
    typeof signedPath !== "string" ||
    !signedPath.startsWith(`/object/sign/${DOCUMENT_BUCKET}/`) ||
    signedPath.startsWith("//") ||
    signedPath.includes("#")
  ) return null;

  const separator = signedPath.includes("?") ? "&" : "?";
  return `${baseUrl}${signedPath}${separator}download=${encodeURIComponent(originalFilename)}`;
}
