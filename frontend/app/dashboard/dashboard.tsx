"use client";
import { useEffect, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string; role: string; organizations?: { name?: string; default_locale?: string } };
type Company = { id: string; legal_name: string; base_currency: string; country_code: string };

export default function Dashboard({ email }: { email: string }) {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [selectedOrg, setSelectedOrg] = useState("");
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  const [creating, setCreating] = useState(false);
  const [orgName, setOrgName] = useState("");
  const [companyName, setCompanyName] = useState("");

  async function api(path: string, token: string, init?: RequestInit) {
    const base = process.env.NEXT_PUBLIC_API_BASE_URL;
    if (!base) throw new Error("رابط API غير مضبوط في إعدادات الواجهة.");
    const headers = new Headers(init?.headers);
    headers.set("Content-Type", "application/json");
    headers.set("Authorization", "Bearer " + token);
    const response = await fetch(base.replace(/\/$/, "") + path, { ...init, headers, cache: "no-store" });
    const body = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(body.detail || "تعذر الاتصال بالخدمة.");
    return body;
  }

  async function loadCompanies(orgId: string, token: string) {
    const result = await api("/v1/organizations/" + orgId + "/companies", token);
    setCompanies(result.companies || []);
  }

  async function load() {
    setLoading(true); setError("");
    try {
      const supabase = createClient();
      const { data, error: sessionError } = await supabase.auth.getSession();
      if (sessionError || !data.session) throw new Error("انتهت الجلسة. سجّل الدخول مرة أخرى.");
      const result = await api("/v1/organizations", data.session.access_token);
      const orgs = (result.organizations || []) as Organization[];
      setOrganizations(orgs);
      const active = orgs.find(o => o.organization_id === selectedOrg)?.organization_id || orgs[0]?.organization_id || "";
      setSelectedOrg(active);
      if (active) await loadCompanies(active, data.session.access_token); else setCompanies([]);
    } catch (e) { setError(e instanceof Error ? e.message : "حدث خطأ غير متوقع."); }
    finally { setLoading(false); }
  }

  useEffect(() => { void load(); }, []);

  async function selectOrganization(orgId: string) {
    setSelectedOrg(orgId); setCompanies([]); setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error("سجّل الدخول مرة أخرى.");
      await loadCompanies(orgId, data.session.access_token);
    } catch (e) { setError(e instanceof Error ? e.message : "تعذر تحميل الشركات."); }
  }

  async function createOrganization(event: FormEvent<HTMLFormElement>) {
    event.preventDefault(); setCreating(true); setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error("سجّل الدخول مرة أخرى.");
      await api("/v1/organizations", data.session.access_token, { method: "POST", body: JSON.stringify({ name: orgName, default_locale: "ar-EG" }) });
      setOrgName(""); await load();
    } catch (e) { setError(e instanceof Error ? e.message : "تعذر إنشاء المؤسسة."); }
    finally { setCreating(false); }
  }

  async function createCompany(event: FormEvent<HTMLFormElement>) {
    event.preventDefault(); if (!selectedOrg) return; setCreating(true); setError("");
    try {
      const { data } = await createClient().auth.getSession();
      if (!data.session) throw new Error("سجّل الدخول مرة أخرى.");
      await api("/v1/organizations/" + selectedOrg + "/companies", data.session.access_token, {
        method: "POST", body: JSON.stringify({ legal_name: companyName, country_code: "EG", base_currency: "EGP", fiscal_year_start_month: 1 }),
      });
      setCompanyName(""); await load();
    } catch (e) { setError(e instanceof Error ? e.message : "تعذر إنشاء الشركة."); }
    finally { setCreating(false); }
  }

  async function signOut() {
    await createClient().auth.signOut();
    window.location.href = "/login";
  }

  return <main className="app-shell">
    <aside className="sidebar">
      <div className="sidebar-brand"><span className="brand-icon">A</span><div><strong>ACCOUNTANT AI</strong><small>FINANCE WORKSPACE</small></div></div>
      <div className="nav-label">مساحة العمل</div><a className="nav-item selected" href="/dashboard">▦ <span>نظرة عامة</span></a>
      <div className="nav-label">المحاسبة</div>
      <div className="nav-item muted-nav">▤ <span>دليل الحسابات</span><small>قريباً</small></div>
      <div className="nav-item muted-nav">⇄ <span>القيود اليومية</span><small>قريباً</small></div>
      <div className="nav-item muted-nav">▥ <span>التقارير المالية</span><small>قريباً</small></div>
      <div className="sidebar-bottom"><div className="user-dot">{email.slice(0, 1).toUpperCase() || "U"}</div><div className="user-info"><strong>{email || "حساب المستخدم"}</strong><small>مستخدم موثّق</small></div><button onClick={signOut} className="signout">خروج</button></div>
    </aside>
    <section className="main-area">
      <header className="topbar"><div><p className="eyebrow">لوحة التحكم</p><h1>أهلاً بك في ACCOUNTANT AI</h1></div><span className="status-pill"><i /> بيئة تطوير</span></header>
      <div className="welcome-panel"><div><p className="eyebrow light">YOUR FINANCE, IN CONTROL</p><h2>إدارة مالية أكثر وضوحاً</h2><p>ابدأ بتنظيم مؤسستك وشركاتك. ستظهر بيانات الحسابات والتقارير هنا عند إعدادها.</p></div><div className="welcome-art">A<span>AI</span></div></div>
      {error && <div className="alert" role="alert">{error}</div>}
      <div className="section-heading"><div><h2>مؤسساتك</h2><p>اختر مساحة العمل التي تريد إدارتها</p></div><button className="outline-button" onClick={() => void load()}>↻ تحديث</button></div>
      {loading ? <div className="empty-state">جارٍ تحميل بيانات حسابك...</div> : organizations.length ? <div className="org-layout">
        <div className="org-list">{organizations.map(org => <button key={org.organization_id} onClick={() => void selectOrganization(org.organization_id)} className={"org-card " + (selectedOrg === org.organization_id ? "org-active" : "")}><span className="org-avatar">{(org.organizations?.name || "م").slice(0, 1)}</span><span><strong>{org.organizations?.name || "مؤسسة"}</strong><small>{org.role === "owner" ? "مالك" : org.role}</small></span><b>›</b></button>)}</div>
        <div className="company-panel"><div className="section-heading compact"><div><h3>الشركات</h3><p>الشركات التابعة للمؤسسة المحددة</p></div><span className="count">{companies.length}</span></div>
          {companies.length ? <div className="company-list">{companies.map(company => <div className="company-row" key={company.id}><span className="company-icon">▦</span><div><strong>{company.legal_name}</strong><small>{company.country_code} · {company.base_currency}</small></div><span className="active-tag">مضافة</span></div>)}</div> : <div className="mini-empty">لا توجد شركات مضافة لهذه المؤسسة بعد.</div>}
          <form className="inline-create" onSubmit={createCompany}><input value={companyName} onChange={e => setCompanyName(e.target.value)} minLength={2} required placeholder="اسم الشركة الجديدة" /><button disabled={creating}>{creating ? "..." : "إضافة شركة"}</button></form>
        </div>
      </div> : <div className="empty-state"><h3>لم تنشئ مؤسسة بعد</h3><p>أنشئ مؤسستك الأولى لبدء إعداد الشركات والحسابات.</p></div>}
      {!loading && <form className="create-org" onSubmit={createOrganization}><label>إنشاء مؤسسة جديدة</label><div><input value={orgName} onChange={e => setOrgName(e.target.value)} minLength={2} required placeholder="مثال: شركة النور للاستثمار" /><button className="primary-button" disabled={creating}>{creating ? "جارٍ الإنشاء..." : "إنشاء مؤسسة"}</button></div></form>}
      <footer>ACCOUNTANT AI <span>·</span> منصة قيد التطوير — لا تستخدم بيانات مالية حقيقية حالياً</footer>
    </section>
  </main>;
}
