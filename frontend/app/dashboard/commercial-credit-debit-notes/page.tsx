"use client";

import { useCallback, useEffect, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string };
type Company = { id: string; legal_name: string };
type Account = { id: string; code: string; name: string; account_type: string; is_active: boolean };
type Invoice = { id: string; partner_id: string; document_type: "sales_invoice" | "purchase_bill"; document_number: string; document_date: string; currency: string; total_amount: string; status: string; journal_entry_id: string | null };
type Note = { id: string; source_invoice_id: string; note_type: string; note_number: string; note_date: string; currency: string; reason: string; total_amount: string; status: string; journal_entry_id: string | null };
type Line = { account_id: string; description: string; quantity: string; unit_price: string };

const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";
const noteLabels: Record<string, string> = {
  sales_credit_note: "إشعار دائن للمبيعات",
  sales_debit_note: "إشعار مدين للمبيعات",
  purchase_credit_note: "إشعار دائن للمشتريات",
  purchase_debit_note: "إشعار مدين للمشتريات",
};
const amount = (value: string, currency: string) => new Intl.NumberFormat("ar-EG", { style: "currency", currency }).format(Number(value || 0));

export default function CommercialNotesPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [organizationId, setOrganizationId] = useState("");
  const [companyId, setCompanyId] = useState("");
  const [token, setToken] = useState("");
  const [invoices, setInvoices] = useState<Invoice[]>([]);
  const [accounts, setAccounts] = useState<Account[]>([]);
  const [notes, setNotes] = useState<Note[]>([]);
  const [noteType, setNoteType] = useState<keyof typeof noteLabels>("sales_credit_note");
  const [sourceInvoiceId, setSourceInvoiceId] = useState("");
  const [noteNumber, setNoteNumber] = useState("");
  const [noteDate, setNoteDate] = useState(new Date().toISOString().slice(0, 10));
  const [reason, setReason] = useState("");
  const [line, setLine] = useState<Line>({ account_id: "", description: "", quantity: "1", unit_price: "0" });
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");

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

  const loadNotes = useCallback(async () => {
    if (!companyId || !token) return;
    const result = await request("/v1/companies/" + companyId + "/commercial-credit-debit-notes");
    setNotes(result.commercial_credit_debit_notes || []);
  }, [companyId, request, token]);

  useEffect(() => {
    let active = true;
    async function initialize() {
      try {
        const { data } = await createClient().auth.getSession();
        if (!data.session) { window.location.href = "/login"; return; }
        if (!active) return;
        setToken(data.session.access_token);
        const response = await fetch(API + "/v1/organizations", { headers: { Authorization: "Bearer " + data.session.access_token } });
        const body = await response.json();
        if (!response.ok) throw new Error("تعذر تحميل المؤسسات");
        if (active) { const rows: Organization[] = body.organizations || []; setOrganizations(rows); setOrganizationId(rows[0]?.organization_id || ""); }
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
      setCompanies(rows); setCompanyId(rows[0]?.id || "");
    }).catch(e => { if (active) setError(e instanceof Error ? e.message : "تعذر تحميل الشركات"); });
    return () => { active = false; };
  }, [organizationId, request, token]);

  useEffect(() => {
    if (!companyId || !token) return;
    let active = true;
    async function load() {
      try {
        const [invoiceResult, accountResult, noteResult] = await Promise.all([
          request("/v1/companies/" + companyId + "/commercial-invoices"),
          request("/v1/companies/" + companyId + "/accounts"),
          request("/v1/companies/" + companyId + "/commercial-credit-debit-notes"),
        ]);
        if (!active) return;
        setInvoices(invoiceResult.commercial_invoices || []);
        setAccounts((accountResult.accounts || []).filter((a: Account) => a.is_active));
        setNotes(noteResult.commercial_credit_debit_notes || []);
      } catch (e) {
        if (active) setError(e instanceof Error ? e.message : "تعذر تحميل بيانات الشركة");
      }
    }
    void load();
    return () => { active = false; };
  }, [companyId, request, token]);

  const sales = noteType.startsWith("sales_");
  const credit = noteType.includes("credit");
  const eligibleInvoices = invoices.filter(i => i.status === "journal_draft_created" && i.journal_entry_id
    && i.document_type === (sales ? "sales_invoice" : "purchase_bill"));
  const eligibleAccounts = accounts.filter(a => sales ? a.account_type === "revenue" : ["expense", "asset"].includes(a.account_type));
  const selectedInvoice = eligibleInvoices.find(i => i.id === sourceInvoiceId);
  const lineTotal = Number(line.quantity || 0) * Number(line.unit_price || 0);

  async function submit(event: FormEvent) {
    event.preventDefault();
    if (!organizationId || !companyId || !sourceInvoiceId) return;
    setSaving(true); setError(""); setNotice("");
    try {
      await request("/v1/organizations/" + organizationId + "/companies/" + companyId + "/commercial-credit-debit-notes", {
        method: "POST",
        body: JSON.stringify({
          source_invoice_id: sourceInvoiceId, note_type: noteType, note_number: noteNumber,
          note_date: noteDate, reason, lines: [line],
        }),
      });
      setNotice("تم حفظ الإشعار كمسودة. لم يتم تعديل الأرصدة أو ترحيل أي قيد.");
      setNoteNumber(""); setReason(""); setLine({ account_id: "", description: "", quantity: "1", unit_price: "0" });
      await loadNotes();
    } catch (e) {
      setError(e instanceof Error ? e.message : "تعذر حفظ الإشعار");
    } finally {
      setSaving(false);
    }
  }

  async function action(note: Note, kind: "approve" | "void" | "journal-draft") {
    let path = "/v1/companies/" + companyId + "/commercial-credit-debit-notes/" + note.id + "/" + kind;
    let init: RequestInit = { method: "POST" };
    if (kind === "void") {
      const reasonText = window.prompt("اكتب سبب إلغاء المسودة (من 5 إلى 500 حرف):");
      if (reasonText === null) return;
      if (reasonText.trim().length < 5 || reasonText.trim().length > 500) { setError("سبب الإلغاء يجب أن يكون بين 5 و500 حرف."); return; }
      init.body = JSON.stringify({ reason: reasonText.trim() });
    }
    setSaving(true); setError(""); setNotice("");
    try {
      await request(path, init);
      setNotice(kind === "approve" ? "تم اعتماد الإشعار بشكل مستقل." : kind === "void" ? "تم إلغاء المسودة مع تسجيل السبب." : "تم إنشاء مسودة القيد؛ الاعتماد والترحيل منفصلان.");
      await loadNotes();
    } catch (e) {
      setError(e instanceof Error ? e.message : "تعذر تنفيذ الإجراء");
    } finally {
      setSaving(false);
    }
  }

  return <main className="ci-page" dir="rtl">
    <header className="ci-header"><div><p className="ci-eyebrow">الحسابات التجارية</p><h1>الإشعارات الدائنة والمدينة</h1><p>إشعارات مرتبطة بفواتير مرحلة، مع اعتماد مستقل وقيد محاسبي منفصل.</p></div></header>
    {error && <div className="ci-error" role="alert">{error}</div>}
    {notice && <div className="ci-notice" role="status">{notice}</div>}
    {loading ? <section className="ci-panel"><p>جارٍ تحميل مساحة العمل...</p></section> : !organizations.length || !companies.length ? <section className="ci-panel"><p>أنشئ مؤسسة وشركة أولًا لبدء العمل.</p></section> : <>
      <section className="ci-panel">
        <div className="ci-list-head"><div><h2>إنشاء إشعار جديد</h2><p>يجب أن تكون الفاتورة الأصلية مرتبطة بقيد مرحّل.</p></div>
          <label>الشركة<select value={companyId} onChange={e => setCompanyId(e.target.value)}>{companies.map(c => <option key={c.id} value={c.id}>{c.legal_name}</option>)}</select></label>
        </div>
        <form className="ci-form" onSubmit={submit}>
          <label>نوع الإشعار<select value={noteType} onChange={e => { setNoteType(e.target.value as keyof typeof noteLabels); setSourceInvoiceId(""); setLine({ account_id: "", description: "", quantity: "1", unit_price: "0" }); }}>{Object.entries(noteLabels).map(([key,label]) => <option key={key} value={key}>{label}</option>)}</select></label>
          <label>الفاتورة الأصلية<select required value={sourceInvoiceId} onChange={e => setSourceInvoiceId(e.target.value)}><option value="">اختر فاتورة مرحلة</option>{eligibleInvoices.map(i => <option key={i.id} value={i.id}>{i.document_number} · {amount(i.total_amount,i.currency)}</option>)}</select></label>
          <label>رقم الإشعار<input required maxLength={80} value={noteNumber} onChange={e => setNoteNumber(e.target.value)} /></label>
          <label>تاريخ الإشعار<input required type="date" min={selectedInvoice?.document_date} value={noteDate} onChange={e => setNoteDate(e.target.value)} /></label>
          <label className="ci-wide">سبب الإشعار<input required minLength={5} maxLength={1000} value={reason} onChange={e => setReason(e.target.value)} /></label>
          <label className="ci-wide">الحساب<select required value={line.account_id} onChange={e => setLine({ ...line, account_id: e.target.value })}><option value="">اختر الحساب</option>{eligibleAccounts.map(a => <option key={a.id} value={a.id}>{a.code} · {a.name}</option>)}</select></label>
          <label className="ci-wide">البيان<input required maxLength={500} value={line.description} onChange={e => setLine({ ...line, description: e.target.value })} /></label>
          <label>الكمية<input required type="number" min="0.0001" step="0.0001" value={line.quantity} onChange={e => setLine({ ...line, quantity: e.target.value })} /></label>
          <label>سعر الوحدة<input required type="number" min="0" step="0.0001" value={line.unit_price} onChange={e => setLine({ ...line, unit_price: e.target.value })} /></label>
          <p className="ci-hint ci-wide">قيمة الإشعار: {selectedInvoice ? amount(String(lineTotal),selectedInvoice.currency) : lineTotal.toFixed(4)} · {credit ? "يخفض الرصيد بعد ترحيل القيد" : "يزيد الرصيد بعد ترحيل القيد"}</p>
          <button className="ci-submit" disabled={saving || !sourceInvoiceId || !line.account_id || !line.description || lineTotal <= 0 || !eligibleAccounts.length}>{saving ? "جارٍ الحفظ..." : "حفظ مسودة الإشعار"}</button>
        </form>
        {!eligibleInvoices.length && <p className="ci-hint">لا توجد فواتير مرحلة من النوع المحدد؛ أكمل اعتماد وترحيل فاتورة أولًا.</p>}
      </section>
      <section className="ci-panel">
        <div className="ci-list-head"><div><h2>سجل الإشعارات</h2><p>{notes.length} إشعار</p></div><button type="button" className="ci-secondary" onClick={() => void loadNotes()}>تحديث</button></div>
        {!notes.length ? <p className="ci-empty">لا توجد إشعارات مسجلة.</p> : <div className="ci-table-wrap"><table><thead><tr><th>رقم الإشعار</th><th>النوع</th><th>التاريخ</th><th>الإجمالي</th><th>الحالة</th><th>الإجراءات</th></tr></thead><tbody>{notes.map(n => <tr key={n.id}><td>{n.note_number}</td><td>{noteLabels[n.note_type] || n.note_type}</td><td>{n.note_date}</td><td>{amount(n.total_amount,n.currency)}</td><td>{n.status === "draft" ? "مسودة" : n.status === "approved" ? "معتمد" : n.status === "journal_draft_created" ? "مسودة قيد" : "ملغى"}</td><td>{n.status === "draft" ? <div className="ci-row-actions"><button type="button" className="ci-row-action" disabled={saving} onClick={() => void action(n,"approve")}>اعتماد</button><button type="button" className="ci-remove" disabled={saving} onClick={() => void action(n,"void")}>إلغاء المسودة</button></div> : n.status === "approved" ? <button type="button" className="ci-row-action" disabled={saving} onClick={() => void action(n,"journal-draft")}>إنشاء مسودة القيد</button> : n.journal_entry_id ? <small>القيد: {n.journal_entry_id}</small> : "—"}</td></tr>)}</tbody></table></div>}
      </section>
    </>}
  </main>;
}
