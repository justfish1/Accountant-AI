const MAX_ADAPTER_RESPONSE_BYTES = 2 * 1024 * 1024;

export function validateAdapterUrl(rawUrl: string, allowedHost: string): URL {
  const host = allowedHost.trim().toLowerCase();
  const isIpLiteral = /^\d{1,3}(\.\d{1,3}){3}$/.test(host) || host.includes(":");
  const isLocalHostname = host === "localhost" || host.endsWith(".localhost") ||
    host.endsWith(".local") || host.endsWith(".internal");
  if (!host || host.includes("/") || host.includes(":") || host.includes("@") ||
      isIpLiteral || isLocalHostname || !host.includes(".")) {
    throw new Error("A single public adapter hostname is required");
  }
  const url = new URL(rawUrl);
  if (
    url.protocol !== "https:" ||
    url.hostname.toLowerCase() !== host ||
    (url.port !== "" && url.port !== "443") ||
    url.username !== "" ||
    url.password !== "" ||
    url.hash !== ""
  ) {
    throw new Error("Adapter URL must use HTTPS on the explicitly approved hostname");
  }
  return url;
}

export async function readLimitedJson(
  response: { headers: Headers; body: ReadableStream<Uint8Array> | null },
  maxBytes = MAX_ADAPTER_RESPONSE_BYTES,
): Promise<unknown> {
  if (!Number.isSafeInteger(maxBytes) || maxBytes < 1 || maxBytes > MAX_ADAPTER_RESPONSE_BYTES) {
    throw new Error("Invalid adapter response byte limit");
  }
  const declaredLength = response.headers.get("content-length");
  if (declaredLength !== null) {
    const length = Number(declaredLength);
    if (!Number.isSafeInteger(length) || length < 0 || length > maxBytes) {
      throw new Error("Adapter response exceeds the permitted size");
    }
  }
  if (!response.body) throw new Error("Adapter response body is empty");
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > maxBytes) {
        await reader.cancel();
        throw new Error("Adapter response exceeds the permitted size");
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
}

export async function readLimitedBytes(
  response: Response,
  maxBytes: number,
): Promise<Uint8Array> {
  if (!Number.isSafeInteger(maxBytes) || maxBytes < 1 || maxBytes > 15 * 1024 * 1024) {
    throw new Error("Invalid source document byte limit");
  }
  const declaredLength = response.headers.get("content-length");
  if (declaredLength !== null) {
    const length = Number(declaredLength);
    if (!Number.isSafeInteger(length) || length < 0 || length > maxBytes) {
      throw new Error("Source document exceeds the permitted size");
    }
  }
  if (!response.body) throw new Error("Source document response body is empty");
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > maxBytes) {
        await reader.cancel();
        throw new Error("Source document exceeds the permitted size");
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return bytes;
}
