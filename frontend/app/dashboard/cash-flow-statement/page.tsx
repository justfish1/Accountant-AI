"use client";

import { tr, locale } from "@/lib/i18n";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string };
type Line = { section: string; line_key: string; account_code: string | null; account_name: string | null; amount: string };

const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";
const money = (v: number | string) => new Intl.NumberFormat(locale(), { minimumFractionDigits: 2, maximumFractionDigits: 2 }).format(Number(v || 0));
const lineLabel: Record<string, string> = {
  net_profit: tr("صافي الربح (الخسارة)"),
  depreciation: tr("إهلاك الأصول الثابتة"),
  disposal_result: tr("استبعاد (أرباح) أو إضافة خسائر بيع الأصول"),
  disposal_proceeds: tr("متحصلات بيع الأصول الثابتة"),
};
const blocks = [
  { title: tr("التدفقات النقدية من أنشطة التشغيل"), total: tr("صافي النقدية من أنشطة التشغيل"), sections: ["operating", "adjustment", "working_capital"] },
  { title: tr("التدفقات النقدية من أنشطة الاستثمار"), total: tr("صافي النقدية من أنشطة الاستثمار"), sections: ["investing"] },
  { title: tr("التدفقات النقدية من أنشطة التمويل"), total: tr("صافي النقدية من أنشطة التمويل"), sections: ["financing"] },
  { title: tr("حسابات غير مصنفة (صنّفها من صفحة تحليل التدفقات)"), total: tr("صافي غير المصنف"), sections: ["unclassified"] },
];

export default function CashFlowStatementPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [organizationId, setOrganizationId] = useState("");
  const [companyId, setCompanyId] = useState("");
  const [token, setToken] = useState("");
  const [from, setFrom] = useState(new Date().getFullYear() + "-01-01");
  const [to, setTo] = useState(new Date().toISOString().slice(0, 10));
  const [lines, setLines] = useState<Line[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState("");

  const request = useCallback(async (path: string) => {
    const response = await fetch(API + path, { headers: { Authorization: "Bearer " + token }, cache: "no-store" });
    const body = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(body.detail === "Classify at least one cash account first" ? tr("صنّف حساب نقدية أو بنك واحداً على الأقل من صفحة تحليل التدفقات النقدية") : tr("تعذر تنفيذ الطلب"));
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

  useEffect(() => { setLines([]); setError(""); }, [companyId, from, to]);

  async function show(e: FormEvent) {
    e.preventDefault();
    setLoading(true); setError("");
    try {
      const result = await request("/v1/companies/" + companyId + "/cash-flow-statement-indirect?from_date=" + from + "&to_date=" + to);
      setLines(result.lines || []);
    } catch (err) { setError(err instanceof Error ? err.message : tr("تعذر تنفيذ الطلب")); }
    finally { setLoading(false); }
  }

  const sum = (rows: Line[]) => rows.reduce((total, row) => total + Number(row.amount), 0);
  const cash = (key: string) => Number(lines.find((l) => l.line_key === key)?.amount || 0);

  return <main className="page-container" >
    <header className="page-header"><div><p className="eyebrow">{tr("ACCOUNTANT AI / القوائم المالية")}</p><h1>{tr("قائمة التدفقات النقدية (الطريقة غير المباشرة)")}</h1><p>{tr("من القيود المرحّلة وتصنيف الحسابات. تحتاج مراجعة محاسب قانوني قبل اعتمادها رسمياً.")}</p></div><a className="button button-secondary" href="/dashboard">{tr("العودة للوحة التحكم")}</a></header>
    {error && <div className="alert alert-error" role="alert">{error}</div>}
    <section className="panel"><form className="form-grid" onSubmit={show}>
      <label>{tr("المؤسسة")}<select value={organizationId} onChange={(e) => setOrganizationId(e.target.value)}>{organizations.map((o) => <option key={o.organization_id} value={o.organization_id}>{o.organizations?.name || o.organization_id}</option>)}</select></label>
      <label>{tr("الشركة")}<select value={companyId} onChange={(e) => setCompanyId(e.target.value)}>{companies.map((c) => <option key={c.id} value={c.id}>{c.legal_name}</option>)}</select></label>
      <label>{tr("من")}<input required type="date" value={from} onChange={(e) => setFrom(e.target.value)} /></label>
      <label>{tr("إلى")}<input required type="date" value={to} onChange={(e) => setTo(e.target.value)} /></label>
      <button disabled={loading || !companyId}>{loading ? tr("جارٍ الإعداد...") : tr("عرض القائمة")}</button>
    </form></section>
    {lines.length > 0 && <section className="panel"><div className="table-wrap"><table><tbody>
      {blocks.map((block) => {
        const rows = lines.filter((l) => block.sections.includes(l.section));
        if (!rows.length) return null;
        return [
          <tr key={block.title}><th colSpan={2}>{block.title}</th></tr>,
          ...rows.map((l) => <tr key={l.section + l.line_key + l.account_code}><td>{l.account_code ? tr("التغير في ") + l.account_code + " - " + l.account_name : lineLabel[l.line_key]}</td><td>{money(l.amount)}</td></tr>),
          <tr key={block.total}><th>{block.total}</th><th>{money(sum(rows))}</th></tr>,
        ];
      })}
      <tr><td>{tr("صافي التغير في النقدية")}</td><td>{money(cash("closing") - cash("opening"))}</td></tr>
      <tr><td>{tr("النقدية أول المدة")}</td><td>{money(cash("opening"))}</td></tr>
      <tr><th>{tr("النقدية آخر المدة")}</th><th>{money(cash("closing"))}</th></tr>
    </tbody></table></div></section>}
  </main>;
}
