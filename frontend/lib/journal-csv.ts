import { tr } from "./i18n.ts";
export type JournalCsvAccount = {
  id: string;
  code: string;
  is_active: boolean;
};

export type JournalCsvPeriod = {
  id: string;
  starts_on: string;
  ends_on: string;
};

export type JournalLineDraft = {
  accountId: string;
  debit: string;
  credit: string;
};

export type ImportedJournalDraft = {
  reference: string;
  entryDate: string;
  description: string;
  periodId: string;
  lines: JournalLineDraft[];
  total: string;
};

function parseCsvRows(input: string): string[][] {
  const rows: string[][] = [];
  let row: string[] = [];
  let cell = "";
  let quoted = false;
  for (let index = 0; index < input.length; index += 1) {
    const char = input[index];
    if (quoted) {
      if (char === '"' && input[index + 1] === '"') {
        cell += '"';
        index += 1;
      } else if (char === '"') {
        quoted = false;
      } else {
        cell += char;
      }
    } else if (char === '"' && cell.trim().length === 0) {
      cell = "";
      quoted = true;
    } else if (char === ",") {
      row.push(cell.trim());
      cell = "";
    } else if (char === "\n") {
      row.push(cell.trim().replace(/\r$/, ""));
      if (row.some(value => value.length > 0)) rows.push(row);
      row = [];
      cell = "";
    } else if (char !== "\r") {
      cell += char;
    }
  }
  if (quoted) throw new Error(tr("ملف CSV يحتوي على علامة اقتباس غير مكتملة."));
  row.push(cell.trim());
  if (row.some(value => value.length > 0)) rows.push(row);
  return rows;
}

export function csvAmountUnits(value: string): bigint | null {
  if (!/^\d+(?:\.\d{1,4})?$/.test(value)) return null;
  const [whole, fraction = ""] = value.split(".");
  try {
    return BigInt(whole) * BigInt(10000) + BigInt(fraction.padEnd(4, "0"));
  } catch {
    return null;
  }
}

function formatCsvUnits(units: bigint): string {
  return `${units / BigInt(10000)}.${(units % BigInt(10000)).toString().padStart(4, "0")}`;
}

export function parseJournalImportCsv(
  content: string,
  availableAccounts: JournalCsvAccount[],
  period: JournalCsvPeriod,
): ImportedJournalDraft[] {
  const rows = parseCsvRows(content.replace(/^\uFEFF/, ""));
  if (rows.length < 2) throw new Error(tr("ملف CSV فارغ أو لا يحتوي على قيود."));
  const headers = rows[0].map(value => value.toLowerCase());
  const required = ["reference", "entry_date", "description", "account_code", "debit", "credit"];
  if (headers.length !== required.length || required.some((value, index) => headers[index] !== value)) {
    throw new Error(tr("ترتيب الأعمدة المطلوب: reference, entry_date, description, account_code, debit, credit."));
  }

  const accountByCode = new Map(availableAccounts.filter(account => account.is_active).map(account => [account.code, account]));
  const grouped = new Map<string, ImportedJournalDraft & { debitUnits: bigint; creditUnits: bigint }>();
  for (let rowIndex = 1; rowIndex < rows.length; rowIndex += 1) {
    const row = rows[rowIndex];
    const lineNumber = rowIndex + 1;
    if (row.length !== required.length) throw new Error(tr("عدد الأعمدة غير صحيح في السطر {0}.", lineNumber));
    const [reference, entryDate, description, accountCode, debitText, creditText] = row;
    if (!reference || reference.length > 80) throw new Error(tr("مرجع القيد مفقود أو طويل في السطر {0}.", lineNumber));
    if (!/^\d{4}-\d{2}-\d{2}$/.test(entryDate)) throw new Error(tr("التاريخ يجب أن يكون YYYY-MM-DD في السطر {0}.", lineNumber));
    const dateValue = new Date(`${entryDate}T00:00:00.000Z`);
    if (Number.isNaN(dateValue.getTime()) || dateValue.toISOString().slice(0, 10) !== entryDate) {
      throw new Error(tr("تاريخ غير صحيح في السطر {0}.", lineNumber));
    }
    if (entryDate < period.starts_on || entryDate > period.ends_on) {
      throw new Error(tr("تاريخ القيد خارج الفترة المفتوحة في السطر {0}.", lineNumber));
    }
    if (!description || description.length > 500) throw new Error(tr("بيان القيد مفقود أو طويل في السطر {0}.", lineNumber));
    const account = accountByCode.get(accountCode);
    if (!account) throw new Error(tr("كود الحساب {0} غير موجود أو غير نشط في السطر {1}.", accountCode || tr("(فارغ)"), lineNumber));
    const debit = csvAmountUnits(debitText);
    const credit = csvAmountUnits(creditText);
    if (debit === null || credit === null || ((debit > BigInt(0)) === (credit > BigInt(0)))) {
      throw new Error(tr("أدخل مديناً أو دائناً موجباً واحداً فقط وبحد أقصى 4 منازل عشرية في السطر {0}.", lineNumber));
    }

    let draft = grouped.get(reference);
    if (!draft) {
      if (grouped.size >= 100) throw new Error(tr("الحد الأقصى للاستيراد 100 قيد في الملف الواحد."));
      draft = {
        reference, entryDate, description, periodId: period.id, lines: [], total: "",
        debitUnits: BigInt(0), creditUnits: BigInt(0),
      };
      grouped.set(reference, draft);
    } else if (draft.entryDate !== entryDate || draft.description !== description) {
      throw new Error(tr("تاريخ وبيان القيد يجب أن يظلا ثابتين لكل مرجع؛ راجع السطر {0}.", lineNumber));
    }
    if (draft.lines.length >= 500) throw new Error(tr("القيد {0} تجاوز 500 سطر.", reference));
    draft.lines.push({ accountId: account.id, debit: debitText, credit: creditText });
    draft.debitUnits += debit;
    draft.creditUnits += credit;
  }

  const result: ImportedJournalDraft[] = [];
  for (const draft of grouped.values()) {
    if (draft.lines.length < 2) throw new Error(tr("القيد {0} يجب أن يحتوي على سطرين على الأقل.", draft.reference));
    if (draft.debitUnits <= BigInt(0) || draft.debitUnits !== draft.creditUnits) {
      throw new Error(tr("القيد {0} غير متوازن: إجمالي المدين والدائن يجب أن يتساويا.", draft.reference));
    }
    const { debitUnits, creditUnits, ...cleanDraft } = draft;
    result.push({ ...cleanDraft, total: formatCsvUnits(debitUnits) });
  }
  return result;
}
