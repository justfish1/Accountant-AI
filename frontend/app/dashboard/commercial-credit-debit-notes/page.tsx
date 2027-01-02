"use client";

import { tr, locale } from "@/lib/i18n";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string };
type Company = { id: string; legal_name: string };
type Account = { id: string; code: string; name: string; account_type: string; is_active: boolean };
type Invoice = { id: string; partner_id: string; document_type: "sales_invoice" | "purchase_bill"; document_number: string; document_date: string; currency: string; total_amount: string; status: string; journal_entry_id: string | null };
type Note = { id: string; source_invoice_id: string; note_type: string; note_number: string; note_date: string; currency: string; reason: string; total_amount: string; status: string; journal_entry_id: string | null };
type TaxCode = { id: string; code: string; name: string; rate_percent: string };
type Line = { account_id: string; description: string; quantity: string; unit_price: string };

const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";
const noteLabels: Record<string, string> = {
  sales_credit_note: tr("إشعار دائن للمبيعات"),
  sales_debit_note: tr("إشعار مدين للمبيعات"),
  purchase_credit_note: tr("إشعار دائن للمشتريات"),
  purchase_debit_note: tr("إشعار مدين للمشتريات"),
};
const amount = (value: string, currency: string) => new Intl.NumberFormat(locale(), { style: "currency", currency }).format(Number(value || 0));

