"use client";

import { useCallback, useEffect, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string; base_currency: string };
type Partner = { id: string; partner_code: string; partner_type: "customer" | "supplier" | "both"; legal_name: string; currency: string };
type Account = { id: string; code: string; name: string; account_type: string; is_active: boolean };
type Invoice = { id: string; partner_id: string; document_type: "sales_invoice" | "purchase_bill"; document_number: string; document_date: string; due_date: string | null; currency: string; external_reference?: string | null; notes?: string | null; status: string; subtotal_amount: string; tax_total_amount: string; total_amount: string; tax_calculated_at: string | null; approved_by: string | null; approved_at: string | null; journal_entry_id: string | null; commercial_invoice_lines?: { id: string; line_number: number; account_id: string; description: string; quantity: string; unit_price: string; tax_code_id: string | null; tax_amount: string }[] };

const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";
type TaxCode = { id: string; code: string; name: string; tax_type: "output" | "input" | "both"; tax_category: string; rate_percent: string; effective_from: string; effective_to: string | null; is_active: boolean };
type Line = { account_id: string; description: string; quantity: string; unit_price: string; tax_code_id: string };
type InventoryItem = { id: string; sku: string; name: string; unit_of_measure: string };
type EtaProfile = { branch_code: string; status: string };
type PreflightResult = { preflight: { valid: boolean; document_type_version: string; schema_sha256: string; preflight_run_id: string; document_sha256: string; errors: unknown[] }; document: Record<string, unknown> | null };
type PreflightRun = { id: string; schema_id: string; schema_sha256: string; issue_time: string; result_status: "valid" | "invalid"; document_sha256: string; validation_errors: unknown[]; created_at: string };

