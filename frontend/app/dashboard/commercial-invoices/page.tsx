"use client";

import { tr, locale } from "@/lib/i18n";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";
import { downloadCsv } from "@/lib/csv-download";

type Organization = { organization_id: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string; base_currency: string };
type Partner = { id: string; partner_code: string; partner_type: "customer" | "supplier" | "both"; legal_name: string; currency: string };
type Account = { id: string; code: string; name: string; account_type: string; is_active: boolean };
type Invoice = { id: string; partner_id: string; document_type: "sales_invoice" | "purchase_bill"; document_number: string; document_date: string; due_date: string | null; currency: string; external_reference?: string | null; notes?: string | null; status: string; total_amount: string; approved_by: string | null; approved_at: string | null; journal_entry_id: string | null; commercial_invoice_lines?: { account_id: string; description: string; quantity: string; unit_price: string }[] };

const API = process.env.NEXT_PUBLIC_API_BASE_URL?.replace(/\/$/, "") || "";
type Line = { account_id: string; description: string; quantity: string; unit_price: string };

export default function CommercialInvoicesPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [partners, setPartners] = useState<Partner[]>([]);
  const [accounts, setAccounts] = useState<Account[]>([]);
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
  const [lines, setLines] = useState<Line[]>([{ account_id: "", description: "", quantity: "1", unit_price: "0" }]);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");

  const request = useCallback(async (path: string, init: RequestInit = {}) => {
    if (!API) throw new Error(tr("رابط API غير مضبوط. أضف NEXT_PUBLIC_API_BASE_URL إلى إعدادات بيئة التشغيل."));
    const response = await fetch(API + path, {
      ...init,
      headers: { Authorization: "Bearer " + token, "Content-Type": "application/json", ...(init.headers || {}) },
      cache: "no-store",
    });
    const body = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(typeof body.detail === "string" ? body.detail : tr("تعذر تنفيذ الطلب"));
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
        if (!API) throw new Error(tr("رابط API غير مضبوط. أضف NEXT_PUBLIC_API_BASE_URL إلى إعدادات بيئة التشغيل."));
        const { data } = await createClient().auth.getSession();
        if (!data.session) { window.location.href = "/login"; return; }
        if (!active) return;
        setToken(data.session.access_token);
        const response = await fetch(API + "/v1/organizations", {
          headers: { Authorization: "Bearer " + data.session.access_token },
        });
        const body = await response.json();
        if (!response.ok) throw new Error(tr("تعذر تحميل المؤسسات"));
        const rows: Organization[] = body.organizations || [];
        if (active) { setOrganizations(rows); setOrganizationId(rows[0]?.organization_id || ""); }
      } catch (e) {
        if (active) setError(e instanceof Error ? e.message : tr("تعذر تحميل البيانات"));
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
    }).catch(e => { if (active) setError(e instanceof Error ? e.message : tr("تعذر تحميل الشركات")); });
    return () => { active = false; };
  }, [organizationId, request, token]);

  useEffect(() => {
    if (!companyId || !token) { setPartners([]); setAccounts([]); setInvoices([]); return; }
    let active = true;
    async function load() {
      try {
        const [partnerResult, accountResult] = await Promise.all([
          request("/v1/companies/" + companyId + "/business-partners?partner_type=" + (documentType === "sales_invoice" ? "customer" : "supplier") + "&active_only=true"),
          request("/v1/companies/" + companyId + "/accounts"),
        ]);
        if (!active) return;
        setPartners(partnerResult.business_partners || []);
        setAccounts((accountResult.accounts || []).filter((a: Account) => a.is_active));
        if (!editingInvoiceId) setPartnerId("");
        setInvoices((await request("/v1/companies/" + companyId + "/commercial-invoices")).commercial_invoices || []);
      } catch (e) {
        if (active) setError(e instanceof Error ? e.message : tr("تعذر تحميل بيانات الشركة"));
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

  async function submit(event: FormEvent) {
    event.preventDefault();
    if (!organizationId || !companyId || !partnerId) return;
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
      setNotice(editingInvoiceId
        ? tr("تم تحديث المسودة وحفظ سجل التعديلات. لم يتم إنشاء قيد أو ترحيل أي مبلغ.")
        : tr("تم إنشاء المسودة بنجاح. لم يتم إنشاء قيد أو ترحيل أي مبلغ."));
      setEditingInvoiceId(null);
      setDocumentNumber(""); setExternalReference(""); setNotes("");
      setDueDate("");
      setLines([{ account_id: "", description: "", quantity: "1", unit_price: "0" }]);
      await loadInvoices();
      if (result.journal_posted !== false) setNotice(tr("تحقق من حالة المستند قبل أي إجراء لاحق."));
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر حفظ المسودة"));
    } finally {
      setSaving(false);
    }
  }

  function editInvoice(invoice: Invoice) {
    if (invoice.status !== "draft" || !invoice.commercial_invoice_lines?.length) {
      setError(tr("تعذر تحميل بنود المسودة أو أن المستند لم يعد قابلًا للتعديل."));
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
    })));
    setError("");
    setNotice(tr("أنت تعدّل مسودة فقط. لا يمكن تعديل فاتورة معتمدة أو ملغاة أو مرتبطة بقيد."));
    window.scrollTo({ top: 0, behavior: "smooth" });
  }

  function cancelEditing() {
    setEditingInvoiceId(null);
    setDocumentNumber(""); setExternalReference(""); setNotes(""); setDueDate("");
    setLines([{ account_id: "", description: "", quantity: "1", unit_price: "0" }]);
    setNotice(tr("تم إلغاء وضع التعديل."));
  }

  async function voidInvoice(invoice: Invoice) {
    const reason = window.prompt(tr("اكتب سبب إلغاء المسودة (من 5 إلى 500 حرف):"));
    if (reason === null) return;
    if (reason.trim().length < 5 || reason.trim().length > 500) {
      setError(tr("سبب الإلغاء يجب أن يكون بين 5 و500 حرف."));
      return;
    }
    setSaving(true); setError(""); setNotice("");
    try {
      await request("/v1/companies/" + companyId + "/commercial-invoices/" + invoice.id + "/void", {
        method: "POST",
        body: JSON.stringify({ reason: reason.trim() }),
      });
      setNotice(tr("تم إلغاء المسودة مع حفظ السبب في سجل التدقيق. لا يمكن إلغاء فاتورة معتمدة أو مرتبطة بقيد."));
      await loadInvoices();
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر إلغاء المسودة"));
    } finally {
      setSaving(false);
    }
  }

  async function approveInvoice(invoice: Invoice) {
    setSaving(true); setError(""); setNotice("");
    try {
      await request("/v1/companies/" + companyId + "/commercial-invoices/" + invoice.id + "/approve", { method: "POST" });
      setNotice(tr("تم اعتماد الفاتورة. لم يتم إنشاء قيد أو ترحيل أي مبلغ."));
      await loadInvoices();
    } catch (e) {
      const message = e instanceof Error ? e.message : tr("تعذر اعتماد الفاتورة");
      setError(message === "Customer credit limit exceeded" ? tr("لا يمكن الاعتماد: ستتجاوز الفاتورة حد الائتمان للعميل.") : message === "Set the exchange rate before approval" ? tr("أدخل سعر الصرف من صفحة أسعار الصرف قبل الاعتماد.") : message);
    } finally {
      setSaving(false);
    }
  }

  async function createJournalDraft(invoice: Invoice) {
    setSaving(true); setError(""); setNotice("");
    try {
      const result = await request("/v1/companies/" + companyId + "/commercial-invoices/" + invoice.id + "/journal-draft", { method: "POST" });
      setNotice(tr("تم إنشاء مسودة القيد المرتبطة بالفاتورة. يلزم اعتماد القيد وترحيله عبر دورة القيود المعتادة."));
      if (result.journal_posted !== false) setNotice(tr("راجع حالة القيد يدويًا قبل أي إجراء آخر."));
      await loadInvoices();
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر إنشاء مسودة القيد"));
    } finally {
      setSaving(false);
    }
  }

  const invoiceStatus = (invoice: Invoice) => {
    if (invoice.status === "approved") return tr("معتمدة · بانتظار مسودة القيد");
    if (invoice.status === "journal_draft_created") return tr("تم إنشاء مسودة القيد");
    if (invoice.status === "voided") return tr("ملغاة");
    return tr("مسودة");
  };

  const formatAmount = (value: string, code: string) => {
    const n = Number(value);
    return Number.isFinite(n) ? new Intl.NumberFormat(locale(), { style: "currency", currency: code, maximumFractionDigits: 4 }).format(n) : value;
  };

  return <main className="ci-shell" >
    <header className="ci-header">
      <div><a href="/dashboard" className="ci-back">{tr("← العودة للوحة التحكم")}</a><p className="ci-eyebrow">ACCOUNTANT AI · SALES & PURCHASES</p><h1>{tr("فواتير المبيعات والمشتريات")}</h1><p>{tr("إنشاء ومراجعة المسودات قبل اعتمادها محاسبيًا.")}</p></div>
      <span className="ci-dev">{tr("بيئة تطوير")}</span>
    </header>
    <div className="ci-warning"><strong>{tr("مسودات فقط:")}</strong>{tr(" هذه الشاشة لا تحسب الضرائب ولا تنشئ قيودًا يومية ولا تسجل تحصيلات أو مدفوعات. استخدم بيانات تجريبية فقط.")}</div>
    {error && <div className="ci-error" role="alert">{error}</div>}
    {notice && <div className="ci-notice" role="status">{notice}</div>}
    {loading ? <p>{tr("جارٍ تحميل البيانات...")}</p> : <>
      <section className="ci-panel ci-selectors">
        <label>{tr("المؤسسة")}<select value={organizationId} onChange={e => setOrganizationId(e.target.value)}>{organizations.map(o => <option key={o.organization_id} value={o.organization_id}>{o.organizations?.name || o.organization_id}</option>)}</select></label>
        <label>{tr("الشركة")}<select value={companyId} onChange={e => setCompanyId(e.target.value)}>{companies.map(c => <option key={c.id} value={c.id}>{c.legal_name} · {c.base_currency}</option>)}</select></label>
      </section>
      <section className="ci-panel">
        <h2>{editingInvoiceId ? tr("تعديل مسودة الفاتورة") : tr("إنشاء مسودة جديدة")}</h2>
        <form className="ci-form" onSubmit={submit}>
          <label>{tr("نوع المستند")}<select disabled={Boolean(editingInvoiceId)} value={documentType} onChange={e => { setDocumentType(e.target.value as typeof documentType); setPartnerId(""); setLines([{ account_id: "", description: "", quantity: "1", unit_price: "0" }]); }}><option value="sales_invoice">{tr("فاتورة مبيعات")}</option><option value="purchase_bill">{tr("فاتورة مشتريات")}</option></select></label>
          <label>{tr("العميل / المورد")}<select required value={partnerId} onChange={e => setPartnerId(e.target.value)}><option value="">{tr("اختر الطرف التجاري")}</option>{partners.map(p => <option key={p.id} value={p.id}>{p.partner_code} · {p.legal_name} ({p.currency})</option>)}</select></label>
          <label>{tr("رقم المستند")}<input required maxLength={80} value={documentNumber} onChange={e => setDocumentNumber(e.target.value)} /></label>
          <label>{tr("تاريخ المستند")}<input required type="date" value={documentDate} onChange={e => setDocumentDate(e.target.value)} /></label>
          <label>{tr("المرجع الخارجي")}<input maxLength={120} value={externalReference} onChange={e => setExternalReference(e.target.value)} /></label>
          <label>{tr("تاريخ الاستحقاق")}<input type="date" min={documentDate} value={dueDate} onChange={e => setDueDate(e.target.value)} /></label>
          <label>{tr("العملة")}<input required minLength={3} maxLength={3} pattern="[A-Za-z]{3}" value={currency} readOnly aria-readonly="true" /><small className="ci-hint">{tr("تُحدد تلقائيًا من عملة العميل أو المورد.")}</small></label>
          <div className="ci-lines-head"><h3>{tr("بنود المستند")}</h3><button type="button" className="ci-secondary" disabled={lines.length >= 20} onClick={() => setLines([...lines, { account_id: "", description: "", quantity: "1", unit_price: "0" }])}>{tr("إضافة بند")}</button></div>
          {lines.map((line, index) => <div className="ci-line" key={index}>
            <strong>{tr("البند ")}{index + 1}</strong>
            <label className="ci-wide">{tr("الحساب")}<select required value={line.account_id} onChange={e => setLines(lines.map((v,i) => i === index ? {...v,account_id:e.target.value} : v))}><option value="">{tr("اختر الحساب")}</option>{eligibleAccounts.map(a => <option key={a.id} value={a.id}>{a.code} · {a.name}</option>)}</select></label>
            <label className="ci-wide">{tr("البيان")}<input required maxLength={500} value={line.description} onChange={e => setLines(lines.map((v,i) => i === index ? {...v,description:e.target.value} : v))} /></label>
            <label>{tr("الكمية")}<input required type="number" min="0.0001" step="0.0001" value={line.quantity} onChange={e => setLines(lines.map((v,i) => i === index ? {...v,quantity:e.target.value} : v))} /></label>
            <label>{tr("سعر الوحدة")}<input required type="number" min="0" step="0.0001" value={line.unit_price} onChange={e => setLines(lines.map((v,i) => i === index ? {...v,unit_price:e.target.value} : v))} /></label>
            <button type="button" className="ci-remove" disabled={lines.length === 1} onClick={() => setLines(lines.filter((_,i) => i !== index))}>{tr("حذف البند")}</button>
          </div>)}
          <label className="ci-wide">{tr("ملاحظات")}<textarea maxLength={2000} rows={3} value={notes} onChange={e => setNotes(e.target.value)} /></label>
          <div className="ci-row-actions"><button className="ci-submit" disabled={saving || !companyId || !partnerId || !eligibleAccounts.length}>{saving ? tr("جارٍ الحفظ...") : editingInvoiceId ? tr("حفظ تعديلات المسودة") : tr("حفظ مسودة الفاتورة")}</button>{editingInvoiceId && <button type="button" className="ci-secondary" disabled={saving} onClick={cancelEditing}>{tr("إلغاء التعديل")}</button>}</div>
          {!eligibleAccounts.length && <p className="ci-hint">{tr("لا يوجد حساب نشط مناسب لهذا النوع. أضف حساب إيرادات للمبيعات أو مصروفات/أصول للمشتريات أولًا.")}</p>}
        </form>
      </section>
      <section className="ci-panel">
        <div className="ci-list-head"><div><h2>{tr("المسودات المسجلة")}</h2><p>{invoices.length}{tr(" مستند")}</p></div><div className="ci-row-actions"><button type="button" className="ci-secondary" onClick={() => void loadInvoices()}>{tr("تحديث")}</button><button type="button" className="ci-secondary" disabled={!invoices.length} onClick={() => downloadCsv("commercial-invoices.csv", [tr("رقم المستند"), tr("النوع"), tr("معرف الطرف"), tr("التاريخ"), tr("تاريخ الاستحقاق"), tr("العملة"), tr("الإجمالي"), tr("الحالة"), tr("معرف القيد")], invoices.map(invoice => [invoice.document_number, invoice.document_type === "sales_invoice" ? tr("مبيعات") : tr("مشتريات"), invoice.partner_id, invoice.document_date, invoice.due_date || "", invoice.currency, invoice.total_amount, invoiceStatus(invoice), invoice.journal_entry_id || ""]))}>{tr("تصدير CSV")}</button></div></div>
        {!invoices.length ? <p className="ci-empty">{tr("لا توجد مسودات لهذه الشركة.")}</p> : <div className="ci-table-wrap"><table><thead><tr><th>{tr("رقم المستند")}</th><th>{tr("النوع")}</th><th>{tr("التاريخ")}</th><th>{tr("الحالة")}</th><th>{tr("الإجمالي")}</th><th>{tr("الإجراء")}</th></tr></thead><tbody>{invoices.map(invoice => <tr key={invoice.id}><td>{invoice.document_number}</td><td>{invoice.document_type === "sales_invoice" ? tr("مبيعات") : tr("مشتريات")}</td><td>{invoice.document_date}</td><td><span className="ci-status">{invoiceStatus(invoice)}</span>{invoice.journal_entry_id && <small className="ci-journal-id">{tr("قيد: ")}{invoice.journal_entry_id}</small>}</td><td>{formatAmount(invoice.total_amount, invoice.currency)}</td><td>{invoice.status === "draft" ? <div className="ci-row-actions"><button type="button" className="ci-row-action" disabled={saving} onClick={() => editInvoice(invoice)}>{tr("تعديل")}</button><button type="button" className="ci-row-action" disabled={saving} onClick={() => void approveInvoice(invoice)}>{tr("اعتماد الفاتورة")}</button><button type="button" className="ci-remove" disabled={saving} onClick={() => void voidInvoice(invoice)}>{tr("إلغاء المسودة")}</button></div> : invoice.status === "approved" ? <button type="button" className="ci-row-action" disabled={saving} onClick={() => void createJournalDraft(invoice)}>{tr("إنشاء مسودة القيد")}</button> : invoice.status === "journal_draft_created" ? <span className="ci-complete">{tr("بانتظار اعتماد القيد")}</span> : <span className="ci-status">{tr("مغلقة بالإلغاء")}</span>}</td></tr>)}</tbody></table></div>}
      </section>
    </>}
  </main>;
}
