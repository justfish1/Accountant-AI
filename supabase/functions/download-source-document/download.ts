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
  const expectedPath = document.organization_id + "/" + document.company_id + "/" + document.id + "/original";
  return document.storage_bucket === bucket && document.storage_path === expectedPath;
}

export function encodeStoragePath(path: string): string {
  return path.split("/").map(encodeURIComponent).join("/");
}

export function buildSignedDownloadUrl(
  baseUrl: string,
  signedPath: unknown,
  originalFilename: string,
  expectedStoragePath: string,
): string | null {
  const expectedPrefix = "/object/sign/" + DOCUMENT_BUCKET + "/";
  const publicStoragePrefix = "/storage/v1";
  if (
    typeof signedPath !== "string" ||
    signedPath.startsWith("//") ||
    /[\u0000-\u001f\u007f]/.test(signedPath)
  ) return null;

  // Storage's create-signed-object endpoint returns a Storage-relative path
  // (/object/sign/...). Public browser URLs must include the gateway prefix.
  const storageRelativePath = signedPath.startsWith(publicStoragePrefix + expectedPrefix)
    ? signedPath.slice(publicStoragePrefix.length)
    : signedPath;
  if (!storageRelativePath.startsWith(expectedPrefix)) return null;

  try {
    const trustedBase = new URL(baseUrl);
    const signedUrl = new URL(publicStoragePrefix + storageRelativePath, trustedBase);
    const publicExpectedPrefix = publicStoragePrefix + expectedPrefix;
    if (
      signedUrl.origin !== trustedBase.origin ||
      signedUrl.username !== "" ||
      signedUrl.password !== "" ||
      signedUrl.hash !== "" ||
      !signedUrl.pathname.startsWith(publicExpectedPrefix) ||
      signedUrl.pathname === publicExpectedPrefix
    ) return null;

    const expectedObjectPath = encodeStoragePath(expectedStoragePath);
    if (signedUrl.pathname !== publicExpectedPrefix + expectedObjectPath) return null;

    const objectPath = signedUrl.pathname.slice(publicExpectedPrefix.length);
    for (const segment of objectPath.split("/")) {
      let decoded: string;
      try {
        decoded = decodeURIComponent(segment);
      } catch {
        return null;
      }
      if (
        decoded === "" ||
        decoded === "." ||
        decoded === ".." ||
        decoded.includes("/") ||
        decoded.includes("\\") ||
        /[\u0000-\u001f\u007f]/.test(decoded)
      ) return null;
    }

    signedUrl.searchParams.set("download", originalFilename);
    return signedUrl.toString();
  } catch {
    return null;
  }
}
