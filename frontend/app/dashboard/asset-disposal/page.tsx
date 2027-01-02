"use client";

import { tr, locale } from "@/lib/i18n";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string };
type Account = { id: string; code: string; name: string; account_type: string; is_active: boolean };
type Asset = { id: string; asset_number: string; name: string; acquisition_cost: string; accumulated_depreciation: string; status: string };
type Disposal = { id: string; asset_id: string; disposal_date: string; proceeds: string; gain_loss: string; journal_entry_id: string | null; status: string };

const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";
const money = (v: number | string) => new Intl.NumberFormat(locale(), { maximumFractionDigits: 2 }).format(Number(v || 0));
const statusLabel: Record<string, string> = { pending: tr("بانتظار ترحيل القيد"), completed: tr("مكتمل"), cancelled: tr("ملغى") };
const errorLabel: Record<string, string> = {
  "Only an active asset can be disposed": tr("لا يمكن استبعاد إلا أصل نشط"),
  "Invalid disposal date or proceeds": tr("تاريخ الاستبعاد أو قيمة البيع غير صحيحة"),
  "Asset already has a disposal": tr("يوجد استبعاد قائم لهذا الأصل"),
  "Resolve open or later depreciation runs before disposal": tr("أنهِ دفعات الإهلاك المفتوحة أو اللاحقة لتاريخ الاستبعاد أولاً"),
  "Disposal accounts do not match the disposal": tr("الحسابات المختارة لا تناسب العملية (ربح: حساب إيراد، خسارة: حساب مصروف)"),
  "Entry date must be inside an open accounting period": tr("تاريخ الاستبعاد خارج الفترات المحاسبية المفتوحة"),
  "Post the disposal journal first": tr("اعتمد قيد الاستبعاد ورحّله أولاً"),
};

