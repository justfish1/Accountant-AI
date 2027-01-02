"use client";

import { tr, locale } from "@/lib/i18n";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string; base_currency?: string };
type Account = { id: string; code: string; name: string; account_type: "revenue" | "expense" | string; is_active: boolean };
type Budget = { id: string; name: string; starts_on: string; ends_on: string; status: "draft" | "approved"; created_at: string };
type BudgetRow = { budget_id: string; budget_name: string; budget_status: string; account_id: string; account_code: string; account_name: string; account_type: string; month_start: string; budget_amount: string; actual_amount: string; variance_amount: string };
type DraftLine = { id: string; account_id: string; month_start: string; budget_amount: string };
const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";
const money = (value: string | number) => new Intl.NumberFormat(locale(), { maximumFractionDigits: 4 }).format(Number(value || 0));

export default function BudgetsPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [organizationId, setOrganizationId] = useState("");
  const [companyId, setCompanyId] = useState("");
  const [token, setToken] = useState("");
  const [accounts, setAccounts] = useState<Account[]>([]);
  const [budgets, setBudgets] = useState<Budget[]>([]);
  const [report, setReport] = useState<BudgetRow[]>([]);
  const [name, setName] = useState(tr("موازنة 2026"));
  const [startsOn, setStartsOn] = useState("2026-01-01");
  const [endsOn, setEndsOn] = useState("2026-12-31");
  const [lines, setLines] = useState<DraftLine[]>([{ id: "line-1", account_id: "", month_start: "2026-01-01", budget_amount: "" }]);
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

  const loadData = useCallback(async () => {
    if (!companyId || !token) return;
    const [accountResult, budgetResult, reportResult] = await Promise.all([
      request("/v1/companies/" + companyId + "/accounts"),
      request("/v1/companies/" + companyId + "/budgets"),
      request("/v1/companies/" + companyId + "/budget-vs-actual"),
    ]);
    const rows: Account[] = accountResult.accounts || [];
    setAccounts(rows.filter(a => a.is_active && (a.account_type === "revenue" || a.account_type === "expense")));
    setBudgets(budgetResult.budgets || []);
    setReport(reportResult.budget_vs_actual || []);
    setLines(current => current.map(line => ({ ...line, account_id: line.account_id || rows.find(a => a.is_active && (a.account_type === "revenue" || a.account_type === "expense"))?.id || "" })));
  }, [companyId, token, request]);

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
        if (active) {
          const rows: Organization[] = body.organizations || [];
          setOrganizations(rows);
          setOrganizationId(rows[0]?.organization_id || "");
        }
      } catch (e) {
        if (active) setError(e instanceof Error ? e.message : tr("تعذر تحميل البيانات"));
      } finally { if (active) setLoading(false); }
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
  }, [organizationId, token, request]);

  useEffect(() => {
    setAccounts([]);
    setBudgets([]);
    setReport([]);
    setLines(current => current.map(line => ({ ...line, account_id: "" })));
  }, [companyId]);

  useEffect(() => {
    if (!companyId || !token) return;
    void loadData().catch(e => setError(e instanceof Error ? e.message : tr("تعذر تحميل الموازنات")));
  }, [companyId, token, loadData]);

  async function runAction(action: () => Promise<void>, success: string) {
    setSaving(true); setError(""); setNotice("");
    try { await action(); await loadData(); setNotice(success); }
    catch (e) { setError(e instanceof Error ? e.message : tr("تعذر تنفيذ العملية")); }
    finally { setSaving(false); }
  }

  function updateLine(id: string, patch: Partial<DraftLine>) {
    setLines(current => current.map(line => line.id === id ? { ...line, ...patch } : line));
  }

  async function createBudget(event: FormEvent) {
    event.preventDefault();
    await runAction(async () => {
      await request("/v1/organizations/" + organizationId + "/companies/" + companyId + "/budgets", {
        method: "POST",
        body: JSON.stringify({
          name, starts_on: startsOn, ends_on: endsOn,
          lines: lines.map(line => ({ account_id: line.account_id, month_start: line.month_start, budget_amount: line.budget_amount })),
        }),
      });
      setLines([{ id: crypto.randomUUID(), account_id: accounts[0]?.id || "", month_start: startsOn, budget_amount: "" }]);
    }, tr("تم حفظ الموازنة كمسودة. لا تظهر في مقارنة الأداء إلا بعد اعتمادها."));
  }

  async function approveBudget(budgetId: string) {
    await runAction(async () => {
      await request("/v1/companies/" + companyId + "/budgets/" + budgetId + "/approve", { method: "POST" });
    }, tr("تم اعتماد الموازنة. قدّم الاعتماد من مستخدم منفصل عن منشئها."));
  }

  if (loading) return <main className="page-container" ><p>{tr("جارٍ تحميل الموازنات...")}</p></main>;

  return <main className="page-container" >
    <header className="page-header">
      <div><p className="eyebrow">{tr("ACCOUNTANT AI / التخطيط المالي")}</p><h1>{tr("الموازنات ومقارنة الأداء")}</h1><p>{tr("موازنات شهرية للإيرادات والمصروفات، ومقارنة بالمبالغ المرحلة فعلياً.")}</p></div>
      <a className="button button-secondary" href="/dashboard">{tr("العودة للوحة التحكم")}</a>
    </header>
    {error && <div className="alert alert-error" role="alert">{error}</div>}
    {notice && <div className="alert alert-success" role="status">{notice}</div>}
    <section className="panel">
      <h2>{tr("مساحة العمل")}</h2>
      <div className="form-grid">
        <label>{tr("المؤسسة")}<select value={organizationId} onChange={e => setOrganizationId(e.target.value)}>{organizations.map(o => <option key={o.organization_id} value={o.organization_id}>{o.organizations?.name || o.organization_id}</option>)}</select></label>
        <label>{tr("الشركة")}<select value={companyId} onChange={e => setCompanyId(e.target.value)}>{companies.map(c => <option key={c.id} value={c.id}>{c.legal_name}</option>)}</select></label>
      </div>
    </section>
    <section className="panel">
      <h2>{tr("إنشاء موازنة")}</h2>
      <form className="form-grid" onSubmit={createBudget}>
        <label>{tr("اسم الموازنة")}<input required minLength={1} maxLength={160} value={name} onChange={e => setName(e.target.value)} /></label>
        <label>{tr("بداية المدة")}<input required type="date" value={startsOn} onChange={e => setStartsOn(e.target.value)} /></label>
        <label>{tr("نهاية المدة")}<input required type="date" value={endsOn} onChange={e => setEndsOn(e.target.value)} /></label>
        <div className="full-width">
          <h3>{tr("بنود الموازنة")}</h3>
          <div className="table-wrap"><table><thead><tr><th>{tr("الحساب")}</th><th>{tr("الشهر")}</th><th>{tr("المبلغ")}</th><th>{tr("إجراء")}</th></tr></thead><tbody>
            {lines.map(line => <tr key={line.id}>
              <td><select required value={line.account_id} onChange={e => updateLine(line.id, { account_id: e.target.value })}><option value="">{tr("اختر حساباً")}</option>{accounts.map(a => <option key={a.id} value={a.id}>{a.code} — {a.name} ({a.account_type === "revenue" ? tr("إيراد") : tr("مصروف")})</option>)}</select></td>
              <td><input required type="month" value={line.month_start.slice(0, 7)} onChange={e => updateLine(line.id, { month_start: e.target.value + "-01" })} /></td>
              <td><input required type="number" min="0.0001" step="0.0001" value={line.budget_amount} onChange={e => updateLine(line.id, { budget_amount: e.target.value })} /></td>
              <td><button type="button" className="outline-button" disabled={lines.length <= 1} onClick={() => setLines(current => current.filter(x => x.id !== line.id))}>{tr("حذف")}</button></td>
            </tr>)}
          </tbody></table></div>
          <button type="button" className="outline-button" onClick={() => setLines(current => [...current, { id: crypto.randomUUID(), account_id: accounts[0]?.id || "", month_start: startsOn, budget_amount: "" }])}>{tr("+ إضافة بند")}</button>
        </div>
        <p className="muted full-width">{tr("تقبل الموازنة من شهر إلى 12 شهراً كاملاً. البنود لحسابات الإيرادات والمصروفات فقط، والمقارنة تستخدم القيود المرحلة فقط. لا تُنشئ الموازنة قيوداً محاسبية.")}</p>
        <button disabled={saving || !companyId || accounts.length === 0 || lines.some(line => !line.account_id || !line.budget_amount)}>{tr("حفظ كمسودة")}</button>
      </form>
    </section>
    <section className="panel">
      <h2>{tr("سجل الموازنات")}</h2>
      <div className="table-wrap"><table><thead><tr><th>{tr("الموازنة")}</th><th>{tr("الفترة")}</th><th>{tr("الحالة")}</th><th>{tr("الإجراء")}</th></tr></thead><tbody>
        {budgets.map(b => <tr key={b.id}><td>{b.name}</td><td>{b.starts_on} — {b.ends_on}</td><td>{b.status === "approved" ? tr("معتمدة") : tr("مسودة")}</td><td>{b.status === "draft" ? <button disabled={saving} onClick={() => void approveBudget(b.id)}>{tr("اعتماد")}</button> : "—"}</td></tr>)}
        {!budgets.length && <tr><td colSpan={4}>{tr("لا توجد موازنات بعد.")}</td></tr>}
      </tbody></table></div>
    </section>
    <section className="panel">
      <h2>{tr("مقارنة الموازنة بالفعلي")}</h2>
      <p className="muted">{tr("يعرض التقرير الموازنات المعتمدة فقط. الفعلي محسوب من القيود المرحلة خلال الشهر؛ المسودات والقيود غير المرحلة مستبعدة.")}</p>
      <div className="table-wrap"><table><thead><tr><th>{tr("الموازنة")}</th><th>{tr("الشهر")}</th><th>{tr("الحساب")}</th><th>{tr("النوع")}</th><th>{tr("الموازنة")}</th><th>{tr("الفعلي")}</th><th>{tr("الفرق (فعلي − موازنة)")}</th></tr></thead><tbody>
        {report.map(row => <tr key={row.budget_id + row.account_id + row.month_start}>
          <td>{row.budget_name}</td><td>{row.month_start}</td><td>{row.account_code} — {row.account_name}</td>
          <td>{row.account_type === "revenue" ? tr("إيراد") : tr("مصروف")}</td>
          <td>{money(row.budget_amount)}</td><td>{money(row.actual_amount)}</td><td>{money(row.variance_amount)}</td>
        </tr>)}
        {!report.length && <tr><td colSpan={7}>{tr("لا توجد موازنات معتمدة تحتوي على بنود بعد.")}</td></tr>}
      </tbody></table></div>
    </section>
  </main>;
}
