"use client";

import { tr, locale } from "@/lib/i18n";
import { useCallback, useEffect, useState } from "react";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string };
type Account = { id: string; code: string; name: string; account_type: string; is_active: boolean };
type Mapping = { id: string; account_id: string; activity: Activity };
type Activity = "cash" | "operating" | "investing" | "financing" | "unclassified";
type CashFlowRow = { month_start: string; activity: Exclude<Activity, "cash">; cash_inflows: string; cash_outflows: string; net_cash_flow: string; journal_count: number };
const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";
const money = (value: string | number) => new Intl.NumberFormat(locale(), { maximumFractionDigits: 4 }).format(Number(value || 0));
const labels: Record<Activity, string> = { cash: tr("نقدية / بنك"), operating: tr("تشغيلية"), investing: tr("استثمارية"), financing: tr("تمويلية"), unclassified: tr("غير مصنفة") };

export default function CashFlowPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [organizationId, setOrganizationId] = useState("");
  const [companyId, setCompanyId] = useState("");
  const [token, setToken] = useState("");
  const [accounts, setAccounts] = useState<Account[]>([]);
  const [mappings, setMappings] = useState<Mapping[]>([]);
  const [report, setReport] = useState<CashFlowRow[]>([]);
  const [fromMonth, setFromMonth] = useState("2026-01");
  const [toMonth, setToMonth] = useState("2026-12");
  const [loading, setLoading] = useState(true);
  const [savingAccount, setSavingAccount] = useState("");
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [selection, setSelection] = useState<Record<string, Activity>>({});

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
    const [accountResult, mappingResult, reportResult] = await Promise.all([
      request("/v1/companies/" + companyId + "/accounts"),
      request("/v1/companies/" + companyId + "/cash-flow-account-mappings"),
      request("/v1/companies/" + companyId + "/cash-flow-statement?from_month=" + fromMonth + "-01&to_month=" + toMonth + "-01"),
    ]);
    const accountRows: Account[] = accountResult.accounts || [];
    const mappingRows: Mapping[] = mappingResult.cash_flow_account_mappings || [];
    setAccounts(accountRows.filter(a => a.is_active));
    setMappings(mappingRows);
    setReport(reportResult.cash_flow_statement || []);
    setSelection(Object.fromEntries(mappingRows.map(m => [m.account_id, m.activity])));
  }, [companyId, token, fromMonth, toMonth, request]);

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
    setAccounts([]); setMappings([]); setReport([]); setSelection({});
  }, [companyId]);

  useEffect(() => {
    if (!companyId || !token) return;
    void loadData().catch(e => setError(e instanceof Error ? e.message : tr("تعذر تحميل التدفقات النقدية")));
  }, [companyId, token, loadData]);

  async function saveMapping(accountId: string, activity: Activity) {
    setSavingAccount(accountId); setError(""); setNotice("");
    try {
      await request("/v1/organizations/" + organizationId + "/companies/" + companyId + "/cash-flow-account-mappings", {
        method: "POST", body: JSON.stringify({ account_id: accountId, activity }),
      });
      await loadData();
      setNotice(tr("تم حفظ تصنيف الحساب."));
    } catch (e) { setError(e instanceof Error ? e.message : tr("تعذر حفظ التصنيف")); }
    finally { setSavingAccount(""); }
  }

  if (loading) return <main className="page-container" ><p>{tr("جارٍ تحميل التدفقات النقدية...")}</p></main>;

  const totalInflows = report.reduce((sum, row) => sum + Number(row.cash_inflows), 0);
  const totalOutflows = report.reduce((sum, row) => sum + Number(row.cash_outflows), 0);
  const totalNet = report.reduce((sum, row) => sum + Number(row.net_cash_flow), 0);

  return <main className="page-container" >
    <header className="page-header">
      <div><p className="eyebrow">{tr("ACCOUNTANT AI / إدارة النقدية")}</p><h1>{tr("تحليل التدفقات النقدية")}</h1><p>{tr("تصنيف حركة النقد من القيود المرحلة إلى تشغيلية واستثمارية وتمويلية.")}</p></div>
      <a className="button button-secondary" href="/dashboard">{tr("العودة للوحة التحكم")}</a>
    </header>
    {error && <div className="alert alert-error" role="alert">{error}</div>}
    {notice && <div className="alert alert-success" role="status">{notice}</div>}
    <section className="panel">
      <h2>{tr("مساحة العمل")}</h2>
      <div className="form-grid">
        <label>{tr("المؤسسة")}<select value={organizationId} onChange={e => setOrganizationId(e.target.value)}>{organizations.map(o => <option key={o.organization_id} value={o.organization_id}>{o.organizations?.name || o.organization_id}</option>)}</select></label>
        <label>{tr("الشركة")}<select value={companyId} onChange={e => setCompanyId(e.target.value)}>{companies.map(c => <option key={c.id} value={c.id}>{c.legal_name}</option>)}</select></label>
        <label>{tr("من شهر")}<input type="month" value={fromMonth} onChange={e => setFromMonth(e.target.value)} /></label>
        <label>{tr("إلى شهر")}<input type="month" value={toMonth} onChange={e => setToMonth(e.target.value)} /></label>
      </div>
    </section>
    <section className="panel">
      <h2>{tr("تصنيف الحسابات")}</h2>
      <p className="muted">{tr("صنّف كل حساب نقدية أو بنك على أنه نقدية/بنك، ثم صنّف الحسابات المقابلة إلى تشغيلية أو استثمارية أو تمويلية. الحسابات غير المصنفة تظهر في بند مستقل. يجب تصنيف جميع حسابات النقدية لتجنب اعتبار التحويلات الداخلية تدفقات خارجية.")}</p>
      <div className="table-wrap"><table><thead><tr><th>{tr("الحساب")}</th><th>{tr("نوع الحساب")}</th><th>{tr("التصنيف")}</th><th>{tr("حفظ")}</th></tr></thead><tbody>
        {accounts.map(account => {
          const activity = selection[account.id] || "unclassified";
          return <tr key={account.id}>
            <td>{account.code} — {account.name}</td><td>{account.account_type}</td>
            <td><select value={activity} onChange={e => setSelection(current => ({ ...current, [account.id]: e.target.value as Activity }))}>
              {account.account_type === "asset" && <option value="cash">{labels.cash}</option>}
              <option value="operating">{labels.operating}</option>
              <option value="investing">{labels.investing}</option>
              <option value="financing">{labels.financing}</option>
              <option value="unclassified">{labels.unclassified}</option>
            </select></td>
            <td><button disabled={savingAccount === account.id} onClick={() => void saveMapping(account.id, activity)}>{savingAccount === account.id ? tr("جارٍ الحفظ...") : tr("حفظ التصنيف")}</button></td>
          </tr>;
        })}
        {!accounts.length && <tr><td colSpan={4}>{tr("لا توجد حسابات نشطة.")}</td></tr>}
      </tbody></table></div>
    </section>
    <section className="panel">
      <h2>{tr("ملخص الفترة")}</h2>
      <div className="summary-grid">
        <div><span>{tr("المتحصلات")}</span><strong>{money(totalInflows)}</strong></div>
        <div><span>{tr("المدفوعات")}</span><strong>{money(totalOutflows)}</strong></div>
        <div><span>{tr("صافي الحركة")}</span><strong>{money(totalNet)}</strong></div>
      </div>
    </section>
    <section className="panel">
      <h2>{tr("حركة النقد حسب النشاط")}</h2>
      <p className="muted">{tr("التقرير مبني على القيود المرحلة فقط. التحويلات بين حسابات النقد المصنفة نقدية تُستبعد من التدفق الصافي. هذا تحليل لحركة النقد حسب تصنيف الحسابات، وليس قائمة تدفقات نقدية قانونية كاملة؛ لا يعرض الأرصدة الافتتاحية والختامية ولا يحل محل مراجعة المحاسب.")}</p>
      <div className="table-wrap"><table><thead><tr><th>{tr("الشهر")}</th><th>{tr("النشاط")}</th><th>{tr("المتحصلات")}</th><th>{tr("المدفوعات")}</th><th>{tr("الصافي")}</th><th>{tr("عدد القيود")}</th></tr></thead><tbody>
        {report.map(row => <tr key={row.month_start + row.activity}>
          <td>{row.month_start}</td><td>{labels[row.activity]}</td><td>{money(row.cash_inflows)}</td><td>{money(row.cash_outflows)}</td><td>{money(row.net_cash_flow)}</td><td>{row.journal_count}</td>
        </tr>)}
        {!report.length && <tr><td colSpan={6}>{tr("لا توجد حركة نقدية مصنفة في الفترة المحددة.")}</td></tr>}
      </tbody></table></div>
    </section>
  </main>;
}
