"use client";

import { tr } from "@/lib/i18n";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string; role: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string; base_currency: string };
type Partner = {
  id: string; partner_code: string; partner_type: "customer" | "supplier" | "both";
  legal_name: string; display_name: string | null; tax_registration_number: string | null;
  email: string | null; phone: string | null; currency: string; payment_terms_days: number;
  credit_limit: string; receivable_account_id: string | null; payable_account_id: string | null; is_active: boolean;
};

type Account = { id: string; code: string; name: string; account_type: string; is_active: boolean };

const API = process.env.NEXT_PUBLIC_API_BASE_URL?.replace(/\/$/, "") || "";

export default function BusinessPartnersPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [partners, setPartners] = useState<Partner[]>([]);
  const [accounts, setAccounts] = useState<Account[]>([]);
  const [controlDrafts, setControlDrafts] = useState<Record<string, { receivable: string; payable: string }>>({});
  const [organizationId, setOrganizationId] = useState("");
  const [companyId, setCompanyId] = useState("");
  const [token, setToken] = useState("");
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [filter, setFilter] = useState("all");
  const [form, setForm] = useState({
    partner_code: "", partner_type: "customer", legal_name: "", display_name: "",
    tax_registration_number: "", email: "", phone: "", currency: "EGP",
    payment_terms_days: "0", credit_limit: "0",
  });

  const request = useCallback(async (path: string, init: RequestInit = {}) => {
    if (!API) throw new Error(tr("رابط API غير مضبوط. أضف NEXT_PUBLIC_API_BASE_URL إلى إعدادات بيئة التشغيل."));
    const response = await fetch(API + path, {
      ...init,
      headers: { Authorization: "Bearer " + token, "Content-Type": "application/json", ...(init.headers || {}) },
    });
    const body = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(typeof body.detail === "string" ? body.detail : tr("تعذر تنفيذ الطلب"));
    return body;
  }, [token]);

  const loadPartners = useCallback(async () => {
    if (!companyId || !token) return;
    const suffix = filter === "all" ? "" : "?partner_type=" + filter;
    const result = await request("/v1/companies/" + companyId + "/business-partners" + suffix);
    const rows: Partner[] = result.business_partners || [];
    setPartners(rows);
    setControlDrafts(Object.fromEntries(rows.map(p => [p.id, { receivable: p.receivable_account_id || "", payable: p.payable_account_id || "" }])));
  }, [companyId, filter, request, token]);

  useEffect(() => {
    let active = true;
    async function initialize() {
      try {
        if (!API) throw new Error(tr("رابط API غير مضبوط. أضف NEXT_PUBLIC_API_BASE_URL إلى إعدادات بيئة التشغيل."));
        const { data } = await createClient().auth.getSession();
        if (!data.session) { window.location.href = "/login"; return; }
        if (!active) return;
        setToken(data.session.access_token);
        const response = await fetch(API + "/v1/organizations", {
          headers: { Authorization: "Bearer " + data.session.access_token },
        });
        const body = await response.json();
        if (!response.ok) throw new Error(tr("تعذر تحميل المؤسسات"));
        const rows: Organization[] = body.organizations || [];
        if (!active) return;
        setOrganizations(rows);
        if (rows[0]) setOrganizationId(rows[0].organization_id);
      } catch (e) {
        if (active) setError(e instanceof Error ? e.message : tr("حدث خطأ أثناء التحميل"));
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
    async function loadCompanies() {
      try {
        const result = await request("/v1/organizations/" + organizationId + "/companies");
        if (!active) return;
        const rows: Company[] = result.companies || [];
        setCompanies(rows);
        setCompanyId(rows[0]?.id || "");
      } catch (e) {
        if (active) setError(e instanceof Error ? e.message : tr("تعذر تحميل الشركات"));
      }
    }
    void loadCompanies();
    return () => { active = false; };
  }, [organizationId, request, token]);

  useEffect(() => {
    if (!companyId || !token) { setPartners([]); return; }
    let active = true;
    void Promise.all([loadPartners(), request("/v1/companies/" + companyId + "/accounts")]).then(([, accountResult]) => { if (active) setAccounts((accountResult.accounts || []).filter((a: Account) => a.is_active)); }).catch(e => { if (active) setError(e instanceof Error ? e.message : tr("تعذر تحميل الأطراف")); });
    return () => { active = false; };
  }, [companyId, filter, loadPartners, token]);

  async function saveControlAccounts(partner: Partner) {
    const draft = controlDrafts[partner.id] || { receivable: "", payable: "" };
    setSaving(true); setError(""); setNotice("");
    try {
      await request("/v1/organizations/" + organizationId + "/companies/" + companyId + "/business-partners/" + partner.id + "/control-accounts", {
        method: "POST",
        body: JSON.stringify({
          receivable_account_id: ["customer", "both"].includes(partner.partner_type) ? draft.receivable || null : null,
          payable_account_id: ["supplier", "both"].includes(partner.partner_type) ? draft.payable || null : null,
        }),
      });
      setNotice(tr("تم حفظ حسابات الرقابة للطرف التجاري وتسجيل العملية في سجل التدقيق."));
      await loadPartners();
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر حفظ حسابات الرقابة"));
    } finally {
      setSaving(false);
    }
  }

  async function submit(event: FormEvent) {
    event.preventDefault();
    if (!organizationId || !companyId) return;
    setSaving(true); setError(""); setNotice("");
    try {
      await request("/v1/organizations/" + organizationId + "/companies/" + companyId + "/business-partners", {
        method: "POST",
        body: JSON.stringify({
          ...form,
          payment_terms_days: Number(form.payment_terms_days),
          credit_limit: form.credit_limit,
        }),
      });
      setForm({ partner_code: "", partner_type: "customer", legal_name: "", display_name: "",
        tax_registration_number: "", email: "", phone: "", currency: "EGP", payment_terms_days: "0", credit_limit: "0" });
      setNotice(tr("تم حفظ الطرف التجاري وتسجيل العملية في سجل التدقيق."));
      await loadPartners();
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر حفظ الطرف التجاري"));
    } finally {
      setSaving(false);
    }
  }

  return <main className="bp-shell" >
    <header className="bp-header">
      <div><a href="/dashboard" className="bp-back">{tr("← العودة للوحة التحكم")}</a><p className="bp-eyebrow">ACCOUNTANT AI · MASTER DATA</p><h1>{tr("العملاء والموردون")}</h1><p>{tr("سجل موحد للأطراف التجارية مع فصل بيانات كل شركة وسجل تدقيق.")}</p></div>
      <span className="bp-dev">{tr("بيئة تطوير")}</span>
    </header>
    <div className="bp-warning">{tr("استخدم بيانات تجريبية فقط. هذه الوحدة لا تنشئ فواتير أو أرصدة أو تحصيلات ومدفوعات بعد.")}</div>
    {error && <div className="bp-error" role="alert">{error}</div>}
    {notice && <div className="bp-notice" role="status">{notice}</div>}
    {loading ? <p>{tr("جارٍ تحميل المؤسسات...")}</p> : <>
      <section className="bp-panel bp-selectors">
        <label>{tr("المؤسسة")}<select value={organizationId} onChange={e => setOrganizationId(e.target.value)}>{organizations.map(o => <option key={o.organization_id} value={o.organization_id}>{o.organizations?.name || o.organization_id}</option>)}</select></label>
        <label>{tr("الشركة")}<select value={companyId} onChange={e => setCompanyId(e.target.value)}>{companies.map(c => <option key={c.id} value={c.id}>{c.legal_name} · {c.base_currency}</option>)}</select></label>
      </section>
      <section className="bp-panel">
        <h2>{tr("إضافة عميل أو مورد")}</h2>
        <form className="bp-form" onSubmit={submit}>
          <label>{tr("الكود")}<input required minLength={1} maxLength={40} pattern="[A-Za-z0-9._/-]+" value={form.partner_code} onChange={e => setForm({...form,partner_code:e.target.value})} /></label>
          <label>{tr("النوع")}<select value={form.partner_type} onChange={e => setForm({...form,partner_type:e.target.value})}><option value="customer">{tr("عميل")}</option><option value="supplier">{tr("مورد")}</option><option value="both">{tr("عميل ومورد")}</option></select></label>
          <label className="bp-wide">{tr("الاسم القانوني")}<input required minLength={2} maxLength={200} value={form.legal_name} onChange={e => setForm({...form,legal_name:e.target.value})} /></label>
          <label>{tr("الاسم التجاري")}<input maxLength={200} value={form.display_name} onChange={e => setForm({...form,display_name:e.target.value})} /></label>
          <label>{tr("الرقم الضريبي")}<input maxLength={80} value={form.tax_registration_number} onChange={e => setForm({...form,tax_registration_number:e.target.value})} /></label>
          <label>{tr("البريد الإلكتروني")}<input type="email" maxLength={254} value={form.email} onChange={e => setForm({...form,email:e.target.value})} /></label>
          <label>{tr("الهاتف")}<input maxLength={40} value={form.phone} onChange={e => setForm({...form,phone:e.target.value})} /></label>
          <label>{tr("العملة")}<input required minLength={3} maxLength={3} pattern="[A-Za-z]{3}" value={form.currency} onChange={e => setForm({...form,currency:e.target.value})} /></label>
          <label>{tr("مدة السداد بالأيام")}<input type="number" min="0" max="365" value={form.payment_terms_days} onChange={e => setForm({...form,payment_terms_days:e.target.value})} /></label>
          <label>{tr("حد الائتمان (0 = بدون حد)")}<input type="number" min="0" step="0.0001" value={form.credit_limit} onChange={e => setForm({...form,credit_limit:e.target.value})} /></label>
          <button className="bp-submit" disabled={saving || !companyId}>{saving ? tr("جارٍ الحفظ...") : tr("حفظ الطرف التجاري")}</button>
        </form>
      </section>
      <section className="bp-panel">
        <div className="bp-list-head"><div><h2>{tr("سجل الأطراف التجارية")}</h2><p>{partners.length}{tr(" سجل معروض")}</p></div><select value={filter} onChange={e => setFilter(e.target.value)}><option value="all">{tr("الكل")}</option><option value="customer">{tr("العملاء")}</option><option value="supplier">{tr("الموردون")}</option><option value="both">{tr("مشترك")}</option></select></div>
        {!partners.length ? <p className="bp-empty">{tr("لا توجد سجلات مطابقة حتى الآن.")}</p> : <div className="bp-table-wrap"><table className="bp-table"><thead><tr><th>{tr("الكود")}</th><th>{tr("الاسم")}</th><th>{tr("النوع")}</th><th>{tr("العملة")}</th><th>{tr("شروط السداد")}</th><th>{tr("حد الائتمان")}</th><th>{tr("حسابات الرقابة")}</th></tr></thead><tbody>{partners.map(p => <tr key={p.id}><td>{p.partner_code}</td><td><strong>{p.legal_name}</strong><small>{p.email || p.phone || ""}</small></td><td>{p.partner_type === "customer" ? tr("عميل") : p.partner_type === "supplier" ? tr("مورد") : tr("عميل ومورد")}</td><td>{p.currency}</td><td>{p.payment_terms_days}{tr(" يوم")}</td><td>{p.credit_limit}</td><td><div className="bp-control-mapping">{["customer", "both"].includes(p.partner_type) && <label>{tr("المدينون")}<select value={controlDrafts[p.id]?.receivable || ""} onChange={e => setControlDrafts({...controlDrafts,[p.id]:{...(controlDrafts[p.id] || {receivable:"",payable:""}),receivable:e.target.value}})}><option value="">{tr("اختر حساب أصل")}</option>{accounts.filter(a => a.account_type === "asset").map(a => <option key={a.id} value={a.id}>{a.code} · {a.name}</option>)}</select></label>}{["supplier", "both"].includes(p.partner_type) && <label>{tr("الدائنون")}<select value={controlDrafts[p.id]?.payable || ""} onChange={e => setControlDrafts({...controlDrafts,[p.id]:{...(controlDrafts[p.id] || {receivable:"",payable:""}),payable:e.target.value}})}><option value="">{tr("اختر حساب التزام")}</option>{accounts.filter(a => a.account_type === "liability").map(a => <option key={a.id} value={a.id}>{a.code} · {a.name}</option>)}</select></label>}<button type="button" className="bp-map-save" disabled={saving || (["customer","both"].includes(p.partner_type) && !controlDrafts[p.id]?.receivable) || (["supplier","both"].includes(p.partner_type) && !controlDrafts[p.id]?.payable)} onClick={() => void saveControlAccounts(p)}>{tr("حفظ الربط")}</button></div></td></tr>)}</tbody></table></div>}
      </section>
    </>}
  </main>;
}
