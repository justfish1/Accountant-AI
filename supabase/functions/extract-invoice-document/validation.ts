const ALLOWED_KEYS = new Set([
  "document_language", "supplier_name", "supplier_tax_id", "invoice_number",
  "issue_date", "due_date", "currency", "subtotal", "discount_total",
  "tax_total", "other_charges", "withholding_tax", "grand_total",
  "lines", "evidence", "warnings", "confidence", "status",
]);
const MONEY_KEYS = [
  "subtotal", "discount_total", "tax_total", "other_charges",
  "withholding_tax", "grand_total",
];

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function optionalText(value: unknown, max: number, field: string): void {
  if (value !== undefined && value !== null &&
      (typeof value !== "string" || value.trim().length === 0 || value.length > max)) {
    throw new Error(`Invalid extracted field: ${field}`);
  }
}

function optionalMoney(value: unknown, field: string): void {
  if (value === undefined || value === null) return;
  // Keep monetary/quantity values as decimal strings: parsing JSON numbers into
  // JavaScript doubles can silently lose accounting precision.
  if (typeof value !== "string" || !/^\d{1,16}(\.\d{1,4})?$/.test(value)) {
    throw new Error(`Invalid extracted amount: ${field}`);
  }
}

function decimalToUnits(value: unknown): bigint {
  if (typeof value !== "string") throw new Error("Expected an exact decimal string");
  const [whole, fraction = ""] = value.split(".");
  return BigInt(whole) * 10_000n + BigInt(fraction.padEnd(4, "0"));
}

function absolute(value: bigint): bigint {
  return value < 0n ? -value : value;
}

