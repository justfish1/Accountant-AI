"use client";
import { tr, locale } from "@/lib/i18n";
import { useEffect, useRef, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";
import { csvAmountUnits, parseJournalImportCsv, type ImportedJournalDraft } from "@/lib/journal-csv";
import { downloadCsv } from "@/lib/csv-download";

type Organization = { organization_id: string; role: string; organizations?: { name?: string; default_locale?: string } };
type OrganizationInvitation = { invitation_id: string; email: string; role: string; status: string; expires_at: string; created_at: string };
type Company = { id: string; legal_name: string; base_currency: string; country_code: string };
type Account = { id: string; code: string; name: string; account_type: string; parent_account_id: string | null; is_active: boolean };
type TrialBalanceRow = { account_code: string; account_name: string; total_debit: string; total_credit: string; debit_balance: string; credit_balance: string };
type GeneralLedgerRow = { journal_entry_id: string; entry_number: number; entry_date: string; entry_description: string; line_number: number; account_id: string; account_code: string; account_name: string; line_description: string | null; debit: string; credit: string };
type Period = { id: string; name: string; starts_on: string; ends_on: string; status: string };
type JournalEntry = { id: string; entry_number: number | null; entry_date: string; description: string; status: string; created_by: string | null };
type StatementAccount = { account_id: string | null; account_code: string; account_name: string; account_type: string; amount: string };
type IncomeStatementReport = { accounts: StatementAccount[]; total_revenue: string; total_expenses: string; net_income: string };
type BalanceSheetReport = { accounts: StatementAccount[]; total_assets: string; total_liabilities: string; total_equity: string; liabilities_and_equity: string; balance_difference: string };
type JournalLineDraft = { accountId: string; debit: string; credit: string };
type SourceDocument = { id: string; uploaded_by: string; original_filename: string; declared_media_type: string; byte_size: number; category: string; status: string; storage_bucket: string; storage_path: string; created_at: string; uploaded_at: string | null; verified_at: string | null };
type InvoiceExtractionEvidence = { field_path: string; excerpt: string; page_number?: number | null };
type InvoiceExtractionRecord = { id: string; source_document_id: string; attempt_number: number; provider_name: string; confidence: string | number; created_at: string; extraction_payload: { status?: string; document_language?: string; invoice_number?: string | null; supplier_name?: string | null; supplier_tax_id?: string | null; issue_date?: string | null; due_date?: string | null; subtotal?: string | number | null; discount_total?: string | number | null; tax_total?: string | number | null; other_charges?: string | number | null; withholding_tax?: string | number | null; grand_total?: string | number | null; currency?: string | null; warnings?: string[]; evidence?: InvoiceExtractionEvidence[] } };
type InvoiceReviewOutcome = "accepted" | "corrected" | "rejected";
type InvoiceReviewRecord = { id: string; extraction_id: string; source_document_id: string; review_number: number; reviewer_user_id: string; outcome: InvoiceReviewOutcome; reviewed_payload: InvoiceExtractionRecord["extraction_payload"]; reviewer_notes: string | null; created_at: string };
type InvoiceReviewDraft = {
  outcome: InvoiceReviewOutcome;
  supplier_name: string;
  invoice_number: string;
  issue_date: string;
  due_date: string;
  grand_total: string;
  currency: string;
  tax_total: string;
  reviewer_notes: string;
};
type AuditEvent = { id: number; organization_id: string; company_id: string | null; actor_user_id: string | null; event_type: string; entity_type: string; entity_id: string | null; details: Record<string, unknown>; occurred_at: string };
type AuditFinding = { type: string; severity: "medium"; entry_date: string; description: string; entries: { id: string; entry_number: number | null; line_count: number; total_debit: string }[]; explanation: string };
type AIJournalProposalLine = { account_id: string; account_code: string; account_name: string; account_type: string; debit: string; credit: string; evidence: string };
type AIJournalProposal = { status: "proposal" | "needs_input"; summary: string; assumptions: string[]; warnings: string[]; confidence: number; lines: AIJournalProposalLine[]; total_debit: string; total_credit: string; human_review_required: boolean; execution_performed: boolean; notice?: string };
type AIFinancialAnalysis = {
  period: { start_date: string; end_date: string; balance_as_of: string };
  currency: string;
  metrics: Record<string, string | null>;
  analysis: {
    summary: string;
    insights: { title: string; explanation: string; metric_keys: string[]; priority: "low" | "medium" | "high"; confidence: number }[];
    warnings: string[];
    follow_up_questions: string[];
    confidence: number;
  };
  human_review_required: boolean;
  external_model_used: boolean;
  execution_performed: boolean;
  notice: string;
};
type PendingDocumentUpload = { documentId: string; bucket: string; path: string; mediaType: string; fileName: string; byteSize: number; lastModified: number; uploaded: boolean };
export default function Dashboard({ email }: { email: string }) {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [currentUserId, setCurrentUserId] = useState("");
  const [companies, setCompanies] = useState<Company[]>([]);
  const [selectedOrg, setSelectedOrg] = useState("");
  const [selectedCompany, setSelectedCompany] = useState("");
  const selectedCompanyRef = useRef("");
  const [accounts, setAccounts] = useState<Account[]>([]);
  const [trialBalance, setTrialBalance] = useState<TrialBalanceRow[]>([]);
  const [generalLedger, setGeneralLedger] = useState<GeneralLedgerRow[]>([]);
  const [ledgerAccountId, setLedgerAccountId] = useState("");
  const [ledgerOffset, setLedgerOffset] = useState(0);
  const [ledgerHasMore, setLedgerHasMore] = useState(false);
  const [ledgerLoading, setLedgerLoading] = useState(false);
  const [periods, setPeriods] = useState<Period[]>([]);
  const [journalEntries, setJournalEntries] = useState<JournalEntry[]>([]);
  const [documents, setDocuments] = useState<SourceDocument[]>([]);
  const [invoiceExtractions, setInvoiceExtractions] = useState<Record<string, InvoiceExtractionRecord[]>>({});
  const [invoiceReviews, setInvoiceReviews] = useState<Record<string, InvoiceReviewRecord[]>>({});
  const [invoiceExtractionLoading, setInvoiceExtractionLoading] = useState("");
  const [reviewingExtraction, setReviewingExtraction] = useState<InvoiceExtractionRecord | null>(null);
  const [invoiceReviewDraft, setInvoiceReviewDraft] = useState<InvoiceReviewDraft | null>(null);
  const [invoiceReviewLoading, setInvoiceReviewLoading] = useState(false);
  const [successMessage, setSuccessMessage] = useState("");
  const [documentFile, setDocumentFile] = useState<File | null>(null);
  const [documentCategory, setDocumentCategory] = useState("other");
  const [documentLoading, setDocumentLoading] = useState(false);
  const [documentInputKey, setDocumentInputKey] = useState(0);
  const [pendingDocumentUpload, setPendingDocumentUpload] = useState<PendingDocumentUpload | null>(null);
  const [journalCsvDrafts, setJournalCsvDrafts] = useState<ImportedJournalDraft[]>([]);
  const [journalCsvName, setJournalCsvName] = useState("");
  const [journalCsvPeriodId, setJournalCsvPeriodId] = useState("");
  const [journalCsvInputKey, setJournalCsvInputKey] = useState(0);
  const [journalCsvLoading, setJournalCsvLoading] = useState(false);
  const [periodName, setPeriodName] = useState("");
  const [periodStart, setPeriodStart] = useState("");
  const [periodEnd, setPeriodEnd] = useState("");
  const [selectedPeriod, setSelectedPeriod] = useState("");
  const [reopenPeriodId, setReopenPeriodId] = useState("");
  const [reopenReason, setReopenReason] = useState("");
  const [entryDate, setEntryDate] = useState("");
  const [entryDescription, setEntryDescription] = useState("");
  const [journalLines, setJournalLines] = useState<JournalLineDraft[]>([
    { accountId: "", debit: "0", credit: "0" },
    { accountId: "", debit: "0", credit: "0" },
  ]);
  const [lastDraft, setLastDraft] = useState("");
  const [reverseEntryId, setReverseEntryId] = useState("");
  const [reversalDate, setReversalDate] = useState("");
  const [reversalDescription, setReversalDescription] = useState("");
  const [incomeStart, setIncomeStart] = useState("");
  const [incomeEnd, setIncomeEnd] = useState("");
  const [balanceDate, setBalanceDate] = useState("");
  const [incomeReport, setIncomeReport] = useState<IncomeStatementReport | null>(null);
  const [balanceReport, setBalanceReport] = useState<BalanceSheetReport | null>(null);
  const [accountCode, setAccountCode] = useState("");
  const [accountName, setAccountName] = useState("");
  const [accountType, setAccountType] = useState("asset");
  const [parentAccountId, setParentAccountId] = useState("");
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  const [creating, setCreating] = useState(false);
  const [orgName, setOrgName] = useState("");
  const [companyName, setCompanyName] = useState("");
  const [members, setMembers] = useState<{ user_id: string; role: string; created_at: string }[]>([]);
  const [membersLoading, setMembersLoading] = useState(false);
  const [membersError, setMembersError] = useState("");
  const [invitations, setInvitations] = useState<OrganizationInvitation[]>([]);
  const [invitationEmail, setInvitationEmail] = useState("");
  const [invitationRole, setInvitationRole] = useState("accountant");
  const [invitationLoading, setInvitationLoading] = useState(false);
  const [invitationError, setInvitationError] = useState("");
  const [invitationSuccess, setInvitationSuccess] = useState("");
  const [auditEvents, setAuditEvents] = useState<AuditEvent[]>([]);
  const [auditLoading, setAuditLoading] = useState(false);
  const [auditOffset, setAuditOffset] = useState(0);
  const [auditHasMore, setAuditHasMore] = useState(false);
  const [auditScanStart, setAuditScanStart] = useState("");
  const [auditScanEnd, setAuditScanEnd] = useState("");
  const [auditFindings, setAuditFindings] = useState<AuditFinding[]>([]);
  const [auditScanLoading, setAuditScanLoading] = useState(false);
  const [auditScanLimitReached, setAuditScanLimitReached] = useState(false);
  const [auditScanCompleted, setAuditScanCompleted] = useState(false);
  const [aiProposalEnabled, setAiProposalEnabled] = useState(false);
  const [aiSourceText, setAiSourceText] = useState("");
  const [aiProposal, setAiProposal] = useState<AIJournalProposal | null>(null);
  const [aiProposalLoading, setAiProposalLoading] = useState(false);
  const [aiFinancialStart, setAiFinancialStart] = useState("");
  const [aiFinancialEnd, setAiFinancialEnd] = useState("");
  const [aiFinancialQuestion, setAiFinancialQuestion] = useState("");
  const [aiFinancialAnalysis, setAiFinancialAnalysis] = useState<AIFinancialAnalysis | null>(null);
  const [aiFinancialLoading, setAiFinancialLoading] = useState(false);

  async function api(path: string, token: string, init?: RequestInit) {
    const base = process.env.NEXT_PUBLIC_API_BASE_URL;
    if (!base) throw new Error(tr("رابط API غير مضبوط في إعدادات الواجهة."));
    const headers = new Headers(init?.headers);
    headers.set("Content-Type", "application/json");
    headers.set("Authorization", "Bearer " + token);
    const response = await fetch(base.replace(/\/$/, "") + path, { ...init, headers, cache: "no-store" });
    const body = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(body.detail || tr("تعذر الاتصال بالخدمة."));
    return body;
  }

  function statementAccountLabel(account: StatementAccount): string {
    if (account.account_code === "CURRENT_EARNINGS") return tr("أرباح السنة المالية الحالية");
    if (account.account_code === "PRIOR_PERIOD_EARNINGS") return tr("أرباح فترات سابقة غير مقفلة");
    return account.account_name;
  }

  function exportCsv(filename: string, headers: string[], rows: (string | number | null | undefined)[][]) {
    downloadCsv(filename, headers, rows);
  }

  async function loadCompanyData(companyId: string, token: string) {
    const [accountResult, balanceResult, periodResult, journalResult, ledgerResult, documentResult] = await Promise.all([
      api("/v1/companies/" + companyId + "/accounts", token),
      api("/v1/companies/" + companyId + "/trial-balance", token),
      api("/v1/companies/" + companyId + "/accounting-periods", token),
      api("/v1/companies/" + companyId + "/journal-entries", token),
      api("/v1/companies/" + companyId + "/general-ledger?limit=100&offset=0", token),
      api("/v1/companies/" + companyId + "/source-documents?limit=100", token),
    ]);
    const accountRows = (accountResult.accounts || []) as Account[];
    const periodRows = (periodResult.accounting_periods || []) as Period[];
    setAccounts(accountRows);
    setTrialBalance(balanceResult.trial_balance || []);
    const ledgerRows = (ledgerResult.general_ledger || []) as GeneralLedgerRow[];
    setGeneralLedger(ledgerRows);
    setLedgerAccountId("");
    setLedgerOffset(ledgerRows.length);
    setLedgerHasMore(ledgerRows.length === 100);
    setPeriods(periodRows);
    setJournalEntries(journalResult.journal_entries || []);
    setDocuments((documentResult.source_documents || []) as SourceDocument[]);
    setSelectedPeriod(periodRows.find(p => p.status === "open")?.id || "");
    setJournalLines([
      { accountId: accountRows[0]?.id || "", debit: "0", credit: "0" },
      { accountId: accountRows[1]?.id || accountRows[0]?.id || "", debit: "0", credit: "0" },
    ]);
  }

  async function filterGeneralLedger(accountId: string) {
    if (!selectedCompany) return;
    setLedgerLoading(true); setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      const query = new URLSearchParams({ limit: "100", offset: "0" });
      if (accountId) query.set("account_id", accountId);
      const result = await api("/v1/companies/" + selectedCompany + "/general-ledger?" + query.toString(), data.session.access_token);
      const rows = (result.general_ledger || []) as GeneralLedgerRow[];
      setLedgerAccountId(accountId); setGeneralLedger(rows); setLedgerOffset(rows.length); setLedgerHasMore(rows.length === 100);
    } catch (e) { setError(e instanceof Error ? e.message : tr("تعذر تحميل دفتر الأستاذ.")); }
    finally { setLedgerLoading(false); }
  }

  async function loadMoreGeneralLedger() {
    if (!selectedCompany || !ledgerHasMore || ledgerLoading) return;
    setLedgerLoading(true); setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      const query = new URLSearchParams({ limit: "100", offset: String(ledgerOffset) });
      if (ledgerAccountId) query.set("account_id", ledgerAccountId);
      const result = await api("/v1/companies/" + selectedCompany + "/general-ledger?" + query.toString(), data.session.access_token);
      const rows = (result.general_ledger || []) as GeneralLedgerRow[];
      setGeneralLedger(current => [...current, ...rows]); setLedgerOffset(current => current + rows.length); setLedgerHasMore(rows.length === 100);
    } catch (e) { setError(e instanceof Error ? e.message : tr("تعذر تحميل المزيد من دفتر الأستاذ.")); }
    finally { setLedgerLoading(false); }
  }

  function documentMediaType(file: File): string | null {
    const allowed = ["application/pdf", "image/jpeg", "image/png"];
    if (allowed.includes(file.type)) return file.type;
    const extension = file.name.toLowerCase().split(".").pop();
    if (extension === "pdf") return "application/pdf";
    if (extension === "jpg" || extension === "jpeg") return "image/jpeg";
    if (extension === "png") return "image/png";
    return null;
  }

  async function uploadSourceDocument(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selectedCompany || (!documentFile && !pendingDocumentUpload?.uploaded)) return;
    if (documentFile && (documentFile.size < 1 || documentFile.size > 15 * 1024 * 1024)) {
      setError(tr("حجم الملف يجب أن يكون أكبر من صفر ولا يتجاوز 15 ميجابايت."));
      return;
    }
    const mediaType = documentFile ? documentMediaType(documentFile) : pendingDocumentUpload?.mediaType ?? null;
    if (!mediaType) {
      setError(tr("نوع الملف غير مدعوم. استخدم PDF أو JPG أو PNG."));
      return;
    }

    setDocumentLoading(true); setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      let intent = pendingDocumentUpload;
      if (!intent) {
        const metadata = await api("/v1/source-documents/metadata", data.session.access_token, {
          method: "POST",
          body: JSON.stringify({
            company_id: selectedCompany,
            original_filename: documentFile!.name,
            declared_media_type: mediaType,
            byte_size: documentFile!.size,
            category: documentCategory,
          }),
        });
        intent = {
          documentId: metadata.document.id,
          bucket: metadata.storage_bucket,
          path: metadata.storage_path,
          mediaType,
          fileName: documentFile!.name,
          byteSize: documentFile!.size,
          lastModified: documentFile!.lastModified,
          uploaded: false,
        };
        setPendingDocumentUpload(intent);
      }

      if (!intent.uploaded) {
        if (!documentFile) throw new Error(tr("أعد اختيار الملف لإكمال الرفع."));
        const { error: storageError } = await createClient().storage
          .from(intent.bucket)
          .upload(intent.path, documentFile, {
            cacheControl: "3600",
            contentType: intent.mediaType,
            upsert: false,
          });
        if (storageError) {
          const alreadyExists = storageError.statusCode === "409" ||
            storageError.message.toLowerCase().includes("already exists");
          if (!alreadyExists) throw new Error(tr("تعذر رفع الملف إلى التخزين الآمن: ") + storageError.message);
        }
        intent = { ...intent, uploaded: true };
        setPendingDocumentUpload(intent);
      }

      const { data: verification, error: verificationError } = await createClient().functions
        .invoke("verify-source-document", { body: { document_id: intent.documentId } });
      if (verificationError) {
        const status = (verificationError as unknown as { context?: { status?: number } }).context?.status;
        if (status === 422) {
          setPendingDocumentUpload(null);
          setDocumentFile(null);
          setDocumentInputKey(value => value + 1);
          await loadCompanyData(selectedCompany, data.session.access_token);
          throw new Error(tr("الملف غير صالح وتم رفضه. جرّب ملف PDF أو JPG أو PNG سليم."));
        }
        throw new Error(tr("تم رفع الملف، لكن التحقق لم يكتمل. اضغط إعادة المحاولة لإكمال التحقق."));
      }
      if (verification?.status !== "uploaded") {
        throw new Error(tr("لم يكتمل التحقق من الملف. راجع حالة المستند وحاول مرة أخرى."));
      }

      setPendingDocumentUpload(null);
      setDocumentFile(null);
      setDocumentInputKey(value => value + 1);
      await loadCompanyData(selectedCompany, data.session.access_token);
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر رفع المستند والتحقق منه."));
    } finally { setDocumentLoading(false); }
  }

  async function runInvoiceExtraction(documentId: string) {
    setInvoiceExtractionLoading(documentId); setError("");
    try {
      const { data, error: extractionError } = await createClient().functions
        .invoke("extract-invoice-document", { body: { document_id: documentId } });
      if (extractionError) {
        let message = typeof data?.error === "string" ? data.error : extractionError.message;
        const response = (extractionError as { context?: Response }).context;
        if (response) {
          try {
            const body = await response.clone().json();
            if (typeof body?.error === "string") message = body.error;
          } catch { /* Keep the SDK error when the response is not JSON. */ }
        }
        throw new Error(message || tr("تعذر تشغيل استخراج الفاتورة."));
      }
      if (data?.human_review_required !== true || !data?.extraction) {
        throw new Error(tr("لم يتم تأكيد حفظ نتيجة الاستخراج للمراجعة."));
      }
      setInvoiceExtractions(current => ({
        ...current,
        [documentId]: [data.extraction as InvoiceExtractionRecord, ...(current[documentId] || [])],
      }));
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر تشغيل استخراج الفاتورة."));
    } finally {
      setInvoiceExtractionLoading("");
    }
  }

  async function loadInvoiceExtractions(documentId: string) {
    setInvoiceExtractionLoading(documentId); setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      const result = await api(
        "/v1/source-documents/" + documentId + "/invoice-extractions",
        data.session.access_token,
      );
      setInvoiceExtractions(current => ({
        ...current,
        [documentId]: (result.invoice_extractions || []) as InvoiceExtractionRecord[],
      }));
      const groupedReviews: Record<string, InvoiceReviewRecord[]> = {};
      for (const review of (result.invoice_reviews || []) as InvoiceReviewRecord[]) {
        groupedReviews[review.extraction_id] = [...(groupedReviews[review.extraction_id] || []), review];
      }
      setInvoiceReviews(current => {
        const next = { ...current };
        for (const extraction of (result.invoice_extractions || []) as InvoiceExtractionRecord[]) {
          next[extraction.id] = groupedReviews[extraction.id] || [];
        }
        return next;
      });
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر تحميل نتائج استخراج الفاتورة."));
    } finally {
      setInvoiceExtractionLoading("");
    }
  }

  function getInvoiceCorrectionFields(extraction: InvoiceExtractionRecord, draft: InvoiceReviewDraft): string[] {
    const original = extraction.extraction_payload;
    return [
      ...(draft.supplier_name.trim() !== (original.supplier_name || "") ? ["supplier_name"] : []),
      ...(draft.invoice_number.trim() !== (original.invoice_number || "") ? ["invoice_number"] : []),
      ...(draft.issue_date !== (original.issue_date || "") ? ["issue_date"] : []),
      ...(draft.due_date !== (original.due_date || "") ? ["due_date"] : []),
      ...(draft.grand_total.trim() !== String(original.grand_total ?? "") ? ["grand_total"] : []),
      ...(draft.currency.trim().toUpperCase() !== (original.currency || "") ? ["currency"] : []),
      ...(draft.tax_total.trim() !== String(original.tax_total ?? "") ? ["tax_total"] : []),
    ];
  }

  function startInvoiceReview(extraction: InvoiceExtractionRecord) {
    const payload = extraction.extraction_payload;
    setReviewingExtraction(extraction);
    setInvoiceReviewDraft({
      outcome: "accepted",
      supplier_name: payload.supplier_name || "",
      invoice_number: payload.invoice_number || "",
      issue_date: payload.issue_date || "",
      due_date: payload.due_date || "",
      grand_total: payload.grand_total === null || payload.grand_total === undefined ? "" : String(payload.grand_total),
      currency: payload.currency || "",
      tax_total: payload.tax_total === null || payload.tax_total === undefined ? "" : String(payload.tax_total),
      reviewer_notes: "",
    });
  }

  async function submitInvoiceReview() {
    if (!reviewingExtraction || !invoiceReviewDraft) return;
    setInvoiceReviewLoading(true); setError(""); setSuccessMessage("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      const original = reviewingExtraction.extraction_payload;
      let reviewedPayload: Record<string, unknown> = { ...original };
      if (invoiceReviewDraft.outcome === "corrected") {
        const correctedFields = getInvoiceCorrectionFields(reviewingExtraction, invoiceReviewDraft);
        if (correctedFields.length === 0) {
          throw new Error(tr("لم يتم تعديل أي حقل. اختر المطابقة أو أدخل تصحيحاً فعلياً."));
        }
        const correctedValues: Record<string, unknown> = {
          supplier_name: invoiceReviewDraft.supplier_name.trim() || null,
          invoice_number: invoiceReviewDraft.invoice_number.trim() || null,
          issue_date: invoiceReviewDraft.issue_date || null,
          due_date: invoiceReviewDraft.due_date || null,
          grand_total: invoiceReviewDraft.grand_total.trim() || null,
          currency: invoiceReviewDraft.currency.trim().toUpperCase() || null,
          tax_total: invoiceReviewDraft.tax_total.trim() || null,
        };
        for (const field of correctedFields) reviewedPayload[field] = correctedValues[field];
        reviewedPayload.review_metadata = { method: "human_correction", corrected_fields: correctedFields };
      }
      const result = await api(
        "/v1/source-documents/" + reviewingExtraction.source_document_id +
          "/invoice-extractions/" + reviewingExtraction.id + "/reviews",
        data.session.access_token,
        {
          method: "POST",
          body: JSON.stringify({
            outcome: invoiceReviewDraft.outcome,
            reviewed_payload: reviewedPayload,
            reviewer_notes: invoiceReviewDraft.reviewer_notes.trim() || null,
          }),
        },
      );
      if (!result?.review?.id || result.journal_posted !== false) {
        throw new Error(tr("لم يتم تأكيد حفظ قرار المراجعة."));
      }
      const savedReview = result.review as InvoiceReviewRecord;
      setInvoiceReviews(current => ({
        ...current,
        [reviewingExtraction.id]: [savedReview, ...(current[reviewingExtraction.id] || [])],
      }));
      setReviewingExtraction(null);
      setInvoiceReviewDraft(null);
      setSuccessMessage(tr("تم حفظ قرار مراجعة الفاتورة في سجل التدقيق. لم يتم إنشاء أو ترحيل أي قيد."));
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر حفظ مراجعة الفاتورة."));
    } finally {
      setInvoiceReviewLoading(false);
    }
  }

  async function downloadSourceDocument(sourceDocument: SourceDocument) {
    setDocumentLoading(true); setError("");
    try {
      const { data, error: downloadError } = await createClient().functions
        .invoke("download-source-document", { body: { document_id: sourceDocument.id } });
      if (downloadError || typeof data?.signed_url !== "string") {
        throw new Error(tr("تعذر إنشاء رابط تنزيل آمن. تأكد من صلاحيتك وحالة التحقق."));
      }
      const link = window.document.createElement("a");
      link.href = data.signed_url;
      link.target = "_blank";
      link.rel = "noopener noreferrer";
      window.document.body.appendChild(link);
      link.click();
      link.remove();
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر تنزيل المستند."));
    } finally { setDocumentLoading(false); }
  }

  async function retryDocumentVerification(documentId: string) {
    setDocumentLoading(true); setError("");
    try {
      const { data, error: verificationError } = await createClient().functions
        .invoke("verify-source-document", { body: { document_id: documentId } });
      if (verificationError) {
        const status = (verificationError as unknown as { context?: { status?: number } }).context?.status;
        if (status === 422) {
          const { data: session } = await createClient().auth.getSession();
          if (session.session) await loadCompanyData(selectedCompany, session.session.access_token);
          throw new Error(tr("الملف غير صالح وتم رفضه."));
        }
        throw new Error(tr("لم يكتمل التحقق. إذا لم يكن الملف قد رُفع بعد، أعد اختياره من نموذج الرفع."));
      }
      if (data?.status !== "uploaded") throw new Error(tr("لم يتم اعتماد حالة المستند بعد."));
      const { data: session } = await createClient().auth.getSession();
      if (session.session) await loadCompanyData(selectedCompany, session.session.access_token);
    } catch (e) { setError(e instanceof Error ? e.message : tr("تعذر إعادة التحقق من المستند.")); }
    finally { setDocumentLoading(false); }
  }

  async function loadAuditEvents(orgId: string, token: string) {
    setAuditLoading(true);
    try {
      const result = await api("/v1/organizations/" + orgId + "/audit-events?limit=50&offset=0", token);
      const rows = (result.audit_events || []) as AuditEvent[];
      setAuditEvents(rows);
      setAuditOffset(rows.length);
      setAuditHasMore(rows.length === 50);
    } catch (e) {
      setAuditEvents([]);
      setError(e instanceof Error ? e.message : tr("تعذر تحميل سجل التدقيق."));
    } finally { setAuditLoading(false); }
  }

  async function loadMoreAuditEvents() {
    if (!selectedOrg || !auditHasMore || auditLoading) return;
    setAuditLoading(true);
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      const result = await api("/v1/organizations/" + selectedOrg + "/audit-events?limit=50&offset=" + auditOffset, data.session.access_token);
      const rows = (result.audit_events || []) as AuditEvent[];
      setAuditEvents(current => [...current, ...rows]);
      setAuditOffset(current => current + rows.length);
      setAuditHasMore(rows.length === 50);
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر تحميل المزيد من سجل التدقيق."));
    } finally { setAuditLoading(false); }
  }

  async function loadMembers(orgId: string, token: string) {
    setMembersLoading(true); setMembersError("");
    try {
      const result = await api("/v1/organizations/" + orgId + "/members", token);
      setMembers((result.members || []) as { user_id: string; role: string; created_at: string }[]);
    } catch (e) {
      setMembers([]);
      setMembersError(e instanceof Error ? e.message : tr("لا يمكن عرض أعضاء المؤسسة. يلزم أن تكون مالكاً أو مسؤولاً."));
    } finally { setMembersLoading(false); }
  }

  async function loadInvitations(orgId: string) {
    setInvitationError("");
    const { data, error } = await createClient().rpc("list_organization_invitations", { p_organization_id: orgId });
    if (error) {
      setInvitations([]);
      setInvitationError(tr("تعذر تحميل الدعوات. تحقق من صلاحية إدارة المؤسسة."));
      return;
    }
    setInvitations((data || []) as OrganizationInvitation[]);
  }

  async function sendOrganizationInvitation(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selectedOrg || !canManageOrganization) return;
    setInvitationLoading(true); setInvitationError(""); setInvitationSuccess("");
    try {
      const { data, error } = await createClient().functions.invoke("invite-organization-member", {
        body: { organization_id: selectedOrg, email: invitationEmail.trim(), role: invitationRole },
      });
      if (error) throw new Error(tr("تعذر إرسال الدعوة. تحقق من إعداد خدمة البريد ورابط قبول الدعوة."));
      if (!data?.invitation?.id) throw new Error(data?.error || tr("لم يتم تأكيد إرسال الدعوة."));
      setInvitationEmail("");
      setInvitationSuccess(tr("تم إرسال الدعوة إلى ") + data.invitation.email + tr(". صلاحيتها 7 أيام."));
      const { data: sessionData } = await createClient().auth.getSession();
      await Promise.all([loadInvitations(selectedOrg), sessionData.session ? loadAuditEvents(selectedOrg, sessionData.session.access_token) : Promise.resolve()]);
    } catch (e) {
      setInvitationError(e instanceof Error ? e.message : tr("تعذر إرسال الدعوة."));
    } finally { setInvitationLoading(false); }
  }

  async function revokeOrganizationInvitation(invitationId: string) {
    if (!selectedOrg || !window.confirm(tr("هل تريد إلغاء هذه الدعوة؟"))) return;
    setInvitationLoading(true); setInvitationError(""); setInvitationSuccess("");
    try {
      const { data, error } = await createClient().rpc("revoke_organization_invitation", { p_invitation_id: invitationId });
      if (error || !Array.isArray(data) || data.length !== 1 || data[0]?.revoked !== true) {
        throw new Error(tr("تعذر إلغاء الدعوة. ربما تم قبولها أو إلغاؤها بالفعل."));
      }
      const { data: sessionData } = await createClient().auth.getSession();
      await Promise.all([loadInvitations(selectedOrg), sessionData.session ? loadAuditEvents(selectedOrg, sessionData.session.access_token) : Promise.resolve()]);
      setInvitationSuccess(tr("تم إلغاء الدعوة."));
    } catch (e) {
      setInvitationError(e instanceof Error ? e.message : tr("تعذر إلغاء الدعوة."));
    } finally { setInvitationLoading(false); }
  }

  async function loadCompanies(orgId: string, token: string) {
    const result = await api("/v1/organizations/" + orgId + "/companies", token);
    const rows = (result.companies || []) as Company[];
    setCompanies(rows);
    const active = rows.some(c => c.id === selectedCompany) ? selectedCompany : rows[0]?.id || "";
    setSelectedCompany(active);
    selectedCompanyRef.current = active;
    if (active) await loadCompanyData(active, token);
    else { setAccounts([]); setTrialBalance([]); setGeneralLedger([]); setDocuments([]); }
  }

  async function load() {
    setLoading(true); setError("");
    try {
      const supabase = createClient();
      const { data, error: sessionError } = await supabase.auth.getSession();
      if (sessionError || !data.session) throw new Error(tr("انتهت الجلسة. سجّل الدخول مرة أخرى."));
      setCurrentUserId(data.session.user.id);
      const result = await api("/v1/organizations", data.session.access_token);
      try {
        const aiStatus = await api("/v1/ai/status", data.session.access_token);
        setAiProposalEnabled(Boolean(aiStatus.journal_proposal_enabled));
      } catch {
        setAiProposalEnabled(false);
      }
      const orgs = (result.organizations || []) as Organization[];
      setOrganizations(orgs);
      const active = orgs.find(o => o.organization_id === selectedOrg)?.organization_id || orgs[0]?.organization_id || "";
      setSelectedOrg(active);
      if (active) {
        const activeRole = orgs.find(o => o.organization_id === active)?.role || "";
        await Promise.all([
          loadCompanies(active, data.session.access_token),
          loadMembers(active, data.session.access_token),
          loadAuditEvents(active, data.session.access_token),
          ["owner", "admin"].includes(activeRole) ? loadInvitations(active) : Promise.resolve().then(() => setInvitations([])),
        ]);
      } else {
        setCompanies([]); setMembers([]); setInvitations([]); setAuditEvents([]); setAuditOffset(0); setAuditHasMore(false);
      }
    } catch (e) { setError(e instanceof Error ? e.message : tr("حدث خطأ غير متوقع.")); }
    finally { setLoading(false); }
  }

  useEffect(() => { void load(); }, []);

  async function selectOrganization(orgId: string) {
    setSelectedOrg(orgId); setSelectedCompany(""); selectedCompanyRef.current = ""; setCompanies([]); setInvitations([]); setInvitationError(""); setInvitationSuccess(""); setAuditEvents([]); setAuditOffset(0); setAuditHasMore(false); setAiSourceText(""); setAiProposal(null); setAiFinancialAnalysis(null); setAiFinancialQuestion(""); setAiFinancialStart(""); setAiFinancialEnd(""); setAiProposalLoading(false); setAiFinancialLoading(false); setAuditFindings([]); setAuditScanLoading(false); setAuditScanCompleted(false); setAuditScanLimitReached(false); setAuditScanStart(""); setAuditScanEnd(""); setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      const role = organizations.find(o => o.organization_id === orgId)?.role || "";
      await Promise.all([
        loadCompanies(orgId, data.session.access_token),
        loadMembers(orgId, data.session.access_token),
        loadAuditEvents(orgId, data.session.access_token),
        ["owner", "admin"].includes(role) ? loadInvitations(orgId) : Promise.resolve(),
      ]);
    } catch (e) { setError(e instanceof Error ? e.message : tr("تعذر تحميل الشركات.")); }
  }

  async function changeMemberRole(targetUserId: string, role: string) {
    if (!selectedOrg) return;
    setCreating(true); setMembersError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      await api("/v1/organizations/" + selectedOrg + "/members/" + targetUserId + "/role", data.session.access_token, {
        method: "PATCH", body: JSON.stringify({ role }),
      });
      await Promise.all([loadMembers(selectedOrg, data.session.access_token), loadAuditEvents(selectedOrg, data.session.access_token)]);
    } catch (e) { setMembersError(e instanceof Error ? e.message : tr("تعذر تحديث صلاحية العضو.")); }
    finally { setCreating(false); }
  }

  async function removeMember(targetUserId: string) {
    if (!selectedOrg || !window.confirm(tr("هل تريد إزالة هذا العضو من المؤسسة؟"))) return;
    setCreating(true); setMembersError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      await api("/v1/organizations/" + selectedOrg + "/members/" + targetUserId, data.session.access_token, { method: "DELETE" });
      await Promise.all([loadMembers(selectedOrg, data.session.access_token), loadAuditEvents(selectedOrg, data.session.access_token)]);
    } catch (e) { setMembersError(e instanceof Error ? e.message : tr("تعذر إزالة العضو.")); }
    finally { setCreating(false); }
  }

  async function createOrganization(event: FormEvent<HTMLFormElement>) {
    event.preventDefault(); setCreating(true); setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      await api("/v1/organizations", data.session.access_token, { method: "POST", body: JSON.stringify({ name: orgName, default_locale: "ar-EG" }) });
      setOrgName(""); await load();
    } catch (e) { setError(e instanceof Error ? e.message : tr("تعذر إنشاء المؤسسة.")); }
    finally { setCreating(false); }
  }

  async function createCompany(event: FormEvent<HTMLFormElement>) {
    event.preventDefault(); if (!selectedOrg) return; setCreating(true); setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      await api("/v1/organizations/" + selectedOrg + "/companies", data.session.access_token, {
        method: "POST", body: JSON.stringify({ legal_name: companyName, country_code: "EG", base_currency: "EGP", fiscal_year_start_month: 1 }),
      });
      setCompanyName(""); await load();
    } catch (e) { setError(e instanceof Error ? e.message : tr("تعذر إنشاء الشركة.")); }
    finally { setCreating(false); }
  }

  async function selectCompany(companyId: string) {
    selectedCompanyRef.current = companyId; setSelectedCompany(companyId); setReviewingExtraction(null); setInvoiceReviewDraft(null); setSuccessMessage(""); setAiSourceText(""); setAiProposal(null); setAiFinancialAnalysis(null); setAiFinancialQuestion(""); setAiFinancialStart(""); setAiFinancialEnd(""); setAiProposalLoading(false); setAiFinancialLoading(false); setAuditFindings([]); setAuditScanLoading(false); setAuditScanCompleted(false); setAuditScanLimitReached(false); setAuditScanStart(""); setAuditScanEnd(""); setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      await loadCompanyData(companyId, data.session.access_token);
    } catch (e) { setError(e instanceof Error ? e.message : tr("تعذر تحميل بيانات الشركة.")); }
  }

  function aiMetricLabel(key: string): string {
    const labels: Record<string, string> = {
      total_revenue: tr("إجمالي الإيرادات"),
      total_expenses: tr("إجمالي المصروفات"),
      net_income: tr("صافي الربح أو الخسارة"),
      total_assets: tr("إجمالي الأصول"),
      total_liabilities: tr("إجمالي الالتزامات"),
      total_equity: tr("إجمالي حقوق الملكية"),
      balance_difference: tr("فرق توازن الميزانية"),
      profit_margin_percent: tr("هامش صافي الربح %"),
      liabilities_to_equity: tr("الالتزامات إلى حقوق الملكية"),
    };
    return labels[key] || key;
  }

  async function runAuditScan(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selectedCompany || !auditScanStart || !auditScanEnd || auditScanEnd < auditScanStart) return;
    const requestCompanyId = selectedCompany;
    setAuditScanLoading(true);
    setAuditFindings([]);
    setAuditScanLimitReached(false);
    setAuditScanCompleted(false);
    setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      const query = new URLSearchParams({
        start_date: auditScanStart,
        end_date: auditScanEnd,
        scan_limit: "2000",
      });
      const result = await api("/v1/companies/" + requestCompanyId + "/controls/anomalies?" + query.toString(), data.session.access_token);
      if (selectedCompanyRef.current === requestCompanyId) {
        setAuditFindings((result.findings || []) as AuditFinding[]);
        setAuditScanLimitReached(Boolean(result.scan_limit_reached));
        setAuditScanCompleted(true);
      }
    } catch (e) {
      if (selectedCompanyRef.current === requestCompanyId) setError(e instanceof Error ? e.message : tr("تعذر فحص القيود."));
    } finally {
      if (selectedCompanyRef.current === requestCompanyId) setAuditScanLoading(false);
    }
  }

  async function requestFinancialAnalysis(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selectedCompany) return;
    const requestCompanyId = selectedCompany;
    setAiFinancialLoading(true);
    setError("");
    setAiFinancialAnalysis(null);
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      const result = await api("/v1/companies/" + requestCompanyId + "/ai/financial-analysis", data.session.access_token, {
        method: "POST",
        body: JSON.stringify({
          start_date: aiFinancialStart,
          end_date: aiFinancialEnd,
          question: aiFinancialQuestion,
          locale: "ar-EG",
        }),
      });
      if (selectedCompanyRef.current === requestCompanyId) setAiFinancialAnalysis(result as AIFinancialAnalysis);
    } catch (e) {
      if (selectedCompanyRef.current === requestCompanyId) setError(e instanceof Error ? e.message : tr("تعذر تحليل الأداء المالي."));
    } finally {
      if (selectedCompanyRef.current === requestCompanyId) setAiFinancialLoading(false);
    }
  }

  async function requestAIJournalProposal(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selectedCompany || aiSourceText.trim().length < 20) return;
    const requestCompanyId = selectedCompany;
    setAiProposalLoading(true); setAiProposal(null); setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      const result = await api("/v1/companies/" + requestCompanyId + "/ai/journal-proposal", data.session.access_token, {
        method: "POST",
        body: JSON.stringify({
          source_text: aiSourceText,
          locale: organizations.find(org => org.organization_id === selectedOrg)?.organizations?.default_locale || "ar-EG",
        }),
      });
      if (selectedCompanyRef.current === requestCompanyId) setAiProposal(result as AIJournalProposal);
    } catch (e) {
      if (selectedCompanyRef.current === requestCompanyId) setError(e instanceof Error ? e.message : tr("تعذر إعداد اقتراح القيد."));
    } finally { if (selectedCompanyRef.current === requestCompanyId) setAiProposalLoading(false); }
  }

  async function requestInvoiceJournalProposal(extraction: InvoiceExtractionRecord, reviewedPayload: InvoiceExtractionRecord["extraction_payload"]) {
    if (!selectedCompany) return;
    const latestReview = invoiceReviews[extraction.id]?.[0];
    if (!latestReview || (latestReview.outcome !== "accepted" && latestReview.outcome !== "corrected")) {
      setError(tr("يجب مراجعة بيانات الفاتورة واعتمادها أو تصحيحها قبل اقتراح القيد."));
      return;
    }
    setAiProposalLoading(true); setAiProposal(null); setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      const accountingPayload = Object.fromEntries(
        Object.entries(reviewedPayload).filter(([key]) => key !== "review_metadata"),
      );
      const sourceText = JSON.stringify(accountingPayload);
      if (sourceText.length < 20 || sourceText.length > 8000) {
        throw new Error(tr("بيانات الاستخراج خارج النطاق المسموح لإنشاء اقتراح قيد."));
      }
      const result = await api("/v1/companies/" + selectedCompany + "/ai/journal-proposal", data.session.access_token, {
        method: "POST",
        body: JSON.stringify({
          source_text: sourceText,
          locale: organizations.find(org => org.organization_id === selectedOrg)?.organizations?.default_locale || "ar-EG",
        }),
      });
      setAiProposal(result as AIJournalProposal);
      document.getElementById("ai-assistant")?.scrollIntoView({ behavior: "smooth", block: "start" });
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر إعداد اقتراح القيد من الفاتورة."));
    } finally {
      setAiProposalLoading(false);
    }
  }

  async function createAccount(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selectedOrg || !selectedCompany) return;
    setCreating(true); setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      await api("/v1/organizations/" + selectedOrg + "/companies/" + selectedCompany + "/accounts", data.session.access_token, {
        method: "POST", body: JSON.stringify({ code: accountCode, name: accountName, account_type: accountType, parent_account_id: parentAccountId || null }),
      });
      setAccountCode(""); setAccountName(""); setParentAccountId("");
      await loadCompanyData(selectedCompany, data.session.access_token);
    } catch (e) { setError(e instanceof Error ? e.message : tr("تعذر إنشاء الحساب.")); }
    finally { setCreating(false); }
  }

  async function journalAction(entryId: string, action: "approve" | "post") {
    setCreating(true); setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      await api("/v1/companies/" + selectedCompany + "/journal-entries/" + entryId + "/" + action, data.session.access_token, { method: "POST" });
      await loadCompanyData(selectedCompany, data.session.access_token);
    } catch (e) { setError(e instanceof Error ? e.message : tr("تعذر تنفيذ الإجراء على القيد.")); }
    finally { setCreating(false); }
  }

  async function createReversal(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selectedCompany || !selectedPeriod || !reverseEntryId) return;
    setCreating(true); setError(""); setLastDraft("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      const result = await api("/v1/companies/" + selectedCompany + "/journal-entries/" + reverseEntryId + "/reverse", data.session.access_token, {
        method: "POST",
        body: JSON.stringify({ period_id: selectedPeriod, reversal_date: reversalDate, description: reversalDescription || null }),
      });
      setLastDraft(tr("تم إنشاء مسودة القيد العكسي: ") + (result.journal_entry.entry_number || result.journal_entry.id || tr("تم الحفظ")));
      setReverseEntryId(""); setReversalDescription("");
      await loadCompanyData(selectedCompany, data.session.access_token);
    } catch (e) { setError(e instanceof Error ? e.message : tr("تعذر إنشاء القيد العكسي.")); }
    finally { setCreating(false); }
  }

  async function closePeriod(periodId: string) {
    setCreating(true); setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      await api("/v1/companies/" + selectedCompany + "/accounting-periods/" + periodId + "/close", data.session.access_token, { method: "POST" });
      await loadCompanyData(selectedCompany, data.session.access_token);
    } catch (e) { setError(e instanceof Error ? e.message : tr("تعذر إقفال الفترة.")); }
    finally { setCreating(false); }
  }

  async function reopenPeriod(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!reopenPeriodId) return;
    setCreating(true); setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      await api("/v1/companies/" + selectedCompany + "/accounting-periods/" + reopenPeriodId + "/reopen", data.session.access_token, {
        method: "POST", body: JSON.stringify({ reason: reopenReason }),
      });
      setReopenPeriodId(""); setReopenReason("");
      await loadCompanyData(selectedCompany, data.session.access_token);
    } catch (e) { setError(e instanceof Error ? e.message : tr("تعذر إعادة فتح الفترة.")); }
    finally { setCreating(false); }
  }

  async function createPeriod(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selectedOrg || !selectedCompany) return;
    setCreating(true); setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      await api("/v1/organizations/" + selectedOrg + "/companies/" + selectedCompany + "/accounting-periods", data.session.access_token, {
        method: "POST", body: JSON.stringify({ name: periodName, starts_on: periodStart, ends_on: periodEnd }),
      });
      setPeriodName(""); setPeriodStart(""); setPeriodEnd("");
      await loadCompanyData(selectedCompany, data.session.access_token);
    } catch (e) { setError(e instanceof Error ? e.message : tr("تعذر إنشاء الفترة المالية.")); }
    finally { setCreating(false); }
  }

  async function createDraft(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selectedOrg || !selectedCompany || !selectedPeriod) return;
    setCreating(true); setError(""); setLastDraft("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      const result = await api("/v1/organizations/" + selectedOrg + "/companies/" + selectedCompany + "/journal-entries", data.session.access_token, {
        method: "POST",
        body: JSON.stringify({
          period_id: selectedPeriod, entry_date: entryDate, description: entryDescription,
          lines: journalLines.map(line => ({
            account_id: line.accountId, debit: line.debit, credit: line.credit,
          })),
        }),
      });
      setLastDraft(tr("تم إنشاء مسودة القيد: ") + (result.journal_entry.entry_number || result.journal_entry.id || tr("تم الحفظ")));
      setEntryDescription("");
      setJournalLines(lines => lines.map(line => ({ ...line, debit: "0", credit: "0" })));
    } catch (e) { setError(e instanceof Error ? e.message : tr("تعذر إنشاء مسودة القيد.")); }
    finally { setCreating(false); }
  }

  async function previewJournalCsv(file: File | null) {
    setJournalCsvDrafts([]);
    setJournalCsvName("");
    setJournalCsvPeriodId("");
    if (!file) return;
    if (file.size < 1 || file.size > 2 * 1024 * 1024) {
      setError(tr("حجم ملف CSV يجب أن يكون أكبر من صفر ولا يتجاوز 2 ميجابايت."));
      return;
    }
    const period = periods.find(item => item.id === selectedPeriod && item.status === "open");
    if (!period) {
      setError(tr("اختر فترة محاسبية مفتوحة قبل معاينة ملف القيود."));
      return;
    }
    try {
      const parsed = parseJournalImportCsv(await file.text(), accounts, period);
      setJournalCsvDrafts(parsed);
      setJournalCsvName(file.name);
      setJournalCsvPeriodId(period.id);
      setError("");
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر قراءة ملف CSV."));
      setJournalCsvInputKey(value => value + 1);
    }
  }

  async function importJournalCsv() {
    if (!selectedOrg || !selectedCompany || !selectedPeriod || !journalCsvDrafts.length) return;
    if (journalCsvPeriodId !== selectedPeriod) {
      setError(tr("الفترة المختارة تغيرت. أعد معاينة ملف CSV قبل الاستيراد."));
      setJournalCsvDrafts([]);
      return;
    }
    setJournalCsvLoading(true);
    setError("");
    setLastDraft("");
    let created = 0;
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      for (const draft of journalCsvDrafts) {
        await api("/v1/organizations/" + selectedOrg + "/companies/" + selectedCompany + "/journal-entries", data.session.access_token, {
          method: "POST",
          body: JSON.stringify({
            period_id: selectedPeriod,
            entry_date: draft.entryDate,
            description: draft.description,
            lines: draft.lines.map(line => ({ account_id: line.accountId, debit: line.debit, credit: line.credit })),
          }),
        });
        created += 1;
      }
      setLastDraft(tr("تم إنشاء {0} مسودة قيد من ملف {1}. لم يتم اعتمادها أو ترحيلها.", created, journalCsvName));
      setJournalCsvDrafts([]);
      setJournalCsvName("");
      setJournalCsvPeriodId("");
      setJournalCsvInputKey(value => value + 1);
      await loadCompanyData(selectedCompany, data.session.access_token);
    } catch (e) {
      setJournalCsvDrafts(current => current.slice(created));
      setError(tr("تم إنشاء {0} من أصل {1} مسودة قبل توقف الاستيراد. {2}", created, journalCsvDrafts.length, e instanceof Error ? e.message : tr("تعذر استيراد الملف.")));
    } finally {
      setJournalCsvLoading(false);
    }
  }

  async function runIncomeReport(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selectedCompany) return;
    setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      const result = await api("/v1/companies/" + selectedCompany + "/reports/income-statement?start_date=" + incomeStart + "&end_date=" + incomeEnd, data.session.access_token);
      setIncomeReport(result);
    } catch (e) { setError(e instanceof Error ? e.message : tr("تعذر تحميل قائمة الدخل.")); }
  }

  async function runBalanceReport(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selectedCompany) return;
    setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error(tr("سجّل الدخول مرة أخرى."));
      const result = await api("/v1/companies/" + selectedCompany + "/reports/balance-sheet?as_of_date=" + balanceDate, data.session.access_token);
      setBalanceReport(result);
    } catch (e) { setError(e instanceof Error ? e.message : tr("تعذر تحميل الميزانية العمومية.")); }
  }

  function decimalToUnits(value: string): bigint | null {
    if (!/^\d+(?:\.\d{1,4})?$/.test(value)) return null;
    const [whole, fraction = ""] = value.split(".");
    try { return BigInt(whole) * BigInt(10000) + BigInt(fraction.padEnd(4, "0")); }
    catch { return null; }
  }
  const currentRole = organizations.find(org => org.organization_id === selectedOrg)?.role || "";
  const canManageOrganization = ["owner", "admin"].includes(currentRole);
  const canManageAccounting = ["owner", "admin", "accountant"].includes(currentRole);
  const canApproveEntries = ["owner", "admin", "approver"].includes(currentRole);
  const canPostEntries = ["owner", "admin", "accountant"].includes(currentRole);
  const canManagePeriods = ["owner", "admin"].includes(currentRole);

  const debitUnits = journalLines.reduce((sum, line) => sum + (decimalToUnits(line.debit) ?? BigInt(0)), BigInt(0));
  const creditUnits = journalLines.reduce((sum, line) => sum + (decimalToUnits(line.credit) ?? BigInt(0)), BigInt(0));
  const journalLinesValid = journalLines.length >= 2 && journalLines.every(line => {
    const debit = decimalToUnits(line.debit);
    const credit = decimalToUnits(line.credit);
    return Boolean(line.accountId) && debit !== null && credit !== null &&
      ((debit > BigInt(0) && credit === BigInt(0)) || (credit > BigInt(0) && debit === BigInt(0)));
  });
  const journalBalanced = debitUnits > BigInt(0) && debitUnits === creditUnits && journalLinesValid;
  function formatJournalUnits(units: bigint): string {
    const whole = units / BigInt(10000);
    const fraction = (units % BigInt(10000)).toString().padStart(4, "0");
    return whole.toString() + "." + fraction;
  }
  function updateJournalLine(index: number, patch: Partial<JournalLineDraft>) {
    setJournalLines(lines => lines.map((line, i) => i === index ? { ...line, ...patch } : line));
  }
  function addJournalLine() {
    if (journalLines.length >= 500) return;
    setJournalLines(lines => [...lines, { accountId: accounts[0]?.id || "", debit: "0", credit: "0" }]);
  }
  function removeJournalLine(index: number) {
    if (journalLines.length <= 2) return;
    setJournalLines(lines => lines.filter((_, i) => i !== index));
  }

  async function signOut() {
    await createClient().auth.signOut();
    window.location.href = "/login";
  }

  return <main className="app-shell">
    <aside className="sidebar">
      <div className="sidebar-brand"><span className="brand-icon">A</span><div><strong>ACCOUNTANT AI</strong><small>FINANCE WORKSPACE</small></div></div>
      <div className="nav-label">{tr("مساحة العمل")}</div><a className="nav-item selected" href="/dashboard">▦ <span>{tr("نظرة عامة")}</span></a>
      <div className="nav-label">{tr("المحاسبة")}</div>
      <a className="nav-item" href="/dashboard/business-partners">♧ <span>{tr("العملاء والموردون")}</span></a>
      <a className="nav-item" href="/dashboard/commercial-invoices">▤ <span>{tr("فواتير المبيعات والمشتريات")}</span></a>
      <a className="nav-item" href="/dashboard/commercial-payments">⇄ <span>{tr("التحصيلات والمدفوعات")}</span></a>
      <a className="nav-item" href="/dashboard/commercial-credit-debit-notes">▤ <span>{tr("الإشعارات الدائنة والمدينة")}</span></a>
      <a className="nav-item" href="/dashboard/bank-reconciliation">⇄ <span>{tr("التسوية البنكية")}</span></a>
      <a className="nav-item" href="/dashboard/inventory">▦ <span>{tr("إدارة المخزون")}</span></a>
      <a className="nav-item" href="/dashboard/recurring-journals">▤ <span>{tr("القيود المتكررة")}</span></a>
      <a className="nav-item" href="/dashboard/budgets">▤ <span>{tr("الموازنات ومقارنة الأداء")}</span></a>
      <a className="nav-item" href="/dashboard/cost-centers">◎ <span>{tr("مراكز التكلفة")}</span></a>
      <a className="nav-item" href="/dashboard/exchange-rates">⇄ <span>{tr("أسعار الصرف")}</span></a>
      <a className="nav-item" href="/dashboard/payroll">☰ <span>{tr("المرتبات")}</span></a>
      <a className="nav-item" href="/dashboard/sales-stock-issue">▤ <span>{tr("صرف بضاعة للمبيعات")}</span></a>
      <a className="nav-item" href="/dashboard/fixed-assets">▤ <span>{tr("الأصول الثابتة")}</span></a>
      <a className="nav-item" href="/dashboard/asset-disposal">⊖ <span>{tr("بيع واستبعاد الأصول")}</span></a>
      <a className="nav-item" href="/dashboard/cash-flow">▣ <span>{tr("التدفقات النقدية")}</span></a>
      <a className="nav-item" href="/dashboard/cash-flow-statement">≋ <span>{tr("قائمة التدفقات النقدية")}</span></a>
      <a className="nav-item" href="/dashboard/tax-settings">{tr("٪ ")}<span>{tr("إعدادات الضرائب")}</span></a>
      <a className="nav-item" href="/dashboard/vat-report">{tr("٪ ")}<span>{tr("تقرير الضريبة")}</span></a>
      <a className="nav-item" href="/dashboard/group-report">☰ <span>{tr("ميزان المجموعة")}</span></a>
      <a className="nav-item" href="/dashboard/eta-master-data">▣ <span>{tr("إعدادات الفاتورة الإلكترونية ETA")}</span></a>
      <a className="nav-item" href="#accounts">▤ <span>{tr("دليل الحسابات")}</span></a>
      <a className="nav-item" href="#journals">⇄ <span>{tr("القيود اليومية")}</span></a>
      <a className="nav-item" href="#ledger">▧ <span>{tr("دفتر الأستاذ")}</span></a>
      <a className="nav-item" href="#documents">▣ <span>{tr("المستندات")}</span></a>
      <a className="nav-item" href="#ai-assistant">✦ <span>{tr("مساعد القيود")}</span></a>
      <a className="nav-item" href="#audit">◷ <span>{tr("سجل التدقيق")}</span></a>
      <a className="nav-item" href="#reports">▥ <span>{tr("التقارير المالية")}</span></a>
      <div className="sidebar-bottom"><div className="user-dot">{email.slice(0, 1).toUpperCase() || "U"}</div><div className="user-info"><strong>{email || tr("حساب المستخدم")}</strong><small>{tr("مستخدم موثّق")}</small></div><button onClick={signOut} className="signout">{tr("خروج")}</button></div>
    </aside>
    <section className="main-area">
      <header className="topbar"><div><p className="eyebrow">{tr("لوحة التحكم")}</p><h1>{tr("أهلاً بك في ACCOUNTANT AI")}</h1></div><span className="status-pill"><i />{tr(" بيئة تطوير")}</span></header>
      <div className="welcome-panel"><div><p className="eyebrow light">YOUR FINANCE, IN CONTROL</p><h2>{tr("إدارة مالية أكثر وضوحاً")}</h2><p>{tr("ابدأ بتنظيم مؤسستك وشركاتك. ستظهر بيانات الحسابات والتقارير هنا عند إعدادها.")}</p></div><div className="welcome-art">A<span>AI</span></div></div>
      <div className="development-warning" role="note"><strong>{tr("بيئة تطوير فقط")}</strong><span>{tr("استخدم بيانات تجريبية. لا ترفع ملفات عملاء أو مرتبات حقيقية، ولا تعتمد على التقارير الحالية لإقرارات أو قرارات مالية رسمية.")}</span></div>
      {error && <div className="alert" role="alert">{error}</div>}
      <div className="section-heading"><div><h2>{tr("مؤسساتك")}</h2><p>{tr("اختر مساحة العمل التي تريد إدارتها")}</p></div><button className="outline-button" onClick={() => void load()}>{tr("↻ تحديث")}</button></div>
      {loading ? <div className="empty-state">{tr("جارٍ تحميل بيانات حسابك...")}</div> : organizations.length ? <div className="org-layout">
        <div className="org-list">{organizations.map(org => <button key={org.organization_id} onClick={() => void selectOrganization(org.organization_id)} className={"org-card " + (selectedOrg === org.organization_id ? "org-active" : "")}><span className="org-avatar">{(org.organizations?.name || tr("م")).slice(0, 1)}</span><span><strong>{org.organizations?.name || tr("مؤسسة")}</strong><small>{org.role === "owner" ? tr("مالك") : org.role}</small></span><b>›</b></button>)}</div>
        <div className="company-panel"><div className="section-heading compact"><div><h3>{tr("الشركات")}</h3><p>{tr("الشركات التابعة للمؤسسة المحددة")}</p></div><span className="count">{companies.length}</span></div>
          {companies.length ? <div className="company-list">{companies.map(company => <button type="button" className={"company-row company-choice " + (selectedCompany === company.id ? "company-selected" : "")} key={company.id} onClick={() => void selectCompany(company.id)}><span className="company-icon">▦</span><div><strong>{company.legal_name}</strong><small>{company.country_code} · {company.base_currency}</small></div><span className="active-tag">{selectedCompany === company.id ? tr("محددة") : tr("اختيار")}</span></button>)}</div> : <div className="mini-empty">{tr("لا توجد شركات مضافة لهذه المؤسسة بعد.")}</div>}
          {canManageOrganization && <form className="inline-create" onSubmit={createCompany}><input value={companyName} onChange={e => setCompanyName(e.target.value)} minLength={2} required placeholder={tr("اسم الشركة الجديدة")} /><button disabled={creating}>{creating ? "..." : tr("إضافة شركة")}</button></form>}
        </div>
      </div> : <div className="empty-state"><h3>{tr("لم تنشئ مؤسسة بعد")}</h3><p>{tr("أنشئ مؤسستك الأولى لبدء إعداد الشركات والحسابات.")}</p></div>}
      {!loading && selectedOrg && <section className="accounting-workspace">
        <div className="section-heading"><div><h2>{tr("إدارة أعضاء المؤسسة")}</h2><p>{tr("إدارة الصلاحيات وإرسال دعوات آمنة بالبريد الإلكتروني وقبولها.")}</p></div><span className="count">{members.length}{tr(" عضو")}</span></div>
        <div className="company-panel">
          {membersLoading ? <div className="mini-empty">{tr("جارٍ تحميل الأعضاء...")}</div> : membersError ? <div className="mini-empty">{membersError}</div> : members.length ? <div className="account-table">
            <div className="account-table-head"><span>{tr("معرّف المستخدم")}</span><span>{tr("الصلاحية")}</span><span>{tr("الإجراء")}</span></div>
            {members.map(member => <div className="account-table-row" key={member.user_id}>
              <strong title={member.user_id}>{member.user_id.slice(0, 8)}…</strong>
              <span>{member.role === "owner" ? tr("مالك") : member.role === "admin" ? tr("مسؤول") : member.role === "accountant" ? tr("محاسب") : member.role === "approver" ? tr("معتمد") : member.role === "auditor" ? tr("مراجع") : member.role}</span>
              <small>{member.role === "owner" ? tr("المالك محمي") : (organizations.find(o => o.organization_id === selectedOrg)?.role === "owner" || (organizations.find(o => o.organization_id === selectedOrg)?.role === "admin" && member.role !== "admin")) ? <select aria-label={tr("تغيير صلاحية العضو")} disabled={creating} value={member.role} onChange={e => void changeMemberRole(member.user_id, e.target.value)}>
                <option value="accountant">{tr("محاسب")}</option><option value="approver">{tr("معتمد")}</option><option value="auditor">{tr("مراجع")}</option>{organizations.find(o => o.organization_id === selectedOrg)?.role === "owner" && <option value="admin">{tr("مسؤول")}</option>}
              </select> : "—"}
              {member.role !== "owner" && (organizations.find(o => o.organization_id === selectedOrg)?.role === "owner" || (organizations.find(o => o.organization_id === selectedOrg)?.role === "admin" && member.role !== "admin")) && <button type="button" className="period-action" disabled={creating} onClick={() => void removeMember(member.user_id)}>{tr("إزالة")}</button>}
              </small>
            </div>)}
          </div> : <div className="mini-empty">{tr("لا يوجد أعضاء لعرضهم، أو لا تملك صلاحية إدارة الأعضاء.")}</div>}
          {canManageOrganization && <>
            <button type="button" className="outline-button" disabled={membersLoading} onClick={async () => { const { data } = await createClient().auth.getSession(); if (data.session) await loadMembers(selectedOrg, data.session.access_token); }}>{tr("تحديث قائمة الأعضاء")}</button>
            <div className="account-create invitation-panel">
              <h3>{tr("دعوة عضو جديد")}</h3>
              <form className="account-form-grid" onSubmit={sendOrganizationInvitation}>
                <input type="email" value={invitationEmail} onChange={event => setInvitationEmail(event.target.value)} required maxLength={254} placeholder={tr("البريد الإلكتروني للعضو")} aria-label={tr("البريد الإلكتروني للعضو")} />
                <select value={invitationRole} onChange={event => setInvitationRole(event.target.value)} aria-label={tr("صلاحية العضو المدعو")}>
                  <option value="accountant">{tr("محاسب")}</option><option value="approver">{tr("معتمد")}</option><option value="auditor">{tr("مراجع")}</option>
                  {currentRole === "owner" && <option value="admin">{tr("مسؤول")}</option>}
                </select>
                <button className="primary-button" disabled={invitationLoading || !invitationEmail.trim()}>{invitationLoading ? tr("جارٍ إرسال الدعوة...") : tr("إرسال دعوة")}</button>
              </form>
              <p className="field-hint">{tr("تنتهي الدعوة بعد 7 أيام. لا تُمنح العضوية إلا بعد فتح رابط البريد بحساب يحمل نفس البريد الإلكتروني المؤكد.")}</p>
              {invitationError && <p className="alert" role="alert">{invitationError}</p>}
              {invitationSuccess && <p className="field-hint" role="status">{invitationSuccess}</p>}
              <h4>{tr("الدعوات المعلقة (")}{invitations.length})</h4>
              {invitations.length ? <div className="account-table">
                {invitations.map(invitation => <div className="account-table-row" key={invitation.invitation_id}>
                  <strong>{invitation.email}<small>{invitation.role === "admin" ? tr("مسؤول") : invitation.role === "accountant" ? tr("محاسب") : invitation.role === "approver" ? tr("معتمد") : tr("مراجع")}</small></strong>
                  <span>{new Date(invitation.expires_at).getTime() <= Date.now() ? tr("انتهت الصلاحية") : tr("تنتهي ") + new Date(invitation.expires_at).toLocaleDateString(locale())}</span>
                  <button type="button" className="period-action" disabled={invitationLoading} onClick={() => void revokeOrganizationInvitation(invitation.invitation_id)}>{tr("إلغاء الدعوة")}</button>
                </div>)}
              </div> : <p className="field-hint">{tr("لا توجد دعوات معلقة.")}</p>}
            </div>
          </>}
        </div>
      </section>}
      {!loading && selectedOrg && <section id="audit" className="accounting-workspace">
        <div className="section-heading"><div><h2>{tr("سجل التدقيق")}</h2><p>{tr("تاريخ موثق لتغييرات الأعضاء والقيود والفترات والمستندات داخل المؤسسة")}</p></div><span className="count">{auditEvents.length}{tr(" حدث")}</span><button type="button" className="outline-button" disabled={auditLoading} onClick={async () => { const { data } = await createClient().auth.getSession(); if (data.session && selectedOrg) await loadAuditEvents(selectedOrg, data.session.access_token); }}>{tr("تحديث")}</button></div>
        <div className="company-panel journal-queue">
          {auditLoading && !auditEvents.length ? <div className="mini-empty">{tr("جارٍ تحميل سجل التدقيق...")}</div> : auditEvents.length ? auditEvents.map(event => <div className="journal-entry-row" key={event.id}>
            <div><strong>{event.event_type}</strong><small>{new Date(event.occurred_at).toLocaleString(locale())} · {event.entity_type}{event.entity_id ? " · " + event.entity_id.slice(0, 8) + "…" : ""}</small></div>
            <span>{event.actor_user_id ? tr("المستخدم ") + event.actor_user_id.slice(0, 8) + "…" : tr("النظام")}</span>
            <small className="audit-details">{JSON.stringify(event.details || {})}</small>
          </div>) : <div className="mini-empty">{tr("لا توجد أحداث تدقيق مسجلة لهذه المؤسسة بعد.")}</div>}
          {auditHasMore && <button type="button" className="outline-button" disabled={auditLoading} onClick={() => void loadMoreAuditEvents()}>{auditLoading ? tr("جارٍ التحميل...") : tr("تحميل 50 حدثاً إضافياً")}</button>}
          <div className="audit-scan-panel">
            <h3>{tr("مراجع تكرار القيود المرحلة")}</h3>
            <p className="field-hint">{tr("يفحص القيود المرحلة بحثاً عن قيود متطابقة تماماً في التاريخ والبيان والحسابات والمبالغ. النتيجة مؤشر للمراجعة وليست حكماً نهائياً بوجود تكرار.")}</p>
            <form className="report-filter" onSubmit={runAuditScan}>
              <label>{tr("من تاريخ")}<input type="date" value={auditScanStart} onChange={e => { setAuditScanStart(e.target.value); setAuditScanCompleted(false); setAuditFindings([]); setAuditScanLimitReached(false); }} required /></label>
              <label>{tr("إلى تاريخ")}<input type="date" value={auditScanEnd} onChange={e => { setAuditScanEnd(e.target.value); setAuditScanCompleted(false); setAuditFindings([]); setAuditScanLimitReached(false); }} required /></label>
              <button className="primary-button" disabled={auditScanLoading || !auditScanStart || !auditScanEnd || auditScanEnd < auditScanStart}>{auditScanLoading ? tr("جارٍ الفحص...") : tr("فحص القيود")}</button>
            </form>
            {auditFindings.length > 0 ? <div className="audit-findings">{auditFindings.map((finding, index) => <div className="audit-finding" key={index}>
              <strong>{tr("احتمال تكرار قيد · ")}{finding.entry_date}</strong>
              <p>{finding.description}</p>
              <small>{finding.entries.map(entry => entry.entry_number ? tr("قيد #") + entry.entry_number : tr("قيد ") + entry.id.slice(0, 8)).join(" · ")}</small>
              <small>{finding.entries.length}{tr(" قيود متطابقة · قيمة القيد: ")}{finding.entries[0]?.total_debit}</small>
              <p className="field-hint">{finding.explanation}</p>
            </div>)}</div> : auditFindings.length === 0 && auditScanCompleted && !auditScanLoading && !auditScanLimitReached && <p className="field-hint">{tr("لم يتم العثور على قيود متطابقة تماماً ضمن نتائج الفحص. هذا لا يضمن خلو الدفاتر من كل أنواع الأخطاء.")}</p>}
            {auditScanLimitReached && <p className="field-hint">{tr("وصل الفحص إلى حد السجلات المحدد؛ ضيّق الفترة لإكمال مراجعة النطاق المطلوب.")}</p>}
          </div>
        </div>
      </section>}
      {!loading && selectedCompany && <section id="accounts" className="accounting-workspace">
        <div className="section-heading"><div><h2>{tr("دليل الحسابات")}</h2><p>{tr("الحسابات المسجلة للشركة المحددة")}</p></div><span className="count">{accounts.length}{tr(" حساب")}</span></div>
        <div className="accounting-grid">
          <div className="company-panel">
            {accounts.length ? <div className="account-table"><div className="account-table-head"><span>{tr("الكود")}</span><span>{tr("اسم الحساب")}</span><span>{tr("النوع")}</span></div>{accounts.map(account => { const parent = accounts.find(item => item.id === account.parent_account_id); return <div className="account-table-row" key={account.id}><strong>{account.code}</strong><span>{account.parent_account_id ? "↳ " : ""}{account.name}<small>{parent ? tr("يتبع ") + parent.code + " - " + parent.name : tr("حساب رئيسي")}</small></span><small>{account.account_type === "asset" ? tr("أصول") : account.account_type === "liability" ? tr("التزامات") : account.account_type === "equity" ? tr("حقوق ملكية") : account.account_type === "revenue" ? tr("إيرادات") : tr("مصروفات")}</small></div>; })}</div> : <div className="mini-empty">{tr("دليل الحسابات فارغ حالياً. أضف أول حساب.")}</div>}
            {canManageAccounting && <form className="account-create" onSubmit={createAccount}>
              <h3>{tr("إضافة حساب جديد")}</h3>
              <div className="account-form-grid">
                <input value={accountCode} onChange={e => setAccountCode(e.target.value)} required placeholder={tr("كود الحساب")} />
                <input value={accountName} onChange={e => setAccountName(e.target.value)} minLength={1} required placeholder={tr("اسم الحساب")} />
                <select value={accountType} onChange={e => { setAccountType(e.target.value); setParentAccountId(""); }}><option value="asset">{tr("أصول")}</option><option value="liability">{tr("التزامات")}</option><option value="equity">{tr("حقوق ملكية")}</option><option value="revenue">{tr("إيرادات")}</option><option value="expense">{tr("مصروفات")}</option></select>
                <select value={parentAccountId} onChange={e => setParentAccountId(e.target.value)}><option value="">{tr("بدون حساب أب (رئيسي)")}</option>{accounts.filter(account => account.is_active && account.account_type === accountType).map(account => <option key={account.id} value={account.id}>{account.code} - {account.name}</option>)}</select>
                <button className="primary-button" disabled={creating}>{creating ? tr("جارٍ الحفظ...") : tr("حفظ الحساب")}</button>
              </div>
            </form>}
          </div>
          <div className="company-panel">
            <div className="section-heading compact"><div><h3>{tr("ميزان المراجعة")}</h3><p>{tr("أرصدة القيود المرحلة فقط")}</p></div><span className="count">{trialBalance.length}{tr(" بند")}</span>{trialBalance.length > 0 && <button type="button" className="outline-button" onClick={() => exportCsv("trial-balance.csv", [tr("كود الحساب"), tr("اسم الحساب"), tr("مدين"), tr("دائن")], trialBalance.map(row => [row.account_code, row.account_name, row.debit_balance, row.credit_balance]))}>{tr("تصدير CSV")}</button>}</div>
            {trialBalance.length ? <div className="account-table"><div className="balance-head"><span>{tr("الحساب")}</span><span>{tr("مدين")}</span><span>{tr("دائن")}</span></div>{trialBalance.map(row => <div className="balance-row" key={row.account_code}><span><strong>{row.account_code}</strong><small>{row.account_name}</small></span><b>{row.debit_balance}</b><b>{row.credit_balance}</b></div>)}</div> : <div className="mini-empty">{tr("لا توجد قيود مرحلة لعرض أرصدة بعد.")}</div>}
          </div>
        </div>
        <div id="ledger" className="company-panel">
          <div className="section-heading compact"><div><h3>{tr("دفتر الأستاذ العام")}</h3><p>{tr("حركة الحسابات من القيود المرحلة فقط")}</p></div><span className="count">{generalLedger.length}{tr(" حركة")}</span>{generalLedger.length > 0 && <button type="button" className="outline-button" onClick={() => exportCsv("general-ledger-loaded-rows.csv", [tr("التاريخ"), tr("رقم القيد"), tr("كود الحساب"), tr("اسم الحساب"), tr("البيان"), tr("مدين"), tr("دائن")], generalLedger.map(row => [row.entry_date, row.entry_number, row.account_code, row.account_name, row.line_description || row.entry_description, row.debit, row.credit]))}>{tr("تصدير المعروض CSV")}</button>}</div>
          <label className="report-filter">{tr("تصفية حسب الحساب")}<select value={ledgerAccountId} disabled={ledgerLoading} onChange={e => void filterGeneralLedger(e.target.value)}>
              <option value="">{tr("كل الحسابات")}</option>
              {accounts.map(account => <option key={account.id} value={account.id}>{account.code} - {account.name}</option>)}
            </select>
          </label>
          {ledgerLoading && !generalLedger.length ? <div className="mini-empty">{tr("جارٍ تحميل دفتر الأستاذ...")}</div> : generalLedger.length ? <div className="account-table">
            <div className="account-table-head"><span>{tr("التاريخ / القيد")}</span><span>{tr("الحساب والبيان")}</span><span>{tr("مدين / دائن")}</span></div>
            {generalLedger.map((row, index) => <div className="account-table-row" key={row.journal_entry_id + "-" + row.line_number + "-" + index}>
              <strong>{row.entry_date}<small>{tr("قيد #")}{row.entry_number}</small></strong>
              <span>{row.account_code} · {row.account_name}<small>{row.line_description || row.entry_description}</small></span>
              <small>{tr("مدين: ")}{row.debit}{tr(" · دائن: ")}{row.credit}</small>
            </div>)}
          </div> : <div className="mini-empty">{tr("لا توجد حركات مرحلة للحسابات المحددة.")}</div>}
          {ledgerHasMore && <button type="button" className="outline-button" disabled={ledgerLoading} onClick={() => void loadMoreGeneralLedger()}>{ledgerLoading ? tr("جارٍ التحميل...") : tr("تحميل 100 حركة إضافية")}</button>}
        </div>
      </section>}
      {!loading && selectedCompany && <section id="documents" className="accounting-workspace">
        {successMessage && <p className="field-hint">{successMessage}</p>}
        <div className="section-heading"><div><h2>{tr("المستندات والمرفقات")}</h2><p>{tr("رفع ملفات الشركة إلى مساحة تخزين خاصة مع التحقق من النوع والحجم والبصمة الرقمية")}</p></div><span className="count">{documents.length}{tr(" مستند")}</span></div>
        <div className="accounting-grid">
          {canManageAccounting && <form className="company-panel account-create" onSubmit={uploadSourceDocument}>
            <h3>{tr("رفع مستند جديد")}</h3>
            <label>{tr("الملف")}<input key={documentInputKey} type="file" accept=".pdf,.jpg,.jpeg,.png,application/pdf,image/jpeg,image/png" onChange={e => { const file = e.target.files?.[0] || null; setDocumentFile(file); setPendingDocumentUpload(current => current && file && current.fileName === file.name && current.byteSize === file.size && current.lastModified === file.lastModified && current.mediaType === documentMediaType(file) ? current : null); }} required={!pendingDocumentUpload?.uploaded} />
            </label>
            <label>{tr("تصنيف المستند")}<select value={documentCategory} disabled={Boolean(pendingDocumentUpload)} onChange={e => setDocumentCategory(e.target.value)}>
                <option value="invoice">{tr("فاتورة")}</option><option value="receipt">{tr("إيصال")}</option><option value="bank_statement">{tr("كشف حساب بنكي")}</option><option value="payroll_support">{tr("مستندات مرتبات")}</option><option value="contract">{tr("عقد")}</option><option value="other">{tr("أخرى")}</option>
              </select>
            </label>
            {pendingDocumentUpload && <p className="field-hint">{tr("تم إنشاء سجل المستند. اضغط إعادة المحاولة لإكمال الرفع أو التحقق.")}</p>}
            <button className="primary-button" disabled={documentLoading || (!documentFile && !pendingDocumentUpload?.uploaded)}>{documentLoading ? tr("جارٍ الرفع والتحقق...") : pendingDocumentUpload ? tr("إعادة المحاولة") : tr("رفع المستند")}</button>
            <p className="field-hint">{tr("الحد الأقصى 15 ميجابايت. التحقق الحالي يفحص التوقيع والحجم والبصمة؛ لا يشمل فحص الفيروسات أو استخراج النصوص OCR.")}</p>
          </form>}
          <div className="company-panel">
            <div className="section-heading compact"><div><h3>{tr("سجل المستندات")}</h3><p>{tr("الملفات لا تصبح قابلة للقراءة قبل اجتياز التحقق")}</p></div></div>
            {documents.length ? <div className="account-table">
              <div className="account-table-head"><span>{tr("المستند")}</span><span>{tr("التصنيف والحجم")}</span><span>{tr("الحالة")}</span></div>
              {documents.map(document => <div className="account-table-row" key={document.id}>
                <strong>{document.original_filename}<small>{new Date(document.created_at).toLocaleDateString(locale())}</small></strong>
                <span>{document.category === "invoice" ? tr("فاتورة") : document.category === "receipt" ? tr("إيصال") : document.category === "bank_statement" ? tr("كشف حساب") : document.category === "payroll_support" ? tr("مرتبات") : document.category === "contract" ? tr("عقد") : tr("أخرى")}<small>{(document.byte_size / (1024 * 1024)).toFixed(2)}{tr(" ميجابايت")}</small></span>
                <small>{document.status === "pending_upload" ? tr("بانتظار التحقق") : document.status === "uploaded" ? tr("تم التحقق من الملف") : document.status === "quarantined" ? tr("معزول") : document.status === "rejected" ? tr("مرفوض") : document.status === "processing" ? tr("قيد المعالجة") : document.status === "processed" ? tr("تمت المعالجة") : tr("مؤرشف")}
                  {document.status === "pending_upload" && document.uploaded_by === currentUserId && <button type="button" className="period-action" disabled={documentLoading} onClick={() => void retryDocumentVerification(document.id)}>{tr("إعادة التحقق")}</button>}
                  {["uploaded", "processing", "processed", "archived"].includes(document.status) && <button type="button" className="period-action" disabled={documentLoading} onClick={() => void downloadSourceDocument(document)}>{tr("تنزيل")}</button>}
                  {document.category === "invoice" && document.status === "uploaded" && <button type="button" className="period-action" disabled={invoiceExtractionLoading === document.id} onClick={() => void runInvoiceExtraction(document.id)}>{invoiceExtractionLoading === document.id ? tr("جارٍ استخراج الفاتورة...") : tr("استخراج الفاتورة بالذكاء الاصطناعي")}</button>}
                  {document.category === "invoice" && ["uploaded", "processing", "processed", "archived"].includes(document.status) && <button type="button" className="period-action" disabled={invoiceExtractionLoading === document.id} onClick={() => void loadInvoiceExtractions(document.id)}>{invoiceExtractionLoading === document.id ? tr("جارٍ تحميل النتائج...") : tr("عرض نتائج الاستخراج")}</button>}
                  {invoiceExtractions[document.id]?.map(extraction => <span className="field-hint" key={extraction.id}>{tr("محاولة ")}{extraction.attempt_number} · {extraction.extraction_payload.status === "needs_review" ? tr("تحتاج مراجعة بشرية") : tr("حالة غير معروفة")}{tr(" · الثقة: ")}{(Number(extraction.confidence) * 100).toFixed(1)}%
                    <small>{tr("المورد: ")}{extraction.extraction_payload.supplier_name || tr("غير محدد")}{tr(" · رقم الفاتورة: ")}{extraction.extraction_payload.invoice_number || tr("غير محدد")}</small>
                    <small>{tr("تاريخ الإصدار: ")}{extraction.extraction_payload.issue_date || tr("غير محدد")}{tr(" · الاستحقاق: ")}{extraction.extraction_payload.due_date || tr("غير محدد")}</small>
                    <small>{tr("الإجمالي: ")}{extraction.extraction_payload.grand_total ?? tr("غير محدد")} {extraction.extraction_payload.currency || ""}{tr(" · الضريبة: ")}{extraction.extraction_payload.tax_total ?? tr("غير محدد")}</small>
                    {Boolean(extraction.extraction_payload.warnings?.length) && <small>{tr("تنبيهات المراجعة: ")}{extraction.extraction_payload.warnings?.join(" · ")}</small>}
                    {Boolean(extraction.extraction_payload.evidence?.length) && <small>{tr("أدلة المستند: ")}{extraction.extraction_payload.evidence?.slice(0, 3).map(item => item.field_path + ": " + item.excerpt + (item.page_number ? tr(" (صفحة ") + item.page_number + ")" : "")).join(" · ")}</small>}
                    {invoiceReviews[extraction.id]?.[0] && ["accepted", "corrected"].includes(invoiceReviews[extraction.id][0].outcome) && <button type="button" className="period-action" disabled={aiProposalLoading || !canManageAccounting || !aiProposalEnabled} onClick={() => void requestInvoiceJournalProposal(extraction, invoiceReviews[extraction.id][0].reviewed_payload)}>{tr("اقتراح قيد من البيانات المراجعة")}</button>}
                    {invoiceReviews[extraction.id]?.[0] && <small>{tr("آخر مراجعة: ")}{invoiceReviews[extraction.id][0].outcome === "accepted" ? tr("مطابقة") : invoiceReviews[extraction.id][0].outcome === "corrected" ? tr("تم التصحيح") : tr("مرفوضة")}{tr(" · مراجعة #")}{invoiceReviews[extraction.id][0].review_number}{invoiceReviews[extraction.id][0].reviewer_notes ? tr(" · ملاحظات: ") + invoiceReviews[extraction.id][0].reviewer_notes : ""}</small>}
                    <button type="button" className="period-action" disabled={!canManageAccounting || invoiceReviewLoading} onClick={() => startInvoiceReview(extraction)}>{tr("مراجعة نتيجة الاستخراج")}</button>
                    {reviewingExtraction?.id === extraction.id && invoiceReviewDraft && <div className="invoice-review-panel">
                      <h4>{tr("مراجعة بيانات الفاتورة")}</h4>
                      <p className="field-hint">{tr("قرار المراجعة يُحفظ في سجل تدقيق مستقل. لا يؤدي إلى إنشاء قيد أو ترحيله.")}</p>
                      <label>{tr("نتيجة المراجعة")}<select value={invoiceReviewDraft.outcome} onChange={event => setInvoiceReviewDraft(current => current ? { ...current, outcome: event.target.value as InvoiceReviewOutcome } : current)}>
                          <option value="accepted">{tr("مطابقة للمستند")}</option>
                          <option value="corrected">{tr("تصحيح البيانات")}</option>
                          <option value="rejected">{tr("رفض نتيجة الاستخراج")}</option>
                        </select>
                      </label>
                      {invoiceReviewDraft.outcome === "corrected" && <>
                        <label>{tr("اسم المورد")}<input value={invoiceReviewDraft.supplier_name} onChange={event => setInvoiceReviewDraft(current => current ? { ...current, supplier_name: event.target.value } : current)} maxLength={250} /></label>
                        <label>{tr("رقم الفاتورة")}<input value={invoiceReviewDraft.invoice_number} onChange={event => setInvoiceReviewDraft(current => current ? { ...current, invoice_number: event.target.value } : current)} maxLength={120} /></label>
                        <label>{tr("تاريخ الإصدار")}<input type="date" value={invoiceReviewDraft.issue_date} onChange={event => setInvoiceReviewDraft(current => current ? { ...current, issue_date: event.target.value } : current)} /></label>
                        <label>{tr("تاريخ الاستحقاق")}<input type="date" value={invoiceReviewDraft.due_date} onChange={event => setInvoiceReviewDraft(current => current ? { ...current, due_date: event.target.value } : current)} /></label>
                        <label>{tr("الإجمالي")}<input inputMode="decimal" value={invoiceReviewDraft.grand_total} onChange={event => setInvoiceReviewDraft(current => current ? { ...current, grand_total: event.target.value } : current)} maxLength={24} /></label>
                        <label>{tr("العملة")}<input value={invoiceReviewDraft.currency} onChange={event => setInvoiceReviewDraft(current => current ? { ...current, currency: event.target.value.toUpperCase() } : current)} maxLength={3} /></label>
                        <label>{tr("قيمة الضريبة")}<input inputMode="decimal" value={invoiceReviewDraft.tax_total} onChange={event => setInvoiceReviewDraft(current => current ? { ...current, tax_total: event.target.value } : current)} maxLength={24} /></label>
                      </>}
                      <label>{tr("ملاحظات المراجع")}<textarea value={invoiceReviewDraft.reviewer_notes} onChange={event => setInvoiceReviewDraft(current => current ? { ...current, reviewer_notes: event.target.value } : current)} maxLength={2000} rows={2} /></label>
                      <div className="form-actions">
                        <button type="button" className="primary-button" disabled={invoiceReviewLoading || (invoiceReviewDraft.outcome !== "accepted" && invoiceReviewDraft.reviewer_notes.trim().length < 5) || (invoiceReviewDraft.outcome === "corrected" && (
                          getInvoiceCorrectionFields(extraction, invoiceReviewDraft).length === 0 ||
                          (invoiceReviewDraft.grand_total.trim().length > 0 && !/^[0-9]+([.][0-9]{1,4})?$/.test(invoiceReviewDraft.grand_total.trim())) ||
                          (invoiceReviewDraft.tax_total.trim().length > 0 && !/^[0-9]+([.][0-9]{1,4})?$/.test(invoiceReviewDraft.tax_total.trim())) ||
                          (invoiceReviewDraft.currency.trim().length > 0 && !/^[A-Z]{3}$/.test(invoiceReviewDraft.currency.trim())) ||
                          (invoiceReviewDraft.issue_date.length > 0 && invoiceReviewDraft.due_date.length > 0 && invoiceReviewDraft.due_date < invoiceReviewDraft.issue_date)
                        ))} onClick={() => void submitInvoiceReview()}>{invoiceReviewLoading ? tr("جارٍ حفظ المراجعة...") : tr("حفظ قرار المراجعة")}</button>
                        <button type="button" className="period-action" disabled={invoiceReviewLoading} onClick={() => { setReviewingExtraction(null); setInvoiceReviewDraft(null); }}>{tr("إلغاء")}</button>
                      </div>
                    </div>}
                  </span>)}
                </small>
              </div>)}
            </div> : <div className="mini-empty">{tr("لا توجد مستندات مسجلة لهذه الشركة بعد.")}</div>}
          </div>
        </div>
      </section>}
      {!loading && selectedCompany && <section id="ai-assistant" className="accounting-workspace">
        <div className="section-heading"><div><h2>{tr("مساعد اقتراح القيود")}</h2><p>{tr("يحلل نص المستند ويقترح مسودة قابلة للمراجعة فقط")}</p></div></div>
        <div className="company-panel">
          {!aiProposalEnabled ? <div className="mini-empty">{tr("محرك الاقتراحات مبرمج لكنه غير مفعّل حالياً. لن يتم إرسال أي نص إلى مزود خارجي قبل إعداد المزود والموافقة الصريحة على معالجة البيانات والميزانية.")}</div> : <form className="journal-form" onSubmit={requestAIJournalProposal}>
            <label>{tr("نص المستند أو وصف العملية")}<textarea value={aiSourceText} onChange={e => { setAiSourceText(e.target.value); setAiProposal(null); }} minLength={20} maxLength={8000} rows={5} required placeholder={tr("الصق نصاً مختصراً من المستند بعد التأكد من صلاحية مشاركته مع مزود الذكاء الاصطناعي...")} />
            </label>
            <p className="field-hint">{tr("سيتم استخدام دليل الحسابات النشط للشركة فقط. الاقتراح لا ينشئ قيداً ولا يعتمده ولا يرحّله.")}</p>
            <button className="primary-button" disabled={aiProposalLoading || aiSourceText.trim().length < 20}>{aiProposalLoading ? tr("جارٍ التحليل...") : tr("إنشاء اقتراح للمراجعة")}</button>
          </form>}
          <div className="ai-financial-panel">
            <h3>{tr("محلل الأداء المالي")}</h3>
            {!aiProposalEnabled ? <p className="field-hint">{tr("التحليل المالي بالذكاء الاصطناعي غير مفعّل حتى إعداد مزود معتمد والموافقة على معالجة البيانات والميزانية.")}</p> : <form className="journal-form" onSubmit={requestFinancialAnalysis}>
              <div className="period-form-grid">
                <label>{tr("من تاريخ")}<input type="date" value={aiFinancialStart} onChange={e => { setAiFinancialStart(e.target.value); setAiFinancialAnalysis(null); }} required /></label>
                <label>{tr("إلى تاريخ")}<input type="date" value={aiFinancialEnd} onChange={e => { setAiFinancialEnd(e.target.value); setAiFinancialAnalysis(null); }} required /></label>
              </div>
              <label>{tr("ما الذي تريد تحليله؟")}<textarea value={aiFinancialQuestion} onChange={e => { setAiFinancialQuestion(e.target.value); setAiFinancialAnalysis(null); }} minLength={5} maxLength={1000} rows={3} required placeholder={tr("مثال: ما أبرز نقاط القوة والمخاطر في نتائج الفترة؟")} />
              </label>
              <p className="field-hint">{tr("يعتمد التحليل على القوائم المالية والقيود المرحلة فقط. القيم الرقمية يحسبها النظام، والمساعد يكتب التفسير دون تنفيذ أي إجراء.")}</p>
              <button className="primary-button" disabled={aiFinancialLoading || !aiFinancialStart || !aiFinancialEnd || aiFinancialEnd < aiFinancialStart || aiFinancialQuestion.trim().length < 5}>{aiFinancialLoading ? tr("جارٍ التحليل...") : tr("تحليل الأداء المالي")}</button>
            </form>}
            {aiFinancialAnalysis && <div className="ai-financial-result">
              <h4>{tr("المؤشرات المحسوبة")}</h4>
              <div className="ai-metric-grid">{Object.entries(aiFinancialAnalysis.metrics).filter(([, value]) => value !== null).map(([key, value]) => <div className="ai-metric" key={key}><small>{aiMetricLabel(key)}</small><strong>{value} {aiFinancialAnalysis.currency}</strong></div>)}</div>
              <h4>{tr("نتيجة المحلل")}</h4>
              <p>{aiFinancialAnalysis.analysis.summary}</p>
              {aiFinancialAnalysis.analysis.insights.map((insight, index) => <div className="ai-insight" key={index}>
                <strong>{insight.title}</strong>
                <p>{insight.explanation}</p>
                <small>{insight.priority === "high" ? tr("أولوية مرتفعة") : insight.priority === "medium" ? tr("أولوية متوسطة") : tr("أولوية منخفضة")}{tr(" · المؤشرات: ")}{insight.metric_keys.map(key => aiMetricLabel(key)).join(tr("، "))}</small>
              </div>)}
              {aiFinancialAnalysis.analysis.warnings.length > 0 && <p className="field-hint">{tr("تنبيهات: ")}{aiFinancialAnalysis.analysis.warnings.join(" · ")}</p>}
              {aiFinancialAnalysis.analysis.follow_up_questions.length > 0 && <p className="field-hint">{tr("أسئلة متابعة: ")}{aiFinancialAnalysis.analysis.follow_up_questions.join(" · ")}</p>}
              <p className="field-hint">{aiFinancialAnalysis.notice}{tr(" الثقة المعلنة: ")}{(aiFinancialAnalysis.analysis.confidence * 100).toFixed(0)}%.</p>
            </div>}
          </div>
          {aiProposal && <div className="ai-proposal-result">
            <h3>{aiProposal.status === "needs_input" ? tr("المعلومات غير كافية") : tr("اقتراح محاسبي للمراجعة")}</h3>
            <p>{aiProposal.summary}</p>
            {aiProposal.warnings.length > 0 && <div className="field-hint">{tr("تنبيهات: ")}{aiProposal.warnings.join(" · ")}</div>}
            {aiProposal.assumptions.length > 0 && <div className="field-hint">{tr("افتراضات: ")}{aiProposal.assumptions.join(" · ")}</div>}
            {aiProposal.lines.length > 0 && <div className="account-table">
              <div className="account-table-head"><span>{tr("الحساب")}</span><span>{tr("مدين")}</span><span>{tr("دائن")}</span></div>
              {aiProposal.lines.map((line, index) => <div className="account-table-row" key={line.account_id + "-" + index}>
                <span><strong>{line.account_code}</strong><small>{line.account_name}</small><small>{tr("الدليل: ")}{line.evidence}</small></span>
                <b>{line.debit}</b><b>{line.credit}</b>
              </div>)}
            </div>}
            <div className="report-results"><div><span>{tr("إجمالي المدين")}</span><b>{aiProposal.total_debit}</b></div><div><span>{tr("إجمالي الدائن")}</span><b>{aiProposal.total_credit}</b></div><div><span>{tr("درجة الثقة المعلنة")}</span><b>{(aiProposal.confidence * 100).toFixed(0)}%</b></div></div>
            <p className="field-hint">{aiProposal.notice || tr("اقتراح آلي فقط. راجع الأدلة والحسابات قبل إدخال أي قيد.")}</p>
          </div>}
        </div>
      </section>}
      {!loading && selectedCompany && <section id="journals" className="accounting-workspace">
        <div className="section-heading"><div><h2>{tr("الفترات والقيود اليومية")}</h2><p>{tr("إنشاء فترة محاسبية ثم إعداد مسودة قيد متوازن")}</p></div><span className="count">{periods.length}{tr(" فترة")}</span></div>
        <div className="accounting-grid">
          <div className="company-panel">
            <div className="section-heading compact"><div><h3>{tr("الفترات المحاسبية")}</h3><p>{tr("الفترة المفتوحة فقط تقبل القيود الجديدة")}</p></div></div>
            {periods.length ? periods.map(period => <div className="period-row" key={period.id}><span><strong>{period.name}</strong><small>{period.starts_on} — {period.ends_on}</small></span><b className={period.status === "open" ? "period-open" : "period-closed"}>{period.status === "open" ? tr("مفتوحة") : tr("مغلقة")}</b>{period.status === "open" && canManagePeriods ? <button type="button" className="period-action" disabled={creating} onClick={() => void closePeriod(period.id)}>{tr("إقفال")}</button> : period.status !== "open" && canManagePeriods ? <button type="button" className="period-action" onClick={() => setReopenPeriodId(period.id)}>{tr("إعادة فتح")}</button> : null}</div>) : <div className="mini-empty">{tr("لا توجد فترات محاسبية مسجلة.")}</div>}
            {reopenPeriodId && canManagePeriods && <form className="reopen-form" onSubmit={reopenPeriod}><label>{tr("سبب إعادة فتح الفترة")}<input value={reopenReason} onChange={e => setReopenReason(e.target.value)} minLength={10} maxLength={500} required placeholder={tr("اكتب سبباً موثقاً (10 أحرف على الأقل)")} /></label><div><button className="primary-button" disabled={creating || reopenReason.trim().length < 10}>{tr("تأكيد إعادة الفتح")}</button><button type="button" className="outline-button" onClick={() => setReopenPeriodId("")}>{tr("إلغاء")}</button></div></form>}
            {canManageAccounting && <form className="account-create" onSubmit={createPeriod}>
              <h3>{tr("إنشاء فترة مالية")}</h3>
              <div className="period-form-grid"><input value={periodName} onChange={e => setPeriodName(e.target.value)} required placeholder={tr("اسم الفترة")} /><input type="date" value={periodStart} onChange={e => setPeriodStart(e.target.value)} required /><input type="date" value={periodEnd} onChange={e => setPeriodEnd(e.target.value)} required /><button className="primary-button" disabled={creating}>{creating ? "..." : tr("إضافة الفترة")}</button></div>
            </form>}
          </div>
          <div className="company-panel">
            <div className="section-heading compact"><div><h3>{tr("مسودة قيد يومية")}</h3><p>{tr("المسودة لا تُرحّل تلقائياً")}</p></div></div>
            {!canManageAccounting ? <div className="mini-empty">{tr("صلاحية المحاسب أو المسؤول مطلوبة لإنشاء القيود.")}</div> : !periods.some(p => p.status === "open") || accounts.length < 2 ? <div className="mini-empty">{tr("يلزم وجود فترة مفتوحة وحسابين على الأقل لإنشاء قيد.")}</div> : <form className="journal-form" onSubmit={createDraft}>
              <label>{tr("الفترة")}<select value={selectedPeriod} onChange={e => { setSelectedPeriod(e.target.value); setJournalCsvDrafts([]); setJournalCsvName(""); setJournalCsvPeriodId(""); setJournalCsvInputKey(value => value + 1); }} required>{periods.filter(p => p.status === "open").map(p => <option key={p.id} value={p.id}>{p.name}</option>)}</select></label>
              <label>{tr("تاريخ القيد")}<input type="date" value={entryDate} onChange={e => setEntryDate(e.target.value)} required /></label>
              <label>{tr("البيان")}<input value={entryDescription} onChange={e => setEntryDescription(e.target.value)} required placeholder={tr("وصف العملية المحاسبية")} /></label>
              {journalLines.map((line, index) => <div className="journal-line" key={index}>
                <strong>{tr("السطر ")}{index + 1}</strong>
                <select aria-label={tr("حساب السطر ") + (index + 1)} value={line.accountId} onChange={e => updateJournalLine(index, { accountId: e.target.value })}>{accounts.map(a => <option key={a.id} value={a.id}>{a.code} - {a.name}</option>)}</select>
                <input aria-label={tr("مدين السطر ") + (index + 1)} type="number" min="0" step="0.0001" value={line.debit} onChange={e => updateJournalLine(index, { debit: e.target.value, credit: e.target.value === "0" ? line.credit : "0" })} />
                <input aria-label={tr("دائن السطر ") + (index + 1)} type="number" min="0" step="0.0001" value={line.credit} onChange={e => updateJournalLine(index, { credit: e.target.value, debit: e.target.value === "0" ? line.debit : "0" })} />
                <button type="button" className="outline-button" disabled={journalLines.length <= 2} onClick={() => removeJournalLine(index)} aria-label={tr("حذف السطر ") + (index + 1)}>{tr("حذف")}</button>
              </div>)}
              <button type="button" className="outline-button" disabled={journalLines.length >= 500} onClick={addJournalLine}>{tr("+ إضافة سطر")}</button>
              <p className="field-hint">{tr("إجمالي المدين: ")}{formatJournalUnits(debitUnits)}{tr(" · إجمالي الدائن: ")}{formatJournalUnits(creditUnits)} — {journalBalanced ? tr("القيد متوازن وجاهز للحفظ كمسودة") : tr("أدخل قيمة واحدة لكل سطر واجعل الطرفين متساويين.")}</p>
              <button className="primary-button" disabled={creating || !entryDate || !journalBalanced}>{creating ? tr("جارٍ الحفظ...") : tr("حفظ كمسودة")}</button>
            </form>}
            <div className="import-panel">
              <h3>{tr("استيراد قيود من CSV")}</h3>
              <p className="field-hint">{tr("الأعمدة بالترتيب: reference, entry_date, description, account_code, debit, credit. كل reference يجمع سطور قيد واحد؛ ثبّت التاريخ والبيان، واستخدم أكواد حسابات الشركة. تتم مراجعة التوازن قبل الإرسال، والاستيراد ينشئ مسودات فقط.")}</p>
              <div className="import-actions">
                <input key={journalCsvInputKey} type="file" accept=".csv,text/csv" aria-label={tr("ملف قيود CSV")} onChange={event => void previewJournalCsv(event.target.files?.[0] || null)} />
                <button type="button" className="outline-button" onClick={() => exportCsv("accountant-ai-journal-template.csv", ["reference", "entry_date", "description", "account_code", "debit", "credit"], [])}>{tr("تنزيل نموذج CSV")}</button>
              </div>
              {journalCsvDrafts.length > 0 && <>
                <p className="field-hint" role="status">{tr("تمت معاينة ")}{journalCsvDrafts.length}{tr(" قيداً و")}{journalCsvDrafts.reduce((sum, draft) => sum + draft.lines.length, 0)}{tr(" سطراً في ")}{journalCsvName}{tr(". إجمالي قيمة القيود: ")}{formatJournalUnits(journalCsvDrafts.reduce((sum, draft) => sum + (csvAmountUnits(draft.total) ?? BigInt(0)), BigInt(0)))}.</p>
                <div className="csv-preview">{journalCsvDrafts.map(draft => <div className="csv-preview-row" key={draft.reference}><span><strong>{draft.reference}</strong><small>{draft.entryDate} · {draft.description}</small></span><b>{draft.lines.length}{tr(" سطر · ")}{draft.total}</b></div>)}</div>
              </>}
              <button type="button" className="primary-button" disabled={journalCsvLoading || !journalCsvDrafts.length || !canManageAccounting} onClick={() => void importJournalCsv()}>{journalCsvLoading ? tr("جارٍ إنشاء المسودات...") : tr("استيراد المسودات المعاينة")}</button>
            </div>
            {lastDraft && <p className="success-message" role="status">{lastDraft}</p>}
          </div>
        </div>
      </section>}
      {!loading && selectedCompany && <section className="accounting-workspace">
        <div className="section-heading"><div><h2>{tr("مراجعة القيود اليومية")}</h2><p>{tr("الاعتماد والترحيل يتمان كخطوتين منفصلتين")}</p></div><span className="count">{journalEntries.length}{tr(" قيد")}</span></div>
        <div className="company-panel journal-queue">
          {journalEntries.length ? journalEntries.map(entry => <div className="journal-entry-row" key={entry.id}>
            <div><strong>{entry.entry_number ? tr("قيد #") + entry.entry_number : tr("مسودة")}</strong><small>{entry.entry_date} · {entry.description}</small></div>
            <span className={"journal-status status-" + entry.status}>{entry.status === "draft" ? tr("مسودة") : entry.status === "approved" ? tr("معتمد") : entry.status === "posted" ? tr("مرحّل") : tr("معكوس")}</span>
            {entry.status === "draft" && canApproveEntries && entry.created_by !== currentUserId && <button type="button" disabled={creating} onClick={() => void journalAction(entry.id, "approve")}>{tr("اعتماد")}</button>}{entry.status === "draft" && entry.created_by === currentUserId && <small>{tr("لا يمكنك اعتماد قيد أنشأته بنفسك")}</small>}{entry.status === "draft" && !canApproveEntries && <small>{tr("لا تملك صلاحية الاعتماد")}</small>}
            {entry.status === "approved" && canPostEntries && <button type="button" disabled={creating} onClick={() => void journalAction(entry.id, "post")}>{tr("ترحيل")}</button>}{entry.status === "approved" && !canPostEntries && <small>{tr("لا تملك صلاحية الترحيل")}</small>}
            {entry.status === "posted" && canManageAccounting && <button type="button" disabled={creating} onClick={() => setReverseEntryId(entry.id)}>{tr("إنشاء عكس")}</button>}
          </div>) : <div className="mini-empty">{tr("لا توجد قيود مسجلة لهذه الشركة بعد.")}</div>}
        </div>
        {reverseEntryId && <form className="company-panel reversal-form" onSubmit={createReversal}>
          <h3>{tr("إنشاء قيد عكسي")}</h3>
          <p className="field-hint">{tr("سيتم إنشاء مسودة عكسية مرتبطة بالقيد الأصلي. الاعتماد والترحيل يظلان خطوتين منفصلتين.")}</p>
          <label>{tr("الفترة المفتوحة")}<select value={selectedPeriod} onChange={e => setSelectedPeriod(e.target.value)} required>{periods.filter(p => p.status === "open").map(p => <option key={p.id} value={p.id}>{p.name}</option>)}</select></label>
          <label>{tr("تاريخ العكس")}<input type="date" value={reversalDate} onChange={e => setReversalDate(e.target.value)} required /></label>
          <label>{tr("البيان (اختياري)")}<input value={reversalDescription} onChange={e => setReversalDescription(e.target.value)} placeholder={tr("سبب أو وصف العكس")} /></label>
          <div className="reversal-actions"><button className="primary-button" disabled={creating || !periods.some(p => p.status === "open") || !reversalDate}>{tr("إنشاء المسودة العكسية")}</button><button type="button" className="outline-button" onClick={() => setReverseEntryId("")}>{tr("إلغاء")}</button></div>
        </form>}
      </section>}
      {!loading && selectedCompany && <section id="reports" className="accounting-workspace">
        <div className="section-heading"><div><h2>{tr("القوائم المالية")}</h2><p>{tr("تقارير مستخرجة من القيود المرحلة فقط")}</p></div></div>
        <div className="accounting-grid">
          <div className="company-panel">
            <h3 className="report-title">{tr("قائمة الدخل")}</h3>
            <form className="report-filter" onSubmit={runIncomeReport}>
              <label>{tr("من تاريخ")}<input type="date" value={incomeStart} onChange={e => setIncomeStart(e.target.value)} required /></label>
              <label>{tr("إلى تاريخ")}<input type="date" value={incomeEnd} onChange={e => setIncomeEnd(e.target.value)} required /></label>
              <button className="primary-button">{tr("عرض التقرير")}</button>
            </form>
            {incomeReport && <><div className="report-results"><div><span>{tr("الإيرادات")}</span><b>{incomeReport.total_revenue}</b></div><div><span>{tr("المصروفات")}</span><b>{incomeReport.total_expenses}</b></div><div className="report-net"><span>{tr("صافي الربح / (الخسارة)")}</span><b>{incomeReport.net_income}</b></div></div>{incomeReport.accounts.length > 0 && <div className="account-table"><div className="account-table-head"><span>{tr("الكود")}</span><span>{tr("الحساب")}</span><span>{tr("القيمة")}</span></div>{incomeReport.accounts.map(account => <div className="account-table-row" key={account.account_id || account.account_code}><strong>{account.account_code}</strong><span>{account.account_name}</span><b>{account.amount}</b></div>)}</div>}<button type="button" className="outline-button" onClick={() => exportCsv("income-statement.csv", [tr("كود الحساب"), tr("اسم الحساب"), tr("النوع"), tr("القيمة")], [...incomeReport.accounts.map(account => [account.account_code, account.account_name, account.account_type, account.amount]), ["", tr("الإيرادات"), "", incomeReport.total_revenue], ["", tr("المصروفات"), "", incomeReport.total_expenses], ["", tr("صافي الربح أو الخسارة"), "", incomeReport.net_income]])}>{tr("تصدير قائمة الدخل CSV")}</button></>}
          </div>
          <div className="company-panel">
            <h3 className="report-title">{tr("الميزانية العمومية")}</h3>
            <form className="report-filter" onSubmit={runBalanceReport}>
              <label>{tr("كما في تاريخ")}<input type="date" value={balanceDate} onChange={e => setBalanceDate(e.target.value)} required /></label>
              <button className="primary-button">{tr("عرض التقرير")}</button>
            </form>
            {balanceReport && <><div className="report-results"><div><span>{tr("إجمالي الأصول")}</span><b>{balanceReport.total_assets}</b></div><div><span>{tr("إجمالي الالتزامات")}</span><b>{balanceReport.total_liabilities}</b></div><div><span>{tr("إجمالي حقوق الملكية")}</span><b>{balanceReport.total_equity}</b></div><div><span>{tr("الالتزامات وحقوق الملكية")}</span><b>{balanceReport.liabilities_and_equity}</b></div><div className="report-net"><span>{tr("فرق المعادلة المحاسبية")}</span><b>{balanceReport.balance_difference}</b></div></div>{balanceReport.accounts.length > 0 && <div className="account-table"><div className="account-table-head"><span>{tr("الكود")}</span><span>{tr("الحساب")}</span><span>{tr("القيمة")}</span></div>{balanceReport.accounts.map(account => <div className="account-table-row" key={account.account_id || account.account_code}><strong>{account.account_code}</strong><span>{statementAccountLabel(account)}</span><b>{account.amount}</b></div>)}</div>}<button type="button" className="outline-button" onClick={() => exportCsv("balance-sheet.csv", [tr("كود الحساب"), tr("اسم الحساب"), tr("النوع"), tr("القيمة")], [...balanceReport.accounts.map(account => [account.account_code, statementAccountLabel(account), account.account_type, account.amount]), ["", tr("إجمالي الأصول"), "", balanceReport.total_assets], ["", tr("إجمالي الالتزامات"), "", balanceReport.total_liabilities], ["", tr("إجمالي حقوق الملكية"), "", balanceReport.total_equity], ["", tr("الالتزامات وحقوق الملكية"), "", balanceReport.liabilities_and_equity], ["", tr("فرق المعادلة المحاسبية"), "", balanceReport.balance_difference]])}>{tr("تصدير الميزانية CSV")}</button></>}
          </div>
        </div>
      </section>}
      {!loading && <form className="create-org" onSubmit={createOrganization}><label>{tr("إنشاء مؤسسة جديدة")}</label><div><input value={orgName} onChange={e => setOrgName(e.target.value)} minLength={2} required placeholder={tr("مثال: شركة النور للاستثمار")} /><button className="primary-button" disabled={creating}>{creating ? tr("جارٍ الإنشاء...") : tr("إنشاء مؤسسة")}</button></div></form>}
      <footer>ACCOUNTANT AI <span>·</span>{tr(" منصة قيد التطوير — لا تستخدم بيانات مالية حقيقية حالياً")}</footer>
    </section>
  </main>;
}
