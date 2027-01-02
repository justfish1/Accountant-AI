"use client";

import { useCallback, useEffect, useState, type FormEvent } from "react";
import { locale, tr } from "@/lib/i18n";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string };
type Doc = { kind: "invoice" | "payment"; document_id: string; document_number: string; document_date: string; currency: string; amount: string; exchange_rate: string | null; base_currency: string };
type Account = { id: string; code: string; name: string; account_type: string; is_active: boolean };

const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";
const money = (v: string | number) => new Intl.NumberFormat(locale(), { minimumFractionDigits: 2, maximumFractionDigits: 2 }).format(Number(v || 0));
const errorLabel: Record<string, string> = {
  "Only draft foreign currency documents take a rate": tr("سعر الصرف يُحدد على مستند مسودة بعملة أجنبية فقط"),
  "Invalid exchange rate": tr("سعر الصرف غير صحيح"),
  "Exchange gain must be a revenue account and loss an expense account": tr("حساب الربح يجب أن يكون إيراداً وحساب الخسارة مصروفاً"),
};

type Revaluation = { id: string; as_of: string; rates: Record<string, string>; journal_entry_id: string };
type Period = { period_id?: string; id?: string; starts_on: string; ends_on: string; status: string };

export default function ExchangeRatesPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [organizationId, setOrganizationId] = useState("");
  const [companyId, setCompanyId] = useState("");
  const [token, setToken] = useState("");
  const [documents, setDocuments] = useState<Doc[]>([]);
  const [accounts, setAccounts] = useState<Account[]>([]);
  const [rates, setRates] = useState<Record<string, string>>({});
  const [gain, setGain] = useState("");
  const [loss, setLoss] = useState("");
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");

  const [revaluations, setRevaluations] = useState<Revaluation[]>([]);
  const [asOf, setAsOf] = useState("");
  const [closing, setClosing] = useState([{ currency: "USD", rate: "" }]);
  const request = useCallback(async (path: string, init: RequestInit = {}) => {
    const response = await fetch(API + path, { ...init, headers: { Authorization: "Bearer " + token, "Content-Type": "application/json" }, cache: "no-store" });
    const body = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(errorLabel[body.detail] || tr("تعذر تنفيذ الطلب"));
    return body;
  }, [token]);

  const load = useCallback(async () => {
    if (!companyId || !token) return;
    const [d, a] = await Promise.all([
      request("/v1/companies/" + companyId + "/foreign-currency-drafts"),
      request("/v1/companies/" + companyId + "/accounts"),
    ]);
    setDocuments(d.documents || []);
    setAccounts((a.accounts || []).filter((x: Account) => x.is_active));
    const r = await request("/v1/companies/" + companyId + "/fx-revaluations");
    setRevaluations(r.revaluations || []);
  }, [companyId, token, request]);

  useEffect(() => {
    void createClient().auth.getSession().then(({ data }) => {
      if (!data.session) { window.location.href = "/login"; return; }
      setToken(data.session.access_token);
    });
  }, []);

  useEffect(() => {
    if (!token) return;
    void request("/v1/organizations").then((result) => {
      const list: Organization[] = result.organizations || [];
      setOrganizations(list);
      setOrganizationId(list[0]?.organization_id || "");
    }).catch((e: Error) => setError(e.message));
  }, [token, request]);

  useEffect(() => {
    if (!organizationId || !token) return;
    void request("/v1/organizations/" + organizationId + "/companies").then((result) => {
      const list: Company[] = result.companies || [];
      setCompanies(list);
      setCompanyId(list[0]?.id || "");
    }).catch((e: Error) => setError(e.message));
  }, [organizationId, token, request]);

  useEffect(() => {
    setDocuments([]); setRevaluations([]); setRates({}); setGain(""); setLoss(""); setError(""); setNotice("");
    void load().catch((e: Error) => setError(e.message));
  }, [load]);

  async function run(fn: () => Promise<unknown>, message: string) {
    setSaving(true); setError(""); setNotice("");
    try { await fn(); await load(); setNotice(message); }
    catch (e) { setError(e instanceof Error ? errorLabel[e.message] || e.message : tr("تعذر تنفيذ العملية")); }
    finally { setSaving(false); }
  }

  const errorLabel: Record<string, string> = {
    "Invalid revaluation date or rates": tr("تاريخ أو أسعار إعادة التقييم غير صحيحة"),
    "A revaluation already exists for this date": tr("توجد إعادة تقييم لهذا التاريخ بالفعل"),
    "Set the exchange gain and loss accounts first": tr("حدد حسابات فروق العملة أولاً"),
    "Entry date must be inside an open accounting period": tr("تاريخ القيد خارج الفترات المحاسبية المفتوحة"),
    "A closing rate is missing for an open currency": tr("سعر الإقفال ناقص لإحدى العملات المفتوحة"),
    "There is no exchange difference to record": tr("لا يوجد فرق عملة لتسجيله"),
  };

  async function reverse(item: Revaluation) {
    const next = new Date(item.as_of + "T00:00:00Z");
    next.setUTCDate(next.getUTCDate() + 1);
    const day = next.toISOString().slice(0, 10);
    const result = await request("/v1/companies/" + companyId + "/accounting-periods");
    const periods: Period[] = result.accounting_periods || result.periods || [];
    const period = periods.find((p) => p.status === "open" && p.starts_on <= day && p.ends_on >= day);
    if (!period) throw new Error(tr("لا توجد فترة مفتوحة لليوم التالي."));
    await request("/v1/companies/" + companyId + "/journal-entries/" + item.journal_entry_id + "/reverse", { method: "POST", body: JSON.stringify({ period_id: period.period_id || period.id, reversal_date: day }) });
  }

  const options = (type: string) => accounts.filter((a) => a.account_type === type).map((a) => <option key={a.id} value={a.id}>{a.code} - {a.name}</option>);

  return <main className="page-container">
    <header className="page-header"><div><p className="eyebrow">{tr("ACCOUNTANT AI / المحاسبة")}</p><h1>{tr("أسعار الصرف")}</h1><p>{tr("كل فاتورة أو دفعة بعملة أجنبية تحتاج سعر صرف قبل اعتمادها. تُسجل الدفاتر بعملة الشركة.")}</p></div><a className="button button-secondary" href="/dashboard">{tr("العودة للوحة التحكم")}</a></header>
    {error && <div className="alert alert-error" role="alert">{error}</div>}{notice && <div className="alert alert-success" role="status">{notice}</div>}
    <section className="panel"><h2>{tr("مساحة العمل")}</h2><div className="form-grid">
      <label>{tr("المؤسسة")}<select value={organizationId} onChange={(e) => setOrganizationId(e.target.value)}>{organizations.map((o) => <option key={o.organization_id} value={o.organization_id}>{o.organizations?.name || o.organization_id}</option>)}</select></label>
      <label>{tr("الشركة")}<select value={companyId} onChange={(e) => setCompanyId(e.target.value)}>{companies.map((c) => <option key={c.id} value={c.id}>{c.legal_name}</option>)}</select></label>
    </div></section>
    <section className="panel"><h2>{tr("مستندات مسودة بعملة أجنبية")}</h2><div className="table-wrap"><table><thead><tr><th>{tr("رقم المستند")}</th><th>{tr("النوع")}</th><th>{tr("التاريخ")}</th><th>{tr("المبلغ")}</th><th>{tr("سعر الصرف")}</th><th>{tr("القيمة بعملة الشركة")}</th><th>{tr("حفظ")}</th></tr></thead><tbody>
      {documents.map((d) => { const rate = rates[d.document_id] ?? (d.exchange_rate ? String(Number(d.exchange_rate)) : ""); return <tr key={d.document_id}><td>{d.document_number}</td><td>{d.kind === "invoice" ? tr("فاتورة") : tr("تحصيل أو سداد")}</td><td>{d.document_date}</td><td>{money(d.amount)} {d.currency}</td>
        <td><input type="number" min="0" step="any" aria-label={tr("سعر الصرف")} value={rate} onChange={(e) => setRates({ ...rates, [d.document_id]: e.target.value })} /></td>
        <td>{Number(rate) > 0 ? money(Number(d.amount) * Number(rate)) + " " + d.base_currency : "—"}</td>
        <td><button disabled={saving || !(Number(rate) > 0)} onClick={() => void run(() => request("/v1/companies/" + companyId + "/foreign-currency-drafts/" + d.kind + "/" + d.document_id + "/exchange-rate", { method: "POST", body: JSON.stringify({ rate }) }), tr("تم حفظ سعر الصرف."))}>{tr("حفظ")}</button></td></tr>; })}
      {!documents.length && <tr><td colSpan={7}>{tr("لا توجد مستندات مسودة بعملة أجنبية.")}</td></tr>}
    </tbody></table></div></section>
    <section className="panel"><h2>{tr("حسابات فروق العملة")}</h2><p className="muted">{tr("تُستخدم عند السداد بسعر مختلف عن سعر الفاتورة. الحفظ يستبدل الإعداد السابق.")}</p><form className="form-grid" onSubmit={(e: FormEvent) => { e.preventDefault(); void run(() => request("/v1/companies/" + companyId + "/exchange-difference-accounts", { method: "POST", body: JSON.stringify({ gain_account_id: gain, loss_account_id: loss }) }), tr("تم حفظ حسابات فروق العملة.")); }}>
      <label>{tr("حساب أرباح العملة")}<select required value={gain} onChange={(e) => setGain(e.target.value)}><option value="">{tr("اختر الحساب")}</option>{options("revenue")}</select></label>
      <label>{tr("حساب خسائر العملة")}<select required value={loss} onChange={(e) => setLoss(e.target.value)}><option value="">{tr("اختر الحساب")}</option>{options("expense")}</select></label>
      <button disabled={saving || !companyId}>{tr("حفظ")}</button>
    </form></section>
    <section className="panel"><h2>{tr("إعادة تقييم نهاية الفترة")}</h2><p className="muted">{tr("تنشئ مسودة قيد بفرق العملة على الفواتير الأجنبية المفتوحة. بعد ترحيلها أنشئ قيد العكس في اليوم التالي ثم رحّله.")}</p>
      <form className="form-grid" onSubmit={(e: FormEvent) => { e.preventDefault(); void run(() => request("/v1/companies/" + companyId + "/fx-revaluations", { method: "POST", body: JSON.stringify({ as_of: asOf, rates: Object.fromEntries(closing.map((c) => [c.currency.toUpperCase(), c.rate])) }) }), tr("تم إنشاء مسودة قيد إعادة التقييم.")); }}>
        <label>{tr("تاريخ الإقفال")}<input required type="date" value={asOf} onChange={(e) => setAsOf(e.target.value)} /></label>
        {closing.map((c, index) => <div className="form-grid" key={index}>
          <label>{tr("العملة")}<input required pattern="[A-Za-z]{3}" maxLength={3} value={c.currency} onChange={(e) => setClosing(closing.map((x, i) => i === index ? { ...x, currency: e.target.value } : x))} /></label>
          <label>{tr("سعر الإقفال")}<input required type="number" min="0" step="any" value={c.rate} onChange={(e) => setClosing(closing.map((x, i) => i === index ? { ...x, rate: e.target.value } : x))} /></label>
        </div>)}
        <button type="button" className="button-secondary" onClick={() => setClosing([...closing, { currency: "", rate: "" }])}>{tr("إضافة عملة")}</button>
        <button disabled={saving || !companyId}>{tr("إنشاء مسودة القيد")}</button>
      </form>
      <div className="table-wrap"><table><thead><tr><th>{tr("التاريخ")}</th><th>{tr("الأسعار")}</th><th>{tr("قيد اليومية:")}</th><th>{tr("إجراء")}</th></tr></thead><tbody>
        {revaluations.map((r) => <tr key={r.id}><td>{r.as_of}</td><td>{Object.entries(r.rates).map(([k, v]) => k + " " + v).join(" · ")}</td><td>{r.journal_entry_id}</td><td><button type="button" disabled={saving} onClick={() => void run(() => reverse(r), tr("تم إنشاء مسودة قيد العكس."))}>{tr("إنشاء قيد العكس")}</button></td></tr>)}
        {!revaluations.length && <tr><td colSpan={4}>{tr("لا توجد إعادة تقييم بعد.")}</td></tr>}
      </tbody></table></div>
    </section>
  </main>;
}
