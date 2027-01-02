"use client";

import { tr, locale } from "@/lib/i18n";
import { useCallback, useEffect, useState } from "react";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string };
type Account = { id: string; code: string; name: string; account_type: string; is_active: boolean };
type TaxType = "output" | "input" | "both";
type TaxCategory = "standard" | "reduced" | "zero_rated" | "exempt" | "out_of_scope" | "reverse_charge";
type TaxCode = { id: string; code: string; name: string; tax_type: TaxType; tax_category: TaxCategory; rate_percent: string; output_tax_account_id: string | null; input_tax_account_id: string | null; effective_from: string; effective_to: string | null; is_active: boolean };
const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";
const typeLabels: Record<TaxType, string> = { output: tr("ضريبة مخرجات"), input: tr("ضريبة مدخلات"), both: tr("مدخلات ومخرجات") };
const categoryLabels: Record<TaxCategory, string> = { standard: tr("عادية"), reduced: tr("مخفضة"), zero_rated: tr("صفرية"), exempt: tr("معفاة"), out_of_scope: tr("خارج النطاق"), reverse_charge: tr("احتساب عكسي") };

export default function TaxSettingsPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [organizationId, setOrganizationId] = useState("");
  const [companyId, setCompanyId] = useState("");
  const [token, setToken] = useState("");
  const [accounts, setAccounts] = useState<Account[]>([]);
  const [taxCodes, setTaxCodes] = useState<TaxCode[]>([]);
  const [code, setCode] = useState("");
  const [name, setName] = useState("");
  const [taxType, setTaxType] = useState<TaxType>("both");
  const [category, setCategory] = useState<TaxCategory>("standard");
  const [rate, setRate] = useState("0");
  const [outputAccount, setOutputAccount] = useState("");
  const [inputAccount, setInputAccount] = useState("");
  const [effectiveFrom, setEffectiveFrom] = useState("2026-01-01");
  const [effectiveTo, setEffectiveTo] = useState("");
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

  const loadCompany = useCallback(async () => {
    if (!companyId || !token) return;
    const [accountResult, taxResult] = await Promise.all([
      request("/v1/companies/" + companyId + "/accounts"),
      request("/v1/companies/" + companyId + "/tax-codes"),
    ]);
    setAccounts((accountResult.accounts || []).filter((a: Account) => a.is_active));
    setTaxCodes(taxResult.tax_codes || []);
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
    if (!companyId || !token) return;
    void loadCompany().catch(e => setError(e instanceof Error ? e.message : tr("تعذر تحميل إعدادات الضرائب")));
  }, [companyId, token, loadCompany]);

  useEffect(() => {
    setOutputAccount(""); setInputAccount(""); setTaxCodes([]); setAccounts([]);
  }, [companyId]);

  async function saveTaxCode(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setSaving(true); setError(""); setNotice("");
    try {
      await request("/v1/organizations/" + organizationId + "/companies/" + companyId + "/tax-codes", {
        method: "POST",
        body: JSON.stringify({
          code, name, tax_type: taxType, tax_category: category, rate_percent: rate,
          output_tax_account_id: taxType === "input" ? null : outputAccount,
          input_tax_account_id: taxType === "output" ? null : inputAccount,
          effective_from: effectiveFrom, effective_to: effectiveTo || null, is_active: true,
        }),
      });
      await loadCompany();
      setNotice(tr("تم حفظ كود الضريبة. لم يتم إنشاء قيد أو إرسال فاتورة إلكترونية."));
      setCode(""); setName("");
    } catch (e) { setError(e instanceof Error ? e.message : tr("تعذر حفظ كود الضريبة")); }
    finally { setSaving(false); }
  }

  if (loading) return <main className="page-container" ><p>{tr("جارٍ تحميل إعدادات الضرائب...")}</p></main>;

  const liabilityAccounts = accounts.filter(a => a.account_type === "liability");
  const assetAccounts = accounts.filter(a => a.account_type === "asset");
  return <main className="page-container" >
    <header className="page-header">
      <div><p className="eyebrow">{tr("ACCOUNTANT AI / الضرائب والامتثال")}</p><h1>{tr("إعداد أكواد الضرائب")}</h1><p>{tr("إعداد نسب وفئات الضريبة وحسابات المدخلات والمخرجات لكل شركة.")}</p></div>
      <a className="button button-secondary" href="/dashboard">{tr("العودة للوحة التحكم")}</a>
    </header>
    {error && <div className="alert alert-error" role="alert">{error}</div>}
    {notice && <div className="alert alert-success" role="status">{notice}</div>}
    <section className="panel">
      <h2>{tr("الشركة")}</h2>
      <div className="form-grid">
        <label>{tr("المؤسسة")}<select value={organizationId} onChange={e => setOrganizationId(e.target.value)}>{organizations.map(o => <option key={o.organization_id} value={o.organization_id}>{o.organizations?.name || o.organization_id}</option>)}</select></label>
        <label>{tr("الشركة")}<select value={companyId} onChange={e => setCompanyId(e.target.value)}>{companies.map(c => <option key={c.id} value={c.id}>{c.legal_name}</option>)}</select></label>
      </div>
    </section>
    <section className="panel">
      <h2>{tr("إضافة كود ضريبي")}</h2>
      <p className="muted">{tr("النسب لا تُفترض تلقائياً. أدخل النسبة والفئة بعد مراجعة القواعد الرسمية السارية مع المختص الضريبي. هذه الشاشة تحفظ الإعدادات فقط ولا تحسب ضريبة الفواتير أو ترسلها إلى مصلحة الضرائب.")}</p>
      <form onSubmit={saveTaxCode}>
        <div className="form-grid">
          <label>{tr("رمز الضريبة")}<input required maxLength={40} value={code} onChange={e => setCode(e.target.value.toUpperCase())} placeholder="VAT_STD" /></label>
          <label>{tr("اسم الضريبة")}<input required maxLength={160} value={name} onChange={e => setName(e.target.value)} placeholder={tr("ضريبة القيمة المضافة")} /></label>
          <label>{tr("نوع الضريبة")}<select value={taxType} onChange={e => setTaxType(e.target.value as TaxType)}><option value="both">{tr("مدخلات ومخرجات")}</option><option value="output">{tr("مخرجات")}</option><option value="input">{tr("مدخلات")}</option></select></label>
          <label>{tr("الفئة")}<select value={category} onChange={e => { const v = e.target.value as TaxCategory; setCategory(v); if (["zero_rated", "exempt", "out_of_scope"].includes(v)) setRate("0"); }}><option value="standard">{tr("عادية")}</option><option value="reduced">{tr("مخفضة")}</option><option value="zero_rated">{tr("صفرية")}</option><option value="exempt">{tr("معفاة")}</option><option value="out_of_scope">{tr("خارج النطاق")}</option><option value="reverse_charge">{tr("احتساب عكسي")}</option></select></label>
          <label>{tr("النسبة %")}<input required type="number" min="0" max="100" step="0.000001" value={rate} onChange={e => setRate(e.target.value)} disabled={["zero_rated", "exempt", "out_of_scope"].includes(category)} /></label>
          <label>{tr("تاريخ بداية السريان")}<input required type="date" value={effectiveFrom} onChange={e => setEffectiveFrom(e.target.value)} /></label>
          <label>{tr("تاريخ نهاية السريان (اختياري)")}<input type="date" value={effectiveTo} onChange={e => setEffectiveTo(e.target.value)} min={effectiveFrom} /></label>
          {taxType !== "input" && <label>{tr("حساب ضريبة المخرجات (التزام)")}<select required value={outputAccount} onChange={e => setOutputAccount(e.target.value)}><option value="">{tr("اختر حساب الالتزام")}</option>{liabilityAccounts.map(a => <option key={a.id} value={a.id}>{a.code} — {a.name}</option>)}</select></label>}
          {taxType !== "output" && <label>{tr("حساب ضريبة المدخلات (أصل)")}<select required value={inputAccount} onChange={e => setInputAccount(e.target.value)}><option value="">{tr("اختر حساب الأصل")}</option>{assetAccounts.map(a => <option key={a.id} value={a.id}>{a.code} — {a.name}</option>)}</select></label>}
        </div>
        <button type="submit" disabled={saving || !companyId}>{saving ? tr("جارٍ الحفظ...") : tr("حفظ كود الضريبة")}</button>
      </form>
    </section>
    <section className="panel">
      <h2>{tr("أكواد الشركة")}</h2>
      <div className="table-wrap"><table><thead><tr><th>{tr("الرمز")}</th><th>{tr("الاسم")}</th><th>{tr("النوع")}</th><th>{tr("الفئة")}</th><th>{tr("النسبة")}</th><th>{tr("بداية السريان")}</th><th>{tr("نهاية السريان")}</th><th>{tr("الحالة")}</th></tr></thead><tbody>
        {taxCodes.map(t => <tr key={t.id}><td>{t.code}</td><td>{t.name}</td><td>{typeLabels[t.tax_type]}</td><td>{categoryLabels[t.tax_category]}</td><td>{Number(t.rate_percent).toLocaleString(locale(), { maximumFractionDigits: 6 })}%</td><td>{t.effective_from}</td><td>{t.effective_to || tr("مفتوح")}</td><td>{t.is_active ? tr("نشط") : tr("موقوف")}</td></tr>)}
        {!taxCodes.length && <tr><td colSpan={8}>{tr("لا توجد أكواد ضريبية مسجلة لهذه الشركة.")}</td></tr>}
      </tbody></table></div>
    </section>
    <section className="panel">
      <h2>{tr("حدود المرحلة الحالية")}</h2>
      <p className="muted">{tr("هذه مرحلة إعداد أكواد الضرائب وربطها بحسابات الأستاذ العام فقط. لم تُربط بعد ببنود فواتير البيع والشراء، ولم يُنشأ إقرار ضريبي، ولم يُنفذ تكامل مع منظومة الفاتورة الإلكترونية أو الإيصال الإلكتروني. ستحتاج هذه المراحل إلى قواعد ضريبية معتمدة واختبارات منفصلة قبل الاستخدام الفعلي.")}</p>
    </section>
  </main>;
}
