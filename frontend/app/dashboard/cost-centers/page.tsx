"use client";

import { useCallback, useEffect, useState, type FormEvent } from "react";
import { locale, tr } from "@/lib/i18n";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string };
type Center = { id: string; code: string; name: string; is_active: boolean };
type Line = { line_id: string; entry_number: number; entry_date: string; description: string; account_code: string; account_name: string; debit: string; credit: string; cost_center_id: string | null };
type Row = { cost_center_id: string | null; code: string | null; name: string | null; revenue: string; expense: string; net: string };

const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";
const money = (v: string | number) => new Intl.NumberFormat(locale(), { minimumFractionDigits: 2, maximumFractionDigits: 2 }).format(Number(v || 0));
const errorLabel: Record<string, string> = {
  "Cost center code already exists": tr("كود مركز التكلفة مستخدم من قبل"),
  "Cost centers can only change on original draft entries": tr("لا يمكن تغيير مركز التكلفة إلا على قيد ما زال مسودة"),
  "Cost centers apply to revenue and expense lines only": tr("مراكز التكلفة تخص سطور الإيرادات والمصروفات فقط"),
  "Cost center not available": tr("مركز التكلفة غير متاح"),
};

export default function CostCentersPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [organizationId, setOrganizationId] = useState("");
  const [companyId, setCompanyId] = useState("");
  const [token, setToken] = useState("");
  const [centers, setCenters] = useState<Center[]>([]);
  const [lines, setLines] = useState<Line[]>([]);
  const [rows, setRows] = useState<Row[]>([]);
  const [code, setCode] = useState("");
  const [name, setName] = useState("");
  const [from, setFrom] = useState(new Date().getFullYear() + "-01-01");
  const [to, setTo] = useState(new Date().toISOString().slice(0, 10));
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");

  const request = useCallback(async (path: string, init: RequestInit = {}) => {
    const response = await fetch(API + path, { ...init, headers: { Authorization: "Bearer " + token, "Content-Type": "application/json" }, cache: "no-store" });
    const body = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(errorLabel[body.detail] || tr("تعذر تنفيذ الطلب"));
    return body;
  }, [token]);

  const load = useCallback(async () => {
    if (!companyId || !token) return;
    const [c, l] = await Promise.all([
      request("/v1/companies/" + companyId + "/cost-centers"),
      request("/v1/companies/" + companyId + "/cost-center-draft-lines"),
    ]);
    setCenters(c.cost_centers || []);
    setLines(l.lines || []);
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
    setCenters([]); setLines([]); setRows([]); setError("");
    void load().catch((e: Error) => setError(e.message));
  }, [load]);

  async function run(fn: () => Promise<unknown>) {
    setSaving(true); setError("");
    try { await fn(); await load(); }
    catch (e) { setError(e instanceof Error ? e.message : tr("تعذر تنفيذ العملية")); }
    finally { setSaving(false); }
  }

  async function add(e: FormEvent) {
    e.preventDefault();
    await run(async () => {
      await request("/v1/companies/" + companyId + "/cost-centers", { method: "POST", body: JSON.stringify({ code, name }) });
      setCode(""); setName("");
    });
  }

  async function report(e: FormEvent) {
    e.preventDefault();
    await run(async () => {
      const result = await request("/v1/companies/" + companyId + "/cost-center-report?from_date=" + from + "&to_date=" + to);
      setRows(result.rows || []);
    });
  }

  return <main className="page-container">
    <header className="page-header"><div><p className="eyebrow">{tr("ACCOUNTANT AI / المحاسبة")}</p><h1>{tr("مراكز التكلفة")}</h1><p>{tr("وزّع سطور الإيرادات والمصروفات على الفروع أو الأقسام وقارن نتائجها.")}</p></div><a className="button button-secondary" href="/dashboard">{tr("العودة للوحة التحكم")}</a></header>
    {error && <div className="alert alert-error" role="alert">{error}</div>}
    <section className="panel"><h2>{tr("مساحة العمل")}</h2><div className="form-grid">
      <label>{tr("المؤسسة")}<select value={organizationId} onChange={(e) => setOrganizationId(e.target.value)}>{organizations.map((o) => <option key={o.organization_id} value={o.organization_id}>{o.organizations?.name || o.organization_id}</option>)}</select></label>
      <label>{tr("الشركة")}<select value={companyId} onChange={(e) => setCompanyId(e.target.value)}>{companies.map((c) => <option key={c.id} value={c.id}>{c.legal_name}</option>)}</select></label>
    </div></section>
    <section className="panel"><h2>{tr("إضافة مركز تكلفة")}</h2><form className="form-grid" onSubmit={add}>
      <label>{tr("الكود")}<input required maxLength={30} value={code} onChange={(e) => setCode(e.target.value)} /></label>
      <label>{tr("الاسم")}<input required maxLength={160} value={name} onChange={(e) => setName(e.target.value)} /></label>
      <button disabled={saving || !companyId}>{tr("حفظ")}</button>
    </form><p className="muted">{centers.map((c) => c.code + " - " + c.name).join(" · ") || tr("لا توجد مراكز تكلفة بعد.")}</p></section>
    <section className="panel"><h2>{tr("سطور القيود المسودة")}</h2><p className="muted">{tr("يتم اختيار المركز قبل اعتماد القيد؛ بعد الاعتماد يصبح ثابتاً.")}</p><div className="table-wrap"><table><thead><tr><th>{tr("رقم القيد")}</th><th>{tr("البيان")}</th><th>{tr("الحساب")}</th><th>{tr("مدين")}</th><th>{tr("دائن")}</th><th>{tr("مركز التكلفة")}</th></tr></thead><tbody>
      {lines.map((l) => <tr key={l.line_id}><td>{l.entry_number}<small>{l.entry_date}</small></td><td>{l.description}</td><td>{l.account_code} - {l.account_name}</td><td>{money(l.debit)}</td><td>{money(l.credit)}</td><td>
        <select aria-label={tr("مركز التكلفة")} disabled={saving} value={l.cost_center_id || ""} onChange={(e) => { const value = e.target.value; void run(() => request("/v1/companies/" + companyId + "/journal-lines/" + l.line_id + "/cost-center", { method: "PATCH", body: JSON.stringify({ cost_center_id: value || null }) })); }}>
          <option value="">{tr("بدون مركز")}</option>{centers.filter((c) => c.is_active).map((c) => <option key={c.id} value={c.id}>{c.code} - {c.name}</option>)}
        </select></td></tr>)}
      {!lines.length && <tr><td colSpan={6}>{tr("لا توجد سطور إيرادات أو مصروفات في قيود مسودة.")}</td></tr>}
    </tbody></table></div></section>
    <section className="panel"><h2>{tr("تقرير مراكز التكلفة")}</h2><form className="form-grid" onSubmit={report}>
      <label>{tr("من تاريخ")}<input required type="date" value={from} onChange={(e) => setFrom(e.target.value)} /></label>
      <label>{tr("إلى تاريخ")}<input required type="date" value={to} onChange={(e) => setTo(e.target.value)} /></label>
      <button disabled={saving || !companyId}>{tr("عرض التقرير")}</button>
    </form>{rows.length > 0 && <div className="table-wrap"><table><thead><tr><th>{tr("مركز التكلفة")}</th><th>{tr("الإيرادات")}</th><th>{tr("المصروفات")}</th><th>{tr("الصافي")}</th></tr></thead><tbody>
      {rows.map((r) => <tr key={r.cost_center_id || "none"}><td>{r.code ? r.code + " - " + r.name : tr("غير موزع")}</td><td>{money(r.revenue)}</td><td>{money(r.expense)}</td><td>{money(r.net)}</td></tr>)}
    </tbody></table></div>}</section>
  </main>;
}
