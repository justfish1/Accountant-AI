"use client";

import { useCallback, useEffect, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string };
type Account = { id: string; code: string; name: string; account_type: string; is_active: boolean };
type JournalEntry = { id: string; entry_number: number | null; entry_date: string; description: string; status: string };
type FixedAsset = { asset_id: string; asset_number: string; name: string; acquisition_date: string; placed_in_service_date: string; acquisition_cost: string; residual_value: string; useful_life_months: number; asset_status: string; accumulated_depreciation: string; net_book_value: string; remaining_depreciable_base: string };
type DepreciationLine = { id: string; asset_id: string; depreciation_amount: string };
type DepreciationRun = { id: string; month_start: string; status: string; journal_entry_id: string | null; journal_entries?: { status: string } | null; fixed_asset_depreciation_lines: DepreciationLine[] };
const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";
const money = (value: string | number) => new Intl.NumberFormat("ar-EG", { maximumFractionDigits: 4 }).format(Number(value || 0));

export default function FixedAssetsPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [organizationId, setOrganizationId] = useState("");
  const [companyId, setCompanyId] = useState("");
  const [token, setToken] = useState("");
  const [accounts, setAccounts] = useState<Account[]>([]);
  const [postedJournals, setPostedJournals] = useState<JournalEntry[]>([]);
  const [assets, setAssets] = useState<FixedAsset[]>([]);
  const [runs, setRuns] = useState<DepreciationRun[]>([]);
  const [assetNumber, setAssetNumber] = useState("");
  const [assetName, setAssetName] = useState("");
  const [acquisitionDate, setAcquisitionDate] = useState("2026-01-10");
  const [placedInServiceDate, setPlacedInServiceDate] = useState("2026-01-15");
  const [acquisitionCost, setAcquisitionCost] = useState("");
  const [residualValue, setResidualValue] = useState("0");
  const [usefulLifeMonths, setUsefulLifeMonths] = useState("60");
  const [assetAccountId, setAssetAccountId] = useState("");
  const [accumulatedAccountId, setAccumulatedAccountId] = useState("");
  const [expenseAccountId, setExpenseAccountId] = useState("");
  const [acquisitionJournalId, setAcquisitionJournalId] = useState("");
  const [depreciationMonth, setDepreciationMonth] = useState("2026-02");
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

  const loadData = useCallback(async () => {
    if (!companyId || !token) return;
    const [accountResult, journalResult, assetResult, runResult] = await Promise.all([
      request("/v1/companies/" + companyId + "/accounts"),
      request("/v1/companies/" + companyId + "/journal-entries?status=posted&limit=200"),
      request("/v1/companies/" + companyId + "/fixed-assets"),
      request("/v1/companies/" + companyId + "/fixed-asset-depreciation-runs"),
    ]);
    const accountRows: Account[] = accountResult.accounts || [];
    setAccounts(accountRows);
    setPostedJournals(journalResult.journal_entries || []);
    setAssets(assetResult.fixed_assets || []);
    setRuns(runResult.depreciation_runs || []);
    const defaultAssetAccount = accountRows.find(a => a.account_type === "asset" && a.is_active);
    const defaultAccumulatedAccount = accountRows.find(a => a.account_type === "asset" && a.is_active && a.id !== defaultAssetAccount?.id);
    setAssetAccountId(current => current || defaultAssetAccount?.id || "");
    setAccumulatedAccountId(current => current || defaultAccumulatedAccount?.id || "");
    setExpenseAccountId(current => current || accountRows.find(a => a.account_type === "expense" && a.is_active)?.id || "");
    setAcquisitionJournalId(current => current || (journalResult.journal_entries || [])[0]?.id || "");
  }, [companyId, token, request, assetAccountId]);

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
        if (active) {
          const rows: Organization[] = body.organizations || [];
          setOrganizations(rows);
          setOrganizationId(rows[0]?.organization_id || "");
        }
      } catch (e) {
        if (active) setError(e instanceof Error ? e.message : "تعذر تحميل البيانات");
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
    }).catch(e => { if (active) setError(e instanceof Error ? e.message : "تعذر تحميل الشركات"); });
    return () => { active = false; };
  }, [organizationId, token, request]);

  useEffect(() => {
    setAccounts([]);
    setPostedJournals([]);
    setAssets([]);
    setRuns([]);
    setAssetAccountId("");
    setAccumulatedAccountId("");
    setExpenseAccountId("");
    setAcquisitionJournalId("");
  }, [companyId]);

  useEffect(() => {
    if (!companyId || !token) return;
    void loadData().catch(e => setError(e instanceof Error ? e.message : "تعذر تحميل الأصول الثابتة"));
  }, [companyId, token, loadData]);

  async function runAction(action: () => Promise<void>, success: string) {
    setSaving(true); setError(""); setNotice("");
    try { await action(); await loadData(); setNotice(success); }
    catch (e) { setError(e instanceof Error ? e.message : "تعذر تنفيذ العملية"); }
    finally { setSaving(false); }
  }

  async function createAsset(event: FormEvent) {
    event.preventDefault();
    await runAction(async () => {
      await request("/v1/organizations/" + organizationId + "/companies/" + companyId + "/fixed-assets", {
        method: "POST",
        body: JSON.stringify({
          asset_number: assetNumber, name: assetName, acquisition_date: acquisitionDate,
          placed_in_service_date: placedInServiceDate, acquisition_cost: acquisitionCost,
          residual_value: residualValue, useful_life_months: Number(usefulLifeMonths),
          asset_account_id: assetAccountId, accumulated_depreciation_account_id: accumulatedAccountId,
          depreciation_expense_account_id: expenseAccountId, acquisition_journal_entry_id: acquisitionJournalId,
        }),
      });
      setAssetNumber(""); setAssetName(""); setAcquisitionCost("");
    }, "تم تسجيل الأصل الثابت وربطه بقيد الاستحواذ المُرحّل.");
  }

  async function createRun(event: FormEvent) {
    event.preventDefault();
    await runAction(async () => {
      await request("/v1/companies/" + companyId + "/fixed-asset-depreciation-runs", {
        method: "POST", body: JSON.stringify({ month_start: depreciationMonth + "-01" }),
      });
    }, "تم إنشاء مسودة الإهلاك. اعتمد ورحّل قيد اليومية قبل تحديث سجل الأصول.");
  }

  async function postRun(runId: string) {
    await runAction(async () => {
      await request("/v1/companies/" + companyId + "/fixed-asset-depreciation-runs/" + runId + "/post", { method: "POST" });
    }, "تم ترحيل الإهلاك وتحديث القيم الدفترية للأصول.");
  }

  if (loading) return <main className="page-container" dir="rtl"><p>جارٍ تحميل الأصول الثابتة...</p></main>;

  return <main className="page-container" dir="rtl">
    <header className="page-header">
      <div><p className="eyebrow">ACCOUNTANT AI / الأصول الثابتة</p><h1>سجل الأصول والإهلاك</h1><p>تسجيل الأصول وربطها بقيد استحواذ مرحّل، ثم احتساب إهلاك شهري بطريقة القسط الثابت.</p></div>
      <a className="button button-secondary" href="/dashboard">العودة للوحة التحكم</a>
    </header>
    {error && <div className="alert alert-error" role="alert">{error}</div>}
    {notice && <div className="alert alert-success" role="status">{notice}</div>}
    <section className="panel">
      <h2>مساحة العمل</h2>
      <div className="form-grid">
        <label>المؤسسة<select value={organizationId} onChange={e => setOrganizationId(e.target.value)}>{organizations.map(o => <option key={o.organization_id} value={o.organization_id}>{o.organizations?.name || o.organization_id}</option>)}</select></label>
        <label>الشركة<select value={companyId} onChange={e => setCompanyId(e.target.value)}>{companies.map(c => <option key={c.id} value={c.id}>{c.legal_name}</option>)}</select></label>
      </div>
    </section>
    <section className="panel">
      <h2>تسجيل أصل ثابت</h2>
      <form className="form-grid" onSubmit={createAsset}>
        <label>رقم الأصل<input required maxLength={80} value={assetNumber} onChange={e => setAssetNumber(e.target.value)} /></label>
        <label>اسم الأصل<input required maxLength={200} value={assetName} onChange={e => setAssetName(e.target.value)} /></label>
        <label>تاريخ الشراء<input required type="date" value={acquisitionDate} onChange={e => setAcquisitionDate(e.target.value)} /></label>
        <label>تاريخ بدء الاستخدام<input required type="date" value={placedInServiceDate} onChange={e => setPlacedInServiceDate(e.target.value)} /></label>
        <label>تكلفة الأصل<input required type="number" min="0.0001" step="0.0001" value={acquisitionCost} onChange={e => setAcquisitionCost(e.target.value)} /></label>
        <label>القيمة التخريدية<input required type="number" min="0" step="0.0001" value={residualValue} onChange={e => setResidualValue(e.target.value)} /></label>
        <label>العمر الإنتاجي (بالشهور)<input required type="number" min="1" max="600" step="1" value={usefulLifeMonths} onChange={e => setUsefulLifeMonths(e.target.value)} /></label>
        <label>حساب الأصل<select required value={assetAccountId} onChange={e => setAssetAccountId(e.target.value)}><option value="">اختر حساب أصل</option>{accounts.filter(a => a.account_type === "asset" && a.is_active).map(a => <option key={a.id} value={a.id}>{a.code} — {a.name}</option>)}</select></label>
        <label>حساب مجمع الإهلاك<select required value={accumulatedAccountId} onChange={e => setAccumulatedAccountId(e.target.value)}><option value="">اختر حساب مجمع الإهلاك</option>{accounts.filter(a => a.account_type === "asset" && a.is_active && a.id !== assetAccountId).map(a => <option key={a.id} value={a.id}>{a.code} — {a.name}</option>)}</select></label>
        <label>حساب مصروف الإهلاك<select required value={expenseAccountId} onChange={e => setExpenseAccountId(e.target.value)}><option value="">اختر حساب مصروف</option>{accounts.filter(a => a.account_type === "expense" && a.is_active).map(a => <option key={a.id} value={a.id}>{a.code} — {a.name}</option>)}</select></label>
        <label className="full-width">قيد الاستحواذ المُرحّل<select required value={acquisitionJournalId} onChange={e => setAcquisitionJournalId(e.target.value)}><option value="">اختر قيداً مرحّلاً</option>{postedJournals.map(j => <option key={j.id} value={j.id}>#{j.entry_number || "—"} · {j.entry_date} · {j.description}</option>)}</select></label>
        <p className="muted full-width">لا ينشئ التسجيل قيد شراء جديداً؛ يجب أن يكون قيد الاستحواذ قد رُحّل مسبقاً وأن يغطي رصيد مدين حساب الأصل تكلفة الأصل المسجلة. يمنع النظام تسجيل تكلفة أكبر من القيمة المتاحة في القيد المصدر.</p>
        <button disabled={saving || !companyId || !acquisitionJournalId || !assetAccountId || !accumulatedAccountId || !expenseAccountId}>تسجيل الأصل</button>
      </form>
    </section>
    <section className="panel">
      <h2>إنشاء مسودة إهلاك شهرية</h2>
      <form className="form-grid" onSubmit={createRun}>
        <label>شهر الإهلاك<input required type="month" value={depreciationMonth} onChange={e => setDepreciationMonth(e.target.value)} /></label>
        <button disabled={saving || !companyId}>احتساب الإهلاك وإنشاء القيد</button>
      </form>
      <p className="muted">طريقة القسط الثابت فقط. يبدأ الإهلاك من أول شهر كامل بعد تاريخ بدء الاستخدام، ويُوقف عند القيمة التخريدية. مسودة الإهلاك لا تغيّر القيم الدفترية؛ يجب اعتماد قيد اليومية وترحيله أولاً، ثم ترحيل مسودة الإهلاك.</p>
    </section>
    <section className="panel">
      <h2>الأصول والقيم الدفترية</h2>
      <div className="table-wrap"><table><thead><tr><th>رقم الأصل</th><th>الأصل</th><th>التكلفة</th><th>مجمع الإهلاك</th><th>صافي القيمة الدفترية</th><th>المتبقي للإهلاك</th><th>الحالة</th></tr></thead><tbody>
        {assets.map(a => <tr key={a.asset_id}><td>{a.asset_number}</td><td>{a.name}<small>{a.placed_in_service_date} · {a.useful_life_months} شهر</small></td><td>{money(a.acquisition_cost)}</td><td>{money(a.accumulated_depreciation)}</td><td>{money(a.net_book_value)}</td><td>{money(a.remaining_depreciable_base)}</td><td>{a.asset_status === "fully_depreciated" ? "اكتمل الإهلاك" : "نشط"}</td></tr>)}
        {!assets.length && <tr><td colSpan={7}>لا توجد أصول مسجلة.</td></tr>}
      </tbody></table></div>
    </section>
    <section className="panel">
      <h2>سجل مسودات الإهلاك</h2>
      <div className="table-wrap"><table><thead><tr><th>الشهر</th><th>عدد الأصول</th><th>إجمالي الإهلاك</th><th>حالة القيد</th><th>الحالة</th><th>الإجراء</th></tr></thead><tbody>
        {runs.map(run => <tr key={run.id}>
          <td>{run.month_start}</td><td>{run.fixed_asset_depreciation_lines?.length || 0}</td>
          <td>{money((run.fixed_asset_depreciation_lines || []).reduce((sum, line) => sum + Number(line.depreciation_amount), 0))}</td>
          <td>{run.journal_entries?.status === "posted" ? "مُرحّل" : "غير مُرحّل"}</td>
          <td>{run.status === "posted" ? "مُرحّل" : "مسودة"}</td>
          <td>{run.status === "draft" && run.journal_entries?.status === "posted" ? <button disabled={saving} onClick={() => void postRun(run.id)}>ترحيل الإهلاك</button> : run.status === "draft" ? <><small>اعتمد ورحّل قيد اليومية أولاً.</small><a href="/dashboard#journals">فتح القيود اليومية</a></> : "—"}</td>
        </tr>)}
        {!runs.length && <tr><td colSpan={6}>لا توجد مسودات إهلاك.</td></tr>}
      </tbody></table></div>
    </section>
  </main>;
}