export function validateInvoiceExtraction(input: unknown): Record<string, unknown> {
  if (!isRecord(input)) throw new Error("Provider response must be a JSON object");
  for (const key of Object.keys(input)) {
    if (!ALLOWED_KEYS.has(key)) throw new Error(`Unsupported extraction field: ${key}`);
  }
  const language = input.document_language ?? "unknown";
  if (!["ar", "en", "mixed", "unknown"].includes(String(language))) {
    throw new Error("Invalid document language");
  }
  for (const [field, max] of [
    ["supplier_name", 250], ["supplier_tax_id", 80], ["invoice_number", 120],
  ] as const) optionalText(input[field], max, field);
  if (input.currency !== undefined && input.currency !== null &&
      (typeof input.currency !== "string" || !/^[A-Z]{3}$/.test(input.currency))) {
    throw new Error("Currency must be an uppercase three-letter code");
  }
  for (const field of MONEY_KEYS) optionalMoney(input[field], field);
  if (typeof input.confidence !== "number" || !Number.isFinite(input.confidence) ||
      input.confidence < 0 || input.confidence > 1) {
    throw new Error("Extraction confidence must be between 0 and 1");
  }
  for (const field of ["issue_date", "due_date"] as const) {
    const value = input[field];
    if (value !== undefined && value !== null &&
        (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value) ||
         Number.isNaN(Date.parse(value)) ||
         new Date(value).toISOString().slice(0, 10) !== value)) {
      throw new Error(`Invalid date: ${field}`);
    }
  }
  if (typeof input.issue_date === "string" && typeof input.due_date === "string" &&
      input.due_date < input.issue_date) throw new Error("Due date precedes issue date");
  if (input.status !== undefined && input.status !== "needs_review") {
    throw new Error("Provider cannot approve or post extracted invoices");
  }
  const lines = input.lines ?? [];
  if (!Array.isArray(lines) || lines.length > 500) throw new Error("Invalid invoice lines");
  for (const [index, line] of lines.entries()) {
    if (!isRecord(line)) throw new Error(`Invalid invoice line ${index}`);
    for (const key of Object.keys(line)) {
      if (!["description", "quantity", "unit", "unit_price", "net_amount",
        "tax_rate_percent", "tax_amount", "confidence"].includes(key)) {
        throw new Error(`Unsupported invoice line field: ${key}`);
      }
    }
    optionalText(line.description, 500, "line.description");
    if (typeof line.description !== "string") throw new Error("Invoice line description is required");
    for (const field of ["quantity", "unit_price", "net_amount", "tax_amount"] as const) {
      optionalMoney(line[field], `line.${field}`);
    }
    if (line.quantity !== undefined && line.quantity !== null && decimalToUnits(line.quantity) <= 0n) {
      throw new Error("Invoice line quantity must be positive");
    }
    optionalText(line.unit, 40, "line.unit");
    if (line.tax_rate_percent !== undefined && line.tax_rate_percent !== null &&
        (typeof line.tax_rate_percent !== "number" || !Number.isFinite(line.tax_rate_percent) ||
         line.tax_rate_percent < 0 || line.tax_rate_percent > 100)) {
      throw new Error("Invalid invoice line tax rate");
    }
    if (typeof line.confidence !== "number" || !Number.isFinite(line.confidence) ||
        line.confidence < 0 || line.confidence > 1) {
      throw new Error("Invalid invoice line confidence");
    }
  }
  const evidence = input.evidence ?? [];
  if (!Array.isArray(evidence) || evidence.length > 1000) throw new Error("Invalid extraction evidence");
  for (const item of evidence) {
    if (!isRecord(item) || typeof item.field_path !== "string" ||
        item.field_path.length < 1 || item.field_path.length > 120 ||
        typeof item.excerpt !== "string" || item.excerpt.trim().length < 1 ||
        item.excerpt.length > 1200 ||
        (item.page_number !== undefined && item.page_number !== null &&
          (!Number.isInteger(item.page_number) || Number(item.page_number) < 1))) {
      throw new Error("Invalid field-level extraction evidence");
    }
  }
  const warnings = input.warnings ?? [];
  if (!Array.isArray(warnings) || warnings.length > 100 ||
      warnings.some(value => typeof value !== "string" || value.length > 500)) {
    throw new Error("Invalid extraction warnings");
  }

  const evidencePaths = new Set(evidence.map(item => (item as Record<string, unknown>).field_path));
  const requiredEvidencePaths: string[] = [];
  for (const field of [
    "supplier_name", "supplier_tax_id", "invoice_number", "issue_date", "due_date",
    "currency", ...MONEY_KEYS,
  ]) {
    if (input[field] !== undefined && input[field] !== null) requiredEvidencePaths.push(field);
  }
  for (const [index, line] of lines.entries()) {
    for (const field of [
      "description", "quantity", "unit", "unit_price", "net_amount",
      "tax_rate_percent", "tax_amount",
    ]) {
      if (line[field] !== undefined && line[field] !== null) {
        requiredEvidencePaths.push(`lines.${index}.${field}`);
      }
    }
  }
  for (const path of requiredEvidencePaths) {
    if (!evidencePaths.has(path)) {
      throw new Error(`Missing evidence for extracted field: ${path}`);
    }
  }
  for (const path of evidencePaths) {
    if (!requiredEvidencePaths.includes(String(path))) {
      throw new Error(`Evidence references an absent or unsupported extracted field: ${path}`);
    }
  }

  const normalizedWarnings = [...warnings] as string[];
  const amount = (value: unknown) => value === undefined || value === null ? 0n : decimalToUnits(value);
  // Compare in 1/10,000 currency units; 0.02 is the existing warning tolerance.
  const tolerance = 200n;
  if (input.grand_total !== undefined && input.grand_total !== null) {
    const expected = amount(input.subtotal) - amount(input.discount_total) +
      amount(input.tax_total) + amount(input.other_charges) - amount(input.withholding_tax);
    if (absolute(expected - amount(input.grand_total)) > tolerance &&
        !normalizedWarnings.includes("invoice_total_mismatch")) {
      normalizedWarnings.push("invoice_total_mismatch");
    }
  }
  if (lines.length > 0 && input.subtotal !== undefined && input.subtotal !== null &&
      lines.every(line => line.net_amount !== undefined && line.net_amount !== null)) {
    const lineTotal = lines.reduce((sum, line) => sum + amount(line.net_amount), 0n);
    if (absolute(lineTotal - amount(input.subtotal)) > tolerance &&
        !normalizedWarnings.includes("invoice_lines_subtotal_mismatch")) {
      normalizedWarnings.push("invoice_lines_subtotal_mismatch");
    }
  }

  return { ...input, document_language: language, lines, evidence, warnings: normalizedWarnings, status: "needs_review" };
}