export default function CommercialNotesPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [organizationId, setOrganizationId] = useState("");
  const [companyId, setCompanyId] = useState("");
  const [token, setToken] = useState("");
  const [invoices, setInvoices] = useState<Invoice[]>([]);
  const [accounts, setAccounts] = useState<Account[]>([]);
  const [notes, setNotes] = useState<Note[]>([]);
  const [taxCodes, setTaxCodes] = useState<TaxCode[]>([]);
  const [taxChoice, setTaxChoice] = useState<Record<string, string>>({});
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
    if (!response.ok) throw new Error(typeof body.detail === "string" ? body.detail : tr("تعذر تنفيذ الطلب"));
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
        if (!response.ok) throw new Error(tr("تعذر تحميل المؤسسات"));
        if (active) { const rows: Organization[] = body.organizations || []; setOrganizations(rows); setOrganizationId(rows[0]?.organization_id || ""); }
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
      setCompanies(rows); setCompanyId(rows[0]?.id || "");
    }).catch(e => { if (active) setError(e instanceof Error ? e.message : tr("تعذر تحميل الشركات")); });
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
        const taxResult = await request("/v1/companies/" + companyId + "/tax-codes");
        if (active) setTaxCodes(taxResult.tax_codes || []);
      } catch (e) {
        if (active) setError(e instanceof Error ? e.message : tr("تعذر تحميل بيانات الشركة"));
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
      setNotice(tr("تم حفظ الإشعار كمسودة. لم يتم تعديل الأرصدة أو ترحيل أي قيد."));
      setNoteNumber(""); setReason(""); setLine({ account_id: "", description: "", quantity: "1", unit_price: "0" });
      await loadNotes();
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر حفظ الإشعار"));
    } finally {
      setSaving(false);
    }
  }

  async function action(note: Note, kind: "approve" | "void" | "journal-draft") {
    let path = "/v1/companies/" + companyId + "/commercial-credit-debit-notes/" + note.id + "/" + kind;
    let init: RequestInit = { method: "POST" };
    if (kind === "void") {
      const reasonText = window.prompt(tr("اكتب سبب إلغاء المسودة (من 5 إلى 500 حرف):"));
      if (reasonText === null) return;
      if (reasonText.trim().length < 5 || reasonText.trim().length > 500) { setError(tr("سبب الإلغاء يجب أن يكون بين 5 و500 حرف.")); return; }
      init.body = JSON.stringify({ reason: reasonText.trim() });
    }
    setSaving(true); setError(""); setNotice("");
    try {
      await request(path, init);
      setNotice(kind === "approve" ? tr("تم اعتماد الإشعار بشكل مستقل.") : kind === "void" ? tr("تم إلغاء المسودة مع تسجيل السبب.") : tr("تم إنشاء مسودة القيد؛ الاعتماد والترحيل منفصلان."));
      await loadNotes();
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر تنفيذ الإجراء"));
    } finally {
      setSaving(false);
    }
  }

  async function applyTax(note: Note) {
    setSaving(true); setError(""); setNotice("");
    try {
      await request("/v1/companies/" + companyId + "/commercial-credit-debit-notes/" + note.id + "/tax", { method: "POST", body: JSON.stringify({ tax_code_id: taxChoice[note.id] }) });
      setNotice(tr("تم احتساب ضريبة الإشعار."));
      await loadNotes();
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر تنفيذ الإجراء"));
    } finally {
      setSaving(false);
    }
  }

  return <main className="ci-page" >
    <header className="ci-header"><div><p className="ci-eyebrow">{tr("الحسابات التجارية")}</p><h1>{tr("الإشعارات الدائنة والمدينة")}</h1><p>{tr("إشعارات مرتبطة بفواتير مرحلة، مع اعتماد مستقل وقيد محاسبي منفصل.")}</p></div></header>
    {error && <div className="ci-error" role="alert">{error}</div>}
    {notice && <div className="ci-notice" role="status">{notice}</div>}
    {loading ? <section className="ci-panel"><p>{tr("جارٍ تحميل مساحة العمل...")}</p></section> : !organizations.length || !companies.length ? <section className="ci-panel"><p>{tr("أنشئ مؤسسة وشركة أولًا لبدء العمل.")}</p></section> : <>
      <section className="ci-panel">
        <div className="ci-list-head"><div><h2>{tr("إنشاء إشعار جديد")}</h2><p>{tr("يجب أن تكون الفاتورة الأصلية مرتبطة بقيد مرحّل.")}</p></div>
          <label>{tr("الشركة")}<select value={companyId} onChange={e => setCompanyId(e.target.value)}>{companies.map(c => <option key={c.id} value={c.id}>{c.legal_name}</option>)}</select></label>
        </div>
        <form className="ci-form" onSubmit={submit}>
          <label>{tr("نوع الإشعار")}<select value={noteType} onChange={e => { setNoteType(e.target.value as keyof typeof noteLabels); setSourceInvoiceId(""); setLine({ account_id: "", description: "", quantity: "1", unit_price: "0" }); }}>{Object.entries(noteLabels).map(([key,label]) => <option key={key} value={key}>{label}</option>)}</select></label>
          <label>{tr("الفاتورة الأصلية")}<select required value={sourceInvoiceId} onChange={e => setSourceInvoiceId(e.target.value)}><option value="">{tr("اختر فاتورة مرحلة")}</option>{eligibleInvoices.map(i => <option key={i.id} value={i.id}>{i.document_number} · {amount(i.total_amount,i.currency)}</option>)}</select></label>
          <label>{tr("رقم الإشعار")}<input required maxLength={80} value={noteNumber} onChange={e => setNoteNumber(e.target.value)} /></label>
          <label>{tr("تاريخ الإشعار")}<input required type="date" min={selectedInvoice?.document_date} value={noteDate} onChange={e => setNoteDate(e.target.value)} /></label>
          <label className="ci-wide">{tr("سبب الإشعار")}<input required minLength={5} maxLength={1000} value={reason} onChange={e => setReason(e.target.value)} /></label>
          <label className="ci-wide">{tr("الحساب")}<select required value={line.account_id} onChange={e => setLine({ ...line, account_id: e.target.value })}><option value="">{tr("اختر الحساب")}</option>{eligibleAccounts.map(a => <option key={a.id} value={a.id}>{a.code} · {a.name}</option>)}</select></label>
          <label className="ci-wide">{tr("البيان")}<input required maxLength={500} value={line.description} onChange={e => setLine({ ...line, description: e.target.value })} /></label>
          <label>{tr("الكمية")}<input required type="number" min="0.0001" step="0.0001" value={line.quantity} onChange={e => setLine({ ...line, quantity: e.target.value })} /></label>
          <label>{tr("سعر الوحدة")}<input required type="number" min="0" step="0.0001" value={line.unit_price} onChange={e => setLine({ ...line, unit_price: e.target.value })} /></label>
          <p className="ci-hint ci-wide">{tr("قيمة الإشعار: ")}{selectedInvoice ? amount(String(lineTotal),selectedInvoice.currency) : lineTotal.toFixed(4)} · {credit ? tr("يخفض الرصيد بعد ترحيل القيد") : tr("يزيد الرصيد بعد ترحيل القيد")}</p>
          <button className="ci-submit" disabled={saving || !sourceInvoiceId || !line.account_id || !line.description || lineTotal <= 0 || !eligibleAccounts.length}>{saving ? tr("جارٍ الحفظ...") : tr("حفظ مسودة الإشعار")}</button>
        </form>
        {!eligibleInvoices.length && <p className="ci-hint">{tr("لا توجد فواتير مرحلة من النوع المحدد؛ أكمل اعتماد وترحيل فاتورة أولًا.")}</p>}
      </section>
      <section className="ci-panel">
        <div className="ci-list-head"><div><h2>{tr("سجل الإشعارات")}</h2><p>{notes.length}{tr(" إشعار")}</p></div><button type="button" className="ci-secondary" onClick={() => void loadNotes()}>{tr("تحديث")}</button></div>
        {!notes.length ? <p className="ci-empty">{tr("لا توجد إشعارات مسجلة.")}</p> : <div className="ci-table-wrap"><table><thead><tr><th>{tr("رقم الإشعار")}</th><th>{tr("النوع")}</th><th>{tr("التاريخ")}</th><th>{tr("الإجمالي")}</th><th>{tr("الحالة")}</th><th>{tr("الإجراءات")}</th></tr></thead><tbody>{notes.map(n => <tr key={n.id}><td>{n.note_number}</td><td>{noteLabels[n.note_type] || n.note_type}</td><td>{n.note_date}</td><td>{amount(n.total_amount,n.currency)}</td><td>{n.status === "draft" ? tr("مسودة") : n.status === "approved" ? tr("معتمد") : n.status === "journal_draft_created" ? tr("مسودة قيد") : tr("ملغى")}</td><td>{n.status === "draft" ? <div className="ci-row-actions">{taxCodes.length > 0 && <><select aria-label={tr("كود ضريبة الفاتورة الأصلية")} value={taxChoice[n.id] || ""} onChange={e => setTaxChoice({ ...taxChoice, [n.id]: e.target.value })}><option value="">{tr("كود ضريبة الفاتورة الأصلية")}</option>{taxCodes.map(t => <option key={t.id} value={t.id}>{t.code} · {Number(t.rate_percent)}%</option>)}</select><button type="button" className="ci-row-action" disabled={saving || !taxChoice[n.id]} onClick={() => void applyTax(n)}>{tr("احتساب الضريبة")}</button></>}<button type="button" className="ci-row-action" disabled={saving} onClick={() => void action(n,"approve")}>{tr("اعتماد")}</button><button type="button" className="ci-remove" disabled={saving} onClick={() => void action(n,"void")}>{tr("إلغاء المسودة")}</button></div> : n.status === "approved" ? <button type="button" className="ci-row-action" disabled={saving} onClick={() => void action(n,"journal-draft")}>{tr("إنشاء مسودة القيد")}</button> : n.journal_entry_id ? <small>{tr("القيد: ")}{n.journal_entry_id}</small> : "—"}</td></tr>)}</tbody></table></div>}
      </section>
    </>}
  </main>;
}
