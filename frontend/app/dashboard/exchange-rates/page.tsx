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
    setDocuments([]); setRates({}); setGain(""); setLoss(""); setError(""); setNotice("");
    void load().catch((e: Error) => setError(e.message));
  }, [load]);

  async function run(fn: () => Promise<unknown>, message: string) {
    setSaving(true); setError(""); setNotice("");
    try { await fn(); await load(); setNotice(message); }
    catch (e) { setError(e instanceof Error ? e.message : tr("تعذر تنفيذ العملية")); }
    finally { setSaving(false); }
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
  </main>;
}