export default function CommercialInvoicesPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [partners, setPartners] = useState<Partner[]>([]);
  const [accounts, setAccounts] = useState<Account[]>([]);
  const [taxCodes, setTaxCodes] = useState<TaxCode[]>([]);
  const [invoices, setInvoices] = useState<Invoice[]>([]);
  const [organizationId, setOrganizationId] = useState("");
  const [companyId, setCompanyId] = useState("");
  const [token, setToken] = useState("");
  const [documentType, setDocumentType] = useState<"sales_invoice" | "purchase_bill">("sales_invoice");
  const [partnerId, setPartnerId] = useState("");
  const [documentNumber, setDocumentNumber] = useState("");
  const [externalReference, setExternalReference] = useState("");
  const [editingInvoiceId, setEditingInvoiceId] = useState<string | null>(null);
  const [documentDate, setDocumentDate] = useState(new Date().toISOString().slice(0, 10));
  const [dueDate, setDueDate] = useState("");
  const [currency, setCurrency] = useState("EGP");
  const [notes, setNotes] = useState("");
  const [lines, setLines] = useState<Line[]>([{ account_id: "", description: "", quantity: "1", unit_price: "0", tax_code_id: "" }]);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [inventoryItems, setInventoryItems] = useState<InventoryItem[]>([]);
  const [approvedEtaItemIds, setApprovedEtaItemIds] = useState<string[]>([]);
  const [etaProfiles, setEtaProfiles] = useState<EtaProfile[]>([]);
  const [preflightInvoice, setPreflightInvoice] = useState<Invoice | null>(null);
  const [preflightItemMappings, setPreflightItemMappings] = useState<{ line_id: string; item_id: string }[]>([]);
  const [preflightIssueTime, setPreflightIssueTime] = useState("");
  const [preflightBranchCode, setPreflightBranchCode] = useState("");
  const [preflightResult, setPreflightResult] = useState<PreflightResult | null>(null);
  const [preflightHistory, setPreflightHistory] = useState<PreflightRun[]>([]);
  const [preflightHistoryLoading, setPreflightHistoryLoading] = useState(false);

  const request = useCallback(async (path: string, init: RequestInit = {}) => {
    const response = await fetch(API + path, {
      ...init,
      headers: { Authorization: "Bearer " + token, "Content-Type": "application/json", ...(init.headers || {}) },
      cache: "no-store",
    });
    const body = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(typeof body.detail === "string" ? body.detail : "تعذر تنفيذ الطلب");
    return body;
  }, [token]);

  const loadInvoices = useCallback(async () => {
    if (!companyId || !token) return;
    const result = await request("/v1/companies/" + companyId + "/commercial-invoices");
    setInvoices(result.commercial_invoices || []);
  }, [companyId, request, token]);

  useEffect(() => {
    let active = true;
    async function initialize() {
      try {
        const { data } = await createClient().auth.getSession();
        if (!data.session) { window.location.href = "/login"; return; }
        if (!active) return;
        setToken(data.session.access_token);
        const response = await fetch(API + "/v1/organizations", {
          headers: { Authorization: "Bearer " + data.session.access_token },
        });
        const body = await response.json();
        if (!response.ok) throw new Error("تعذر تحميل المؤسسات");
        const rows: Organization[] = body.organizations || [];
        if (active) { setOrganizations(rows); setOrganizationId(rows[0]?.organization_id || ""); }
      } catch (e) {
        if (active) setError(e instanceof Error ? e.message : "تعذر تحميل البيانات");
      } finally {
        if (active) setLoading(false);
      }
    }
    void initialize();
    return () => { active = false; };
  }, []);

  useEffect(() => {
    if (!organizationId || !token) return;
    let active = true;
    void request("/v1/organizations/" + organizationId + "/companies").then(result => {
      if (!active) return;
      const rows: Company[] = result.companies || [];
      setCompanies(rows);
      setCompanyId(rows[0]?.id || "");
    }).catch(e => { if (active) setError(e instanceof Error ? e.message : "تعذر تحميل الشركات"); });
    return () => { active = false; };
  }, [organizationId, request, token]);

  useEffect(() => {
    if (!companyId || !token) { setPartners([]); setAccounts([]); setTaxCodes([]); setInvoices([]); setInventoryItems([]); setApprovedEtaItemIds([]); setEtaProfiles([]); setPreflightInvoice(null); setPreflightResult(null); return; }
    let active = true;
    async function load() {
      try {
        const [partnerResult, accountResult, taxResult, etaOptionsResult, etaMasterResult, invoiceResult] = await Promise.all([
          request("/v1/companies/" + companyId + "/business-partners?partner_type=" + (documentType === "sales_invoice" ? "customer" : "supplier") + "&active_only=true"),
          request("/v1/companies/" + companyId + "/accounts"),
          request("/v1/companies/" + companyId + "/tax-codes"),
          request("/v1/companies/" + companyId + "/eta/master-data/options"),
          request("/v1/companies/" + companyId + "/eta/master-data"),
          request("/v1/companies/" + companyId + "/commercial-invoices"),
        ]);
        if (!active) return;
        setPartners(partnerResult.business_partners || []);
        setAccounts((accountResult.accounts || []).filter((a: Account) => a.is_active));
        setTaxCodes((taxResult.tax_codes || []) as TaxCode[]);
        setInventoryItems((etaOptionsResult.options?.items || []) as InventoryItem[]);
        setApprovedEtaItemIds((etaMasterResult.eta_master_data?.item_mappings || [])
          .filter((mapping: { status: string }) => mapping.status === "approved")
          .map((mapping: { item_id: string }) => mapping.item_id));
        const profiles = (etaMasterResult.eta_master_data?.company_profiles || [])
          .filter((profile: EtaProfile) => profile.status === "approved") as EtaProfile[];
        setEtaProfiles(profiles);
        setPreflightBranchCode(profiles.length === 1 ? profiles[0].branch_code : "");
        if (!editingInvoiceId) setPartnerId("");
        setInvoices(invoiceResult.commercial_invoices || []);
      } catch (e) {
        if (active) setError(e instanceof Error ? e.message : "تعذر تحميل بيانات الشركة");
      }
    }
    void load();
    return () => { active = false; };
  }, [companyId, documentType, editingInvoiceId, request, token]);

  useEffect(() => {
    const partner = partners.find(p => p.id === partnerId);
    if (partner) setCurrency(partner.currency);
  }, [partnerId, partners]);

  const eligibleAccounts = accounts.filter(a =>
    documentType === "sales_invoice" ? a.account_type === "revenue" : ["expense", "asset"].includes(a.account_type)
  );
  const eligibleTaxCodes = taxCodes.filter(t =>
    t.is_active && t.effective_from <= documentDate &&
    (!t.effective_to || t.effective_to >= documentDate) &&
    t.tax_category !== "reverse_charge" &&
    (documentType === "sales_invoice" ? ["output", "both"].includes(t.tax_type) : ["input", "both"].includes(t.tax_type))
  );

  async function submit(event: FormEvent) {
    event.preventDefault();
    if (!organizationId || !companyId || !partnerId) return;
    if (taxCodes.length > 0 && (eligibleTaxCodes.length === 0 || lines.some(line => !eligibleTaxCodes.some(code => code.id === line.tax_code_id)))) {
      setError("اختر كودًا ضريبيًا ساريًا ومناسبًا لكل بند قبل حفظ الفاتورة.");
      return;
    }
    const submittedLineTaxCodes = lines.map(line => line.tax_code_id);
    setSaving(true); setError(""); setNotice("");
    try {
      const body = {
        partner_id: partnerId,
        document_number: documentNumber,
        document_date: documentDate,
        due_date: dueDate || null,
        currency,
        external_reference: externalReference || null,
        notes: notes || null,
        lines: lines.map(line => ({ ...line, quantity: line.quantity, unit_price: line.unit_price })),
      };
      const result = editingInvoiceId
        ? await request("/v1/organizations/" + organizationId + "/companies/" + companyId + "/commercial-invoices/" + editingInvoiceId, {
            method: "PUT",
            body: JSON.stringify(body),
          })
        : await request("/v1/organizations/" + organizationId + "/companies/" + companyId + "/commercial-invoices", {
            method: "POST",
            body: JSON.stringify({ ...body, document_type: documentType }),
          });
      let taxWasApplied = false;
      const invoiceId = result.commercial_invoice?.invoice_id;
      if (taxCodes.length > 0 && invoiceId) {
        const listResult = await request("/v1/companies/" + companyId + "/commercial-invoices");
        const savedInvoice = (listResult.commercial_invoices || []).find((item: Invoice) => item.id === invoiceId);
        const savedLines = [...(savedInvoice?.commercial_invoice_lines || [])].sort((a, b) => a.line_number - b.line_number);
        if (savedLines.length !== submittedLineTaxCodes.length || savedLines.some(line => !line.id)) {
          throw new Error("تعذر مطابقة بنود المسودة المحفوظة بالأكواد الضريبية.");
        }
        await request("/v1/companies/" + companyId + "/commercial-invoices/" + invoiceId + "/tax", {
          method: "POST",
          body: JSON.stringify({ lines: savedLines.map((line, index) => ({ line_id: line.id, tax_code_id: submittedLineTaxCodes[index] })) }),
        });
        taxWasApplied = true;
      }
      setNotice(editingInvoiceId
        ? (taxWasApplied ? "تم تحديث المسودة وحساب الضريبة وحفظ سجل التدقيق. لم يتم إنشاء قيد أو ترحيل أي مبلغ." : "تم تحديث المسودة وحفظ سجل التعديلات. لم يتم إنشاء قيد أو ترحيل أي مبلغ.")
        : (taxWasApplied ? "تم إنشاء المسودة وحساب الضريبة. لم يتم إنشاء قيد أو ترحيل أي مبلغ." : "تم إنشاء المسودة بنجاح. لم يتم إنشاء قيد أو ترحيل أي مبلغ."));
      setEditingInvoiceId(null);
      setDocumentNumber(""); setExternalReference(""); setNotes("");
      setDueDate("");
      setLines([{ account_id: "", description: "", quantity: "1", unit_price: "0", tax_code_id: "" }]);
      await loadInvoices();
      if (result.journal_posted !== false) setNotice("تحقق من حالة المستند قبل أي إجراء لاحق.");
    } catch (e) {
      setError(e instanceof Error ? e.message : "تعذر حفظ المسودة");
    } finally {
      setSaving(false);
    }
  }

  function editInvoice(invoice: Invoice) {
    if (invoice.status !== "draft" || !invoice.commercial_invoice_lines?.length) {
      setError("تعذر تحميل بنود المسودة أو أن المستند لم يعد قابلًا للتعديل.");
      return;
    }
    setEditingInvoiceId(invoice.id);
    setDocumentType(invoice.document_type);
    setPartnerId(invoice.partner_id);
    setDocumentNumber(invoice.document_number);
    setDocumentDate(invoice.document_date);
    setDueDate(invoice.due_date || "");
    setCurrency(invoice.currency);
    setExternalReference(invoice.external_reference || "");
    setNotes(invoice.notes || "");
    setLines(invoice.commercial_invoice_lines.map(line => ({
      account_id: line.account_id,
      description: line.description,
      quantity: String(line.quantity),
      unit_price: String(line.unit_price),
      tax_code_id: line.tax_code_id || "",
    })));
    setError("");
    setNotice("أنت تعدّل مسودة فقط. لا يمكن تعديل فاتورة معتمدة أو ملغاة أو مرتبطة بقيد.");
    window.scrollTo({ top: 0, behavior: "smooth" });
  }

  function cancelEditing() {
    setEditingInvoiceId(null);
    setDocumentNumber(""); setExternalReference(""); setNotes(""); setDueDate("");
    setLines([{ account_id: "", description: "", quantity: "1", unit_price: "0", tax_code_id: "" }]);
    setNotice("تم إلغاء وضع التعديل.");
  }


  useEffect(() => {
    if (!preflightInvoice || !companyId || !token) {
      setPreflightHistory([]);
      setPreflightHistoryLoading(false);
      return;
    }
    let active = true;
    setPreflightHistoryLoading(true);
    void request(
      "/v1/companies/" + companyId + "/commercial-invoices/" + preflightInvoice.id + "/eta-preflight-runs?limit=50",
    ).then(result => {
      if (active) setPreflightHistory((result.preflight_runs || []) as PreflightRun[]);
    }).catch(e => {
      if (active) setError(e instanceof Error ? e.message : "تعذر تحميل سجل فحوص ETA");
    }).finally(() => {
      if (active) setPreflightHistoryLoading(false);
    });
    return () => { active = false; };
  }, [preflightInvoice?.id, companyId, request, token]);

  function startEtaPreflight(invoice: Invoice) {
    const invoiceLines = invoice.commercial_invoice_lines || [];
    if (!invoiceLines.length) {
      setError("لا يمكن فحص الفاتورة لأن بنودها غير متاحة.");
      return;
    }
    setPreflightInvoice(invoice);
    setPreflightItemMappings(invoiceLines.map(line => ({ line_id: line.id, item_id: "" })));
    setPreflightIssueTime("");
    setPreflightResult(null);
    setPreflightHistory([]);
    setError("");
    setNotice("اختر الصنف المقابل لكل بند وحدد وقت الإصدار الفعلي بتوقيت جهازك؛ سيُحوّل إلى UTC قبل الفحص.");
  }

  async function submitEtaPreflight() {
    if (!preflightInvoice || !preflightIssueTime) {
      setError("حدد وقت الإصدار قبل تشغيل الفحص.");
      return;
    }
    if (preflightItemMappings.some(mapping => !mapping.item_id)) {
      setError("اختر صنفًا معتمد الربط لكل بند.");
      return;
    }
    const issueDate = new Date(preflightIssueTime);
    if (!Number.isFinite(issueDate.getTime())) {
      setError("وقت الإصدار غير صالح.");
      return;
    }
    setSaving(true); setError(""); setPreflightResult(null);
    try {
      const result = await request(
        "/v1/companies/" + companyId + "/commercial-invoices/" + preflightInvoice.id + "/eta-preflight",
        {
          method: "POST",
          body: JSON.stringify({
            date_time_issued: issueDate.toISOString(),
            branch_code: preflightBranchCode || null,
            line_item_mappings: preflightItemMappings,
          }),
        },
      );
      setPreflightResult(result as PreflightResult);
      setNotice(result.preflight?.valid
        ? "نجح الفحص الفني وفق مخطط ETA المحفوظ. المستند ما زال غير موقّع وغير مُرسل."
        : "اكتمل الفحص وظهرت ملاحظات من مخطط ETA؛ راجع الأخطاء قبل أي خطوة لاحقة.");
    } catch (e) {
      setError(e instanceof Error ? e.message : "تعذر فحص الفاتورة مع ETA");
    } finally {
      setSaving(false);
    }
  }

  async function voidInvoice(invoice: Invoice) {
    const reason = window.prompt("اكتب سبب إلغاء المسودة (من 5 إلى 500 حرف):");
    if (reason === null) return;
    if (reason.trim().length < 5 || reason.trim().length > 500) {
      setError("سبب الإلغاء يجب أن يكون بين 5 و500 حرف.");
      return;
    }
    setSaving(true); setError(""); setNotice("");
    try {
      await request("/v1/companies/" + companyId + "/commercial-invoices/" + invoice.id + "/void", {
        method: "POST",
        body: JSON.stringify({ reason: reason.trim() }),
      });
      setNotice("تم إلغاء المسودة مع حفظ السبب في سجل التدقيق. لا يمكن إلغاء فاتورة معتمدة أو مرتبطة بقيد.");
      await loadInvoices();
    } catch (e) {
      setError(e instanceof Error ? e.message : "تعذر إلغاء المسودة");
    } finally {
      setSaving(false);
    }
  }

  async function approveInvoice(invoice: Invoice) {
    setSaving(true); setError(""); setNotice("");
    try {
      await request("/v1/companies/" + companyId + "/commercial-invoices/" + invoice.id + "/approve", { method: "POST" });
      setNotice("تم اعتماد الفاتورة. لم يتم إنشاء قيد أو ترحيل أي مبلغ.");
      await loadInvoices();
    } catch (e) {
      setError(e instanceof Error ? e.message : "تعذر اعتماد الفاتورة");
    } finally {
      setSaving(false);
    }
  }

  async function createJournalDraft(invoice: Invoice) {
    setSaving(true); setError(""); setNotice("");
    try {
      const result = await request("/v1/companies/" + companyId + "/commercial-invoices/" + invoice.id + "/journal-draft", { method: "POST" });
      setNotice("تم إنشاء مسودة القيد المرتبطة بالفاتورة. يلزم اعتماد القيد وترحيله عبر دورة القيود المعتادة.");
      if (result.journal_posted !== false) setNotice("راجع حالة القيد يدويًا قبل أي إجراء آخر.");
      await loadInvoices();
    } catch (e) {
      setError(e instanceof Error ? e.message : "تعذر إنشاء مسودة القيد");
    } finally {
      setSaving(false);
    }
  }

  const invoiceStatus = (invoice: Invoice) => {
    if (invoice.status === "approved") return "معتمدة · بانتظار مسودة القيد";
    if (invoice.status === "journal_draft_created") return "تم إنشاء مسودة القيد";
    if (invoice.status === "voided") return "ملغاة";
    return "مسودة";
  };

  const formatAmount = (value: string, code: string) => {
    const n = Number(value);
    return Number.isFinite(n) ? new Intl.NumberFormat("ar-EG", { style: "currency", currency: code, maximumFractionDigits: 4 }).format(n) : value;
  };

  return <main className="ci-shell" dir="rtl">
    <header className="ci-header">
      <div><a href="/dashboard" className="ci-back">← العودة للوحة التحكم</a><p className="ci-eyebrow">ACCOUNTANT AI · SALES & PURCHASES</p><h1>فواتير المبيعات والمشتريات</h1><p>إنشاء ومراجعة المسودات قبل اعتمادها محاسبيًا.</p></div>
      <span className="ci-dev">بيئة تطوير</span>
    </header>
    <div className="ci-warning"><strong>مسودات فقط:</strong> تحسب ضريبة البنود من أكواد الشركة السارية عند توافرها. لا تنشئ الشاشة قيدًا يوميًا أو ترحيلًا تلقائيًا، ولا ترسل الفواتير إلى ETA. استخدم بيانات تجريبية فقط.</div>
    {error && <div className="ci-error" role="alert">{error}</div>}
    {notice && <div className="ci-notice" role="status">{notice}</div>}
    {loading ? <p>جارٍ تحميل البيانات...</p> : <>
      <section className="ci-panel ci-selectors">
        <label>المؤسسة<select value={organizationId} onChange={e => setOrganizationId(e.target.value)}>{organizations.map(o => <option key={o.organization_id} value={o.organization_id}>{o.organizations?.name || o.organization_id}</option>)}</select></label>
        <label>الشركة<select value={companyId} onChange={e => setCompanyId(e.target.value)}>{companies.map(c => <option key={c.id} value={c.id}>{c.legal_name} · {c.base_currency}</option>)}</select></label>
      </section>
      <section className="ci-panel">
        <h2>{editingInvoiceId ? "تعديل مسودة الفاتورة" : "إنشاء مسودة جديدة"}</h2>
        <form className="ci-form" onSubmit={submit}>
          <label>نوع المستند<select disabled={Boolean(editingInvoiceId)} value={documentType} onChange={e => { setDocumentType(e.target.value as typeof documentType); setPartnerId(""); setLines([{ account_id: "", description: "", quantity: "1", unit_price: "0", tax_code_id: "" }]); }}><option value="sales_invoice">فاتورة مبيعات</option><option value="purchase_bill">فاتورة مشتريات</option></select></label>
          <label>العميل / المورد<select required value={partnerId} onChange={e => setPartnerId(e.target.value)}><option value="">اختر الطرف التجاري</option>{partners.map(p => <option key={p.id} value={p.id}>{p.partner_code} · {p.legal_name} ({p.currency})</option>)}</select></label>
          <label>رقم المستند<input required maxLength={80} value={documentNumber} onChange={e => setDocumentNumber(e.target.value)} /></label>
          <label>تاريخ المستند<input required type="date" value={documentDate} onChange={e => setDocumentDate(e.target.value)} /></label>
          <label>المرجع الخارجي<input maxLength={120} value={externalReference} onChange={e => setExternalReference(e.target.value)} /></label>
          <label>تاريخ الاستحقاق<input type="date" min={documentDate} value={dueDate} onChange={e => setDueDate(e.target.value)} /></label>
          <label>العملة<input required minLength={3} maxLength={3} pattern="[A-Za-z]{3}" value={currency} readOnly aria-readonly="true" /><small className="ci-hint">تُحدد تلقائيًا من عملة العميل أو المورد.</small></label>
          {taxCodes.length > 0 && <p className="ci-hint">تم إعداد أكواد ضريبية لهذه الشركة؛ يجب اختيار كود ساري لكل بند. الاحتساب العكسي غير مدعوم في هذه المرحلة.</p>}
          <div className="ci-lines-head"><h3>بنود المستند</h3><button type="button" className="ci-secondary" disabled={lines.length >= 20} onClick={() => setLines([...lines, { account_id: "", description: "", quantity: "1", unit_price: "0", tax_code_id: "" }])}>إضافة بند</button></div>
          {lines.map((line, index) => <div className="ci-line" key={index}>
            <strong>البند {index + 1}</strong>
            <label className="ci-wide">الحساب<select required value={line.account_id} onChange={e => setLines(lines.map((v,i) => i === index ? {...v,account_id:e.target.value} : v))}><option value="">اختر الحساب</option>{eligibleAccounts.map(a => <option key={a.id} value={a.id}>{a.code} · {a.name}</option>)}</select></label>
            <label className="ci-wide">البيان<input required maxLength={500} value={line.description} onChange={e => setLines(lines.map((v,i) => i === index ? {...v,description:e.target.value} : v))} /></label>
            <label>الكمية<input required type="number" min="0.0001" step="0.0001" value={line.quantity} onChange={e => setLines(lines.map((v,i) => i === index ? {...v,quantity:e.target.value} : v))} /></label>
            <label>سعر الوحدة<input required type="number" min="0" step="0.0001" value={line.unit_price} onChange={e => setLines(lines.map((v,i) => i === index ? {...v,unit_price:e.target.value} : v))} /></label>
            {taxCodes.length > 0 && <label className="ci-wide">كود الضريبة<select required value={line.tax_code_id} onChange={e => setLines(lines.map((v,i) => i === index ? {...v,tax_code_id:e.target.value} : v))}><option value="">اختر كودًا ضريبيًا</option>{eligibleTaxCodes.map(t => <option key={t.id} value={t.id}>{t.code} · {t.name} · {t.rate_percent}%</option>)}</select></label>}
            <button type="button" className="ci-remove" disabled={lines.length === 1} onClick={() => setLines(lines.filter((_,i) => i !== index))}>حذف البند</button>
          </div>)}
          <label className="ci-wide">ملاحظات<textarea maxLength={2000} rows={3} value={notes} onChange={e => setNotes(e.target.value)} /></label>
          <div className="ci-row-actions"><button className="ci-submit" disabled={saving || !companyId || !partnerId || !eligibleAccounts.length}>{saving ? "جارٍ الحفظ..." : editingInvoiceId ? "حفظ تعديلات المسودة" : "حفظ مسودة الفاتورة"}</button>{editingInvoiceId && <button type="button" className="ci-secondary" disabled={saving} onClick={cancelEditing}>إلغاء التعديل</button>}</div>
          {!eligibleAccounts.length && <p className="ci-hint">لا يوجد حساب نشط مناسب لهذا النوع. أضف حساب إيرادات للمبيعات أو مصروفات/أصول للمشتريات أولًا.</p>}
        </form>
      </section>
      <section className="ci-panel">
        <div className="ci-list-head"><div><h2>المسودات المسجلة</h2><p>{invoices.length} مستند</p></div><button type="button" className="ci-secondary" onClick={() => void loadInvoices()}>تحديث</button></div>
        {!invoices.length ? <p className="ci-empty">لا توجد مسودات لهذه الشركة.</p> : <div className="ci-table-wrap"><table><thead><tr><th>رقم المستند</th><th>النوع</th><th>التاريخ</th><th>الحالة</th><th>قبل الضريبة</th><th>الضريبة</th><th>الإجمالي</th><th>الإجراء</th></tr></thead><tbody>{invoices.map(invoice => <tr key={invoice.id}><td>{invoice.document_number}</td><td>{invoice.document_type === "sales_invoice" ? "مبيعات" : "مشتريات"}</td><td>{invoice.document_date}</td><td><span className="ci-status">{invoiceStatus(invoice)}</span>{invoice.journal_entry_id && <small className="ci-journal-id">قيد: {invoice.journal_entry_id}</small>}</td><td>{formatAmount(invoice.subtotal_amount || invoice.total_amount, invoice.currency)}</td><td>{formatAmount(invoice.tax_total_amount || "0", invoice.currency)}</td><td>{formatAmount(invoice.total_amount, invoice.currency)}</td><td>{invoice.status === "draft" ? <div className="ci-row-actions"><button type="button" className="ci-row-action" disabled={saving} onClick={() => editInvoice(invoice)}>تعديل</button><button type="button" className="ci-row-action" disabled={saving} onClick={() => void approveInvoice(invoice)}>اعتماد الفاتورة</button><button type="button" className="ci-remove" disabled={saving} onClick={() => void voidInvoice(invoice)}>إلغاء المسودة</button></div> : invoice.status === "approved" ? <div className="ci-row-actions"><button type="button" className="ci-row-action" disabled={saving} onClick={() => startEtaPreflight(invoice)}>فحص ETA</button><button type="button" className="ci-row-action" disabled={saving} onClick={() => void createJournalDraft(invoice)}>إنشاء مسودة القيد</button></div> : invoice.status === "journal_draft_created" ? <div className="ci-row-actions"><button type="button" className="ci-row-action" disabled={saving} onClick={() => startEtaPreflight(invoice)}>فحص ETA</button><span className="ci-complete">بانتظار اعتماد القيد</span></div> : <span className="ci-status">مغلقة بالإلغاء</span>}</td></tr>)}</tbody></table></div>}
      </section>

      {preflightInvoice && <section className="ci-panel">
        <div className="ci-list-head">
          <div><h2>فحص فاتورة مع ETA</h2><p>المستند {preflightInvoice.document_number} · فحص فقط دون توقيع أو إرسال.</p></div>
          <button type="button" className="ci-secondary" onClick={() => { setPreflightInvoice(null); setPreflightResult(null); }}>إغلاق</button>
        </div>
        <label>وقت إصدار الفاتورة الفعلي<input required type="datetime-local" value={preflightIssueTime} onChange={e => setPreflightIssueTime(e.target.value)} /><small className="ci-hint">أدخل الوقت الحقيقي المسجل للمستند. لا تتركه فارغًا ولا تستخدم وقتًا تقديريًا.</small></label>
        {etaProfiles.length > 1
          ? <label>فرع المُصدر<select required value={preflightBranchCode} onChange={e => setPreflightBranchCode(e.target.value)}><option value="">اختر فرعًا معتمدًا</option>{etaProfiles.map(profile => <option key={profile.branch_code} value={profile.branch_code}>{profile.branch_code}</option>)}</select></label>
          : <p className="ci-hint">فرع المُصدر: {etaProfiles[0]?.branch_code || "لا يوجد ملف مُصدر معتمد بعد"}</p>}
        <h3>ربط بنود الفاتورة بأصناف المخزون</h3>
        {preflightItemMappings.map((mapping, index) => {
          const invoiceLine = preflightInvoice.commercial_invoice_lines?.find(line => line.id === mapping.line_id);
          return <label key={mapping.line_id}>البند {invoiceLine?.line_number || index + 1} · {invoiceLine?.description || ""}
            <select required value={mapping.item_id} onChange={e => setPreflightItemMappings(current => current.map(row => row.line_id === mapping.line_id ? { ...row, item_id: e.target.value } : row))}>
              <option value="">اختر صنفًا له ربط ETA معتمد</option>
              {inventoryItems.filter(item => approvedEtaItemIds.includes(item.id)).map(item => <option key={item.id} value={item.id}>{item.sku} · {item.name} · {item.unit_of_measure}</option>)}
            </select>
          </label>;
        })}
        {!inventoryItems.some(item => approvedEtaItemIds.includes(item.id)) && <p className="ci-hint">لا توجد أصناف نشطة لها ربط ETA معتمد. أكمل إعداد واعتماد ربط الأصناف والوحدات أولًا.</p>}
        <div className="ci-row-actions"><button type="button" className="ci-submit" disabled={saving || !preflightIssueTime || !preflightItemMappings.length || preflightItemMappings.some(row => !row.item_id) || etaProfiles.length === 0 || (etaProfiles.length > 1 && !preflightBranchCode)} onClick={() => void submitEtaPreflight()}>{saving ? "جارٍ الفحص..." : "تشغيل فحص ETA"}</button></div>
        {preflightResult && <div className={preflightResult.preflight.valid ? "ci-notice" : "ci-error"} role="status">
          <strong>{preflightResult.preflight.valid ? "الفحص الفني ناجح" : "الفحص يحتاج مراجعة"}</strong>
          <p>إصدار المخطط: {preflightResult.preflight.document_type_version}</p><p>رقم سجل الفحص: {preflightResult.preflight.preflight_run_id}</p><p>بصمة المستند: {preflightResult.preflight.document_sha256}</p><p>بصمة مخطط ETA: {preflightResult.preflight.schema_sha256}</p>
          {preflightResult.preflight.errors?.length > 0 && <pre>{JSON.stringify(preflightResult.preflight.errors, null, 2)}</pre>}
          {preflightResult.document && <details><summary>عرض مستند ETA غير الموقّع</summary><pre>{JSON.stringify(preflightResult.document, null, 2)}</pre></details>}
        </div>}
        <div className="ci-list-head">
          <div><h3>سجل الفحوص السابقة</h3><p>آخر 50 عملية فحص محفوظة لهذه الفاتورة.</p></div>
          <button type="button" className="ci-secondary" disabled={preflightHistoryLoading} onClick={() => {
            setPreflightHistoryLoading(true);
            void request("/v1/companies/" + companyId + "/commercial-invoices/" + preflightInvoice.id + "/eta-preflight-runs?limit=50")
              .then(result => setPreflightHistory((result.preflight_runs || []) as PreflightRun[]))
              .catch(e => setError(e instanceof Error ? e.message : "تعذر تحديث سجل فحوص ETA"))
              .finally(() => setPreflightHistoryLoading(false));
          }}>تحديث السجل</button>
        </div>
        {preflightHistoryLoading ? <p className="ci-hint">جارٍ تحميل سجل الفحوص...</p>
          : preflightHistory.length === 0 ? <p className="ci-empty">لا توجد فحوص محفوظة لهذه الفاتورة حتى الآن.</p>
          : <div className="ci-table-wrap"><table><thead><tr><th>وقت الفحص</th><th>وقت الإصدار</th><th>النتيجة</th><th>إصدار المخطط</th><th>بصمة المستند</th><th>ملاحظات</th></tr></thead><tbody>
            {preflightHistory.map(run => <tr key={run.id}>
              <td>{new Date(run.created_at).toLocaleString("ar-EG")}</td>
              <td>{new Date(run.issue_time).toLocaleString("ar-EG")}</td>
              <td><span className="ci-status">{run.result_status === "valid" ? "ناجح فنيًا" : "يحتاج مراجعة"}</span></td>
              <td>{run.schema_id.slice(0, 8)}</td>
              <td><code>{run.document_sha256.slice(0, 12)}…</code></td>
              <td>{run.validation_errors.length}</td>
            </tr>)}
          </tbody></table></div>}
      </section>}
    </>}
  </main>;
}
