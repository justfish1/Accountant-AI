"use client";

import { downloadCsv } from "@/lib/csv-download";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { locale, tr } from "@/lib/i18n";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string };
type Row = { code: string; name: string; account_type: string; mixed_types: boolean; balance: string; eliminated: boolean };
type Report = { rows: Row[]; elimination_difference: string; companies: string[]; excluded_companies: string[] };

const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";
const money = (v: string | number) => new Intl.NumberFormat(locale(), { minimumFractionDigits: 2, maximumFractionDigits: 2 }).format(Number(v || 0));

export default function GroupReportPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [organizationId, setOrganizationId] = useState("");
  const [companyId, setCompanyId] = useState("");
  const [token, setToken] = useState("");
  const [asOf, setAsOf] = useState(new Date().toISOString().slice(0, 10));
  const [currency, setCurrency] = useState("EGP");
  const [codes, setCodes] = useState("");
  const [report, setReport] = useState<Report | null>(null);
  const [error, setError] = useState("");

  const request = useCallback(async (path: string, init: RequestInit = {}) => {
    const response = await fetch(API + path, { ...init, headers: { Authorization: "Bearer " + token, "Content-Type": "application/json" }, cache: "no-store" });
    const body = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(tr("تعذر تنفيذ الطلب"));
    return body;
  }, [token]);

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

  useEffect(() => { setReport(null); setError(""); }, [organizationId, asOf, currency, codes]);

  async function show(e: FormEvent) {
    e.preventDefault();
    setError("");
    const query = new URLSearchParams({ as_of: asOf, currency });
    codes.split(/[,،\s]+/).filter(Boolean).forEach((code) => query.append("eliminate", code));
    try { setReport(await request("/v1/organizations/" + organizationId + "/group-trial-balance?" + query.toString())); }
    catch (err) { setReport(null); setError(err instanceof Error ? err.message : tr("تعذر تنفيذ العملية")); }
  }

  const kept = report ? report.rows.filter((r) => !r.eliminated) : [];
  const debit = kept.reduce((sum, r) => sum + Math.max(Number(r.balance), 0), 0);
  const credit = kept.reduce((sum, r) => sum + Math.max(-Number(r.balance), 0), 0);

  return <main className="page-container">
    <header className="page-header"><div><p className="eyebrow">{tr("ACCOUNTANT AI / المجموعة")}</p><h1>{tr("ميزان المراجعة المجمع")}</h1><p>{tr("يجمع أرصدة شركات المؤسسة حسب كود الحساب. ليس قوائم مالية موحدة كاملة: لا يعالج حقوق الأقلية ولا ترجمة العملات.")}</p></div><a className="button button-secondary" href="/dashboard">{tr("العودة للوحة التحكم")}</a></header>
    {error && <div className="alert alert-error" role="alert">{error}</div>}
    <section className="panel"><form className="form-grid" onSubmit={show}>
      <label>{tr("المؤسسة")}<select value={organizationId} onChange={(e) => setOrganizationId(e.target.value)}>{organizations.map((o) => <option key={o.organization_id} value={o.organization_id}>{o.organizations?.name || o.organization_id}</option>)}</select></label>
      <label>{tr("التاريخ")}<input required type="date" value={asOf} onChange={(e) => setAsOf(e.target.value)} /></label>
      <label>{tr("العملة")}<input required pattern="[A-Za-z]{3}" maxLength={3} value={currency} onChange={(e) => setCurrency(e.target.value)} /></label>
      <label>{tr("أكواد الحسابات البينية للاستبعاد (اختياري)")}<input value={codes} onChange={(e) => setCodes(e.target.value)} placeholder="1900, 2900" /></label>
      <button disabled={!organizationId}>{tr("عرض التقرير")}</button>
    </form></section>
    {report && <section className="panel"><p className="muted">{tr("الشركات المشمولة:")} {report.companies.join(" · ") || "—"}</p>
      {report.excluded_companies.length > 0 && <div className="alert alert-error" role="alert">{tr("شركات مستبعدة لأن عملتها مختلفة:")} {report.excluded_companies.join(" · ")}</div>}
      {Number(report.elimination_difference) !== 0 && <div className="alert alert-error" role="alert">{tr("الأرصدة البينية المستبعدة غير متطابقة. الفرق: {0}", money(report.elimination_difference))}</div>}
      <button type="button" className="button-secondary" onClick={() => downloadCsv("group-trial-balance-" + asOf + ".csv", [tr("الكود"), tr("الحساب"), tr("مدين"), tr("دائن")], kept.map((r) => [r.code, r.name, Math.max(Number(r.balance), 0), Math.max(-Number(r.balance), 0)]))}>{tr("تصدير CSV")}</button>
      <div className="table-wrap"><table><thead><tr><th>{tr("الكود")}</th><th>{tr("الحساب")}</th><th>{tr("مدين")}</th><th>{tr("دائن")}</th></tr></thead><tbody>
        {report.rows.map((r) => <tr key={r.code}><td>{r.code}</td><td>{r.name}{r.mixed_types ? " " + tr("(نوع الحساب مختلف بين الشركات)") : ""}{r.eliminated ? " " + tr("(مستبعد)") : ""}</td><td>{Number(r.balance) > 0 ? money(r.balance) : ""}</td><td>{Number(r.balance) < 0 ? money(-Number(r.balance)) : ""}</td></tr>)}
        {!report.rows.length && <tr><td colSpan={4}>{tr("لا توجد أرصدة مرحلة.")}</td></tr>}
      </tbody><tfoot><tr><th colSpan={2}>{tr("الإجمالي بعد الاستبعاد")}</th><th>{money(debit)}</th><th>{money(credit)}</th></tr></tfoot></table></div>
    </section>}
  </main>;
}