export default function AssetDisposalPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [accounts, setAccounts] = useState<Account[]>([]);
  const [assets, setAssets] = useState<Asset[]>([]);
  const [disposals, setDisposals] = useState<Disposal[]>([]);
  const [organizationId, setOrganizationId] = useState("");
  const [companyId, setCompanyId] = useState("");
  const [token, setToken] = useState("");
  const [assetId, setAssetId] = useState("");
  const [date, setDate] = useState(new Date().toISOString().slice(0, 10));
  const [proceeds, setProceeds] = useState("0");
  const [assetAccountId, setAssetAccountId] = useState("");
  const [proceedsAccountId, setProceedsAccountId] = useState("");
  const [resultAccountId, setResultAccountId] = useState("");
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
    const [a, d, ac] = await Promise.all([
      request("/v1/companies/" + companyId + "/fixed-assets"),
      request("/v1/companies/" + companyId + "/fixed-asset-disposals"),
      request("/v1/companies/" + companyId + "/accounts"),
    ]);
    setAssets(a.fixed_assets || []);
    setDisposals(d.fixed_asset_disposals || []);
    setAccounts((ac.accounts || []).filter((x: Account) => x.is_active));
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
      const rows: Organization[] = result.organizations || [];
      setOrganizations(rows);
      setOrganizationId(rows[0]?.organization_id || "");
    }).catch((e: Error) => setError(e.message));
  }, [token, request]);

  useEffect(() => {
    if (!organizationId || !token) return;
    void request("/v1/organizations/" + organizationId + "/companies").then((result) => {
      const rows: Company[] = result.companies || [];
      setCompanies(rows);
      setCompanyId(rows[0]?.id || "");
    }).catch((e: Error) => setError(e.message));
  }, [organizationId, token, request]);

  useEffect(() => {
    setAssetId(""); setAssetAccountId(""); setProceedsAccountId(""); setResultAccountId("");
    void load().catch((e: Error) => setError(e.message));
  }, [load]);

  async function run(fn: () => Promise<unknown>, message: string) {
    setSaving(true); setError(""); setNotice("");
    try { await fn(); await load(); setNotice(message); }
    catch (e) { setError(e instanceof Error ? e.message : tr("تعذر تنفيذ العملية")); }
    finally { setSaving(false); }
  }

  const asset = assets.find((a) => a.id === assetId);
  const result = asset ? Number(proceeds || 0) - (Number(asset.acquisition_cost) - Number(asset.accumulated_depreciation)) : 0;
  const resultType = result > 0 ? "revenue" : "expense";
  const options = (type: string) => accounts.filter((a) => a.account_type === type).map((a) => <option key={a.id} value={a.id}>{a.code} - {a.name}</option>);

  async function submit(e: FormEvent) {
    e.preventDefault();
    await run(() => request("/v1/companies/" + companyId + "/fixed-assets/" + assetId + "/disposal", {
      method: "POST",
      body: JSON.stringify({
        disposal_date: date,
        proceeds,
        asset_account_id: assetAccountId,
        proceeds_account_id: Number(proceeds) > 0 ? proceedsAccountId : null,
        gain_loss_account_id: resultAccountId || null,
      }),
    }), tr("تم إنشاء مسودة قيد الاستبعاد. يعتمدها مستخدم آخر وتُرحّل من القيود اليومية، ثم اضغط «إتمام»."));
  }

  return <main className="page-container" >
    <header className="page-header"><div><p className="eyebrow">{tr("ACCOUNTANT AI / الأصول")}</p><h1>{tr("بيع واستبعاد الأصول الثابتة")}</h1><p>{tr("يحسب النظام الربح أو الخسارة من التكلفة ومجمع الإهلاك المُرحّل. رحّل إهلاك الفترات المستحقة قبل الاستبعاد.")}</p></div><a className="button button-secondary" href="/dashboard">{tr("العودة للوحة التحكم")}</a></header>
    {error && <div className="alert alert-error" role="alert">{error}</div>}{notice && <div className="alert alert-success" role="status">{notice}</div>}
    <section className="panel"><h2>{tr("مساحة العمل")}</h2><div className="form-grid">
      <label>{tr("المؤسسة")}<select value={organizationId} onChange={(e) => setOrganizationId(e.target.value)}>{organizations.map((o) => <option key={o.organization_id} value={o.organization_id}>{o.organizations?.name || o.organization_id}</option>)}</select></label>
      <label>{tr("الشركة")}<select value={companyId} onChange={(e) => setCompanyId(e.target.value)}>{companies.map((c) => <option key={c.id} value={c.id}>{c.legal_name}</option>)}</select></label>
    </div></section>
    <section className="panel"><h2>{tr("استبعاد أصل")}</h2><form className="form-grid" onSubmit={submit}>
      <label>{tr("الأصل")}<select required value={assetId} onChange={(e) => setAssetId(e.target.value)}><option value="">{tr("اختر أصلاً نشطاً")}</option>{assets.filter((a) => a.status === "active").map((a) => <option key={a.id} value={a.id}>{a.asset_number} - {a.name}</option>)}</select></label>
      <label>{tr("تاريخ الاستبعاد")}<input required type="date" value={date} onChange={(e) => setDate(e.target.value)} /></label>
      <label>{tr("قيمة البيع (0 للتخريد)")}<input required type="number" min="0" step="0.0001" value={proceeds} onChange={(e) => setProceeds(e.target.value)} /></label>
      <label>{tr("حساب تكلفة الأصل")}<select required value={assetAccountId} onChange={(e) => setAssetAccountId(e.target.value)}><option value="">{tr("اختر الحساب")}</option>{options("asset")}</select></label>
      {Number(proceeds) > 0 && <label>{tr("حساب التحصيل (بنك أو عميل)")}<select required value={proceedsAccountId} onChange={(e) => setProceedsAccountId(e.target.value)}><option value="">{tr("اختر الحساب")}</option>{options("asset")}</select></label>}
      {asset && result !== 0 && <label>{result > 0 ? tr("حساب ربح البيع") : tr("حساب خسارة الاستبعاد")}<select required value={resultAccountId} onChange={(e) => setResultAccountId(e.target.value)}><option value="">{tr("اختر الحساب")}</option>{options(resultType)}</select></label>}
      <button disabled={saving || !asset}>{tr("إنشاء مسودة القيد")}</button>
    </form>{asset && <p className="muted">{result >= 0 ? tr("الربح المتوقع: ") : tr("الخسارة المتوقعة: ")}{money(Math.abs(result))}</p>}</section>
    <section className="panel"><h2>{tr("سجل الاستبعاد")}</h2><div className="table-wrap"><table><thead><tr><th>{tr("الأصل")}</th><th>{tr("التاريخ")}</th><th>{tr("قيمة البيع")}</th><th>{tr("الربح / (الخسارة)")}</th><th>{tr("الحالة")}</th><th>{tr("الإجراء")}</th></tr></thead><tbody>
      {disposals.map((d) => <tr key={d.id}><td>{assets.find((a) => a.id === d.asset_id)?.asset_number || d.asset_id}</td><td>{d.disposal_date}</td><td>{money(d.proceeds)}</td><td>{money(d.gain_loss)}</td><td>{statusLabel[d.status] || d.status}{d.journal_entry_id && <small>{tr("قيد الأستاذ: ")}{d.journal_entry_id}</small>}</td><td>{d.status === "pending" && <>
        <button disabled={saving} onClick={() => void run(() => request("/v1/companies/" + companyId + "/fixed-asset-disposals/" + d.id + "/complete", { method: "POST" }), tr("تم استبعاد الأصل."))}>{tr("إتمام")}</button>
        <button className="button-secondary" disabled={saving} onClick={() => void run(() => request("/v1/companies/" + companyId + "/fixed-asset-disposals/" + d.id + "/cancel", { method: "POST" }), tr("تم إلغاء الاستبعاد وحذف مسودة القيد."))}>{tr("إلغاء")}</button>
      </>}</td></tr>)}
      {!disposals.length && <tr><td colSpan={6}>{tr("لا توجد عمليات استبعاد.")}</td></tr>}
    </tbody></table></div></section>
  </main>;
}
