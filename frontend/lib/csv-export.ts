export type CsvCell = string | number | null | undefined;

/**
 * Serialize untrusted report values as spreadsheet-safe UTF-8 CSV.
 * Numeric values remain numeric (including negative balances); text cells
 * that could be interpreted as formulas are prefixed with an apostrophe.
 */
export function serializeCsv(
  headers: CsvCell[],
  rows: CsvCell[][],
): string {
  const encodeCell = (value: CsvCell): string => {
    let text = typeof value === "number"
      ? (Number.isFinite(value) ? String(value) : "")
      : String(value ?? "");
    const trimmed = text.trimStart();
    const numericLiteral = /^-?(?:0|[1-9]\d*)(?:\.\d+)?$/.test(trimmed);
    if (!numericLiteral && /^[=+\-@]/.test(trimmed)) {
      text = "'" + text;
    }
    return '"' + text.replace(/"/g, '""') + '"';
  };

  return "\uFEFF" + [headers, ...rows]
    .map(row => row.map(encodeCell).join(","))
    .join("\r\n");
}

export function downloadCsv(
  filename: string,
  headers: CsvCell[],
  rows: CsvCell[][],
): void {
  const blob = new Blob([serializeCsv(headers, rows)], {
    type: "text/csv;charset=utf-8",
  });
  const url = window.URL.createObjectURL(blob);
  const link = window.document.createElement("a");
  link.href = url;
  link.download = filename;
  window.document.body.appendChild(link);
  link.click();
  link.remove();
  window.setTimeout(() => window.URL.revokeObjectURL(url), 1000);
}
