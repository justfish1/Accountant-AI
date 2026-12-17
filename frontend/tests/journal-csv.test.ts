import { assertEquals, assertThrows } from "jsr:@std/assert";
import { parseJournalImportCsv } from "../lib/journal-csv.ts";

const accounts = [
  { id: "cash-id", code: "1000", is_active: true },
  { id: "sales-id", code: "4000", is_active: true },
  { id: "inactive-id", code: "5000", is_active: false },
];
const period = { id: "period-id", starts_on: "2026-01-01", ends_on: "2026-12-31" };

Deno.test("groups CSV rows into a balanced draft with exact decimal precision", () => {
  const csv = [
    "reference,entry_date,description,account_code,debit,credit",
    'SALE-001,2026-01-15,"Cash sale, counter",1000,125.5001,0',
    'SALE-001,2026-01-15,"Cash sale, counter",4000,0,125.5001',
  ].join("\n");
  const result = parseJournalImportCsv(csv, accounts, period);
  assertEquals(result.length, 1);
  assertEquals(result[0].lines.length, 2);
  assertEquals(result[0].total, "125.5001");
  assertEquals(result[0].description, "Cash sale, counter");
});

Deno.test("supports a UTF-8 BOM before the CSV header", () => {
  const csv = "\uFEFFreference,entry_date,description,account_code,debit,credit\n" +
    "SALE-002,2026-02-01,Sale,1000,10,0\n" +
    "SALE-002,2026-02-01,Sale,4000,0,10";
  assertEquals(parseJournalImportCsv(csv, accounts, period).length, 1);
});

Deno.test("rejects unbalanced entries", () => {
  const csv = "reference,entry_date,description,account_code,debit,credit\n" +
    "BAD-001,2026-01-15,Sale,1000,10,0\n" +
    "BAD-001,2026-01-15,Sale,4000,0,9";
  assertThrows(() => parseJournalImportCsv(csv, accounts, period), Error, "غير متوازن");
});

Deno.test("rejects unknown and inactive account codes", () => {
  const csv = "reference,entry_date,description,account_code,debit,credit\n" +
    "BAD-002,2026-01-15,Sale,5000,10,0\n" +
    "BAD-002,2026-01-15,Sale,4000,0,10";
  assertThrows(() => parseJournalImportCsv(csv, accounts, period), Error, "غير موجود أو غير نشط");
});

Deno.test("rejects entries outside the selected open period", () => {
  const csv = "reference,entry_date,description,account_code,debit,credit\n" +
    "BAD-003,2027-01-01,Sale,1000,10,0\n" +
    "BAD-003,2027-01-01,Sale,4000,0,10";
  assertThrows(() => parseJournalImportCsv(csv, accounts, period), Error, "خارج الفترة");
});

Deno.test("rejects more than four decimal places", () => {
  const csv = "reference,entry_date,description,account_code,debit,credit\n" +
    "BAD-004,2026-01-15,Sale,1000,10.00001,0\n" +
    "BAD-004,2026-01-15,Sale,4000,0,10.00001";
  assertThrows(() => parseJournalImportCsv(csv, accounts, period), Error, "4 منازل عشرية");
});

Deno.test("rejects inconsistent descriptions for the same reference", () => {
  const csv = "reference,entry_date,description,account_code,debit,credit\n" +
    "BAD-005,2026-01-15,Sale A,1000,10,0\n" +
    "BAD-005,2026-01-15,Sale B,4000,0,10";
  assertThrows(() => parseJournalImportCsv(csv, accounts, period), Error, "يجب أن يظلا ثابتين");
});

Deno.test("rejects malformed CSV quoting and invalid headers", () => {
  assertThrows(() => parseJournalImportCsv('reference,entry_date,description,account_code,debit,credit\nX,2026-01-15,"broken,1000,10,0', accounts, period));
  assertThrows(() => parseJournalImportCsv("date,description,account,debit,credit\n", accounts, period));
});

import { serializeCsv } from "../lib/csv-export.ts";

Deno.test("serializes UTF-8 CSV with quoting and escaped quotes", () => {
  const csv = serializeCsv(["name", "note"], [["Customer, A", 'said "paid"']]);
  assertEquals(csv, '\uFEFF"name","note"\r\n"Customer, A","said ""paid"""');
});

Deno.test("neutralizes formula-like text while preserving negative numeric values", () => {
  const csv = serializeCsv(["description", "amount"], [
    ["=HYPERLINK(\"https://example.invalid\")", -125.5],
    ["  @SUM(A1:A2)", "-42.2500"],
    ["-not-a-number", "+cmd|/C calc"],
  ]);
  assertEquals(csv, '\uFEFF"description","amount"\r\n"\'=HYPERLINK(""https://example.invalid"")","-125.5"\r\n"\'  @SUM(A1:A2)","-42.2500"\r\n"\'-not-a-number","\'+cmd|/C calc"');
});

Deno.test("serializes null cells as empty quoted cells", () => {
  assertEquals(serializeCsv(["a", "b"], [[null, undefined]]), '\uFEFF"a","b"\r\n"",""');
});
