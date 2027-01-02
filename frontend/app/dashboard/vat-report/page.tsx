"use client";

import { downloadCsv } from "@/lib/csv-download";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { locale, tr } from "@/lib/i18n";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string };
type Line = { direction: "output" | "input"; code: string | null; category: string | null; rate: string; base_amount: string; tax_amount: string };
type Note = { note_number: string; note_type: string; note_date: string; total_amount: string; currency: string };
type Report = { lines: Line[]; output_tax: string; input_tax: string; ledger_output_tax: string; ledger_input_tax: string; notes: Note[] };

const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";
const money = (v: string | number) => new Intl.NumberFormat(locale(), { minimumFractionDigits: 2, maximumFractionDigits: 2 }).format(Number(v || 0));
const noteLabel: Record<string, string> = { sales_credit_note: tr("إشعار دائن مبيعات"), sales_debit_note: tr("إشعار مدين مبيعات"), purchase_credit_note: tr("إشعار دائن مشتريات"), purchase_debit_note: tr("إشعار مدين مشتريات") };
const day = (d: Date) => d.getFullYear() + "-" + String(d.getMonth() + 1).padStart(2, "0") + "-" + String(d.getDate()).padStart(2, "0");

export default function VatReportPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [organizationId, setOrganizationId] = useState("");
  const [companyId, setCompanyId] = useState("");
  const [token, setToken] = useState("");
  const now = new Date();
  const [from, setFrom] = useState(day(new Date(now.getFullYear(), now.getMonth(), 1)));
  const [to, setTo] = useState(day(now));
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

  useEffect(() => {
    if (!organizationId || !token) return;
    void request("/v1/organizations/" + organizationId + "/companies").then((result) => {
      const list: Company[] = result.companies || [];
      setCompanies(list);
      setCompanyId(list[0]?.id || "");
    }).catch((e: Error) => setError(e.message));
  }, [organizationId, token, request]);

  useEffect(() => { setReport(null); setError(""); }, [companyId, from, to]);

  async function show(e: FormEvent) {
    e.preventDefault();
    setError("");
    try { setReport(await request("/v1/companies/" + companyId + "/reports/vat?from_date=" + from + "&to_date=" + to)); }
    catch (err) { setReport(null); setError(err instanceof Error ? err.message : tr("تعذر تنفيذ العملية")); }
  }

  const difference = report ? Number(report.ledger_output_tax) - Number(report.output_tax) - (Number(report.ledger_input_tax) - Number(report.input_tax)) : 0;

  return <main className="page-container">
    <header className="page-header"><div><p className="eyebrow">{tr("ACCOUNTANT AI / الضرائب")}</p><h1>{tr("تقرير ضريبة القيمة المضافة")}</h1><p>{tr("ملخص من القيود المرحلة بالعملة الأساسية. ليس إقراراً ضريبياً؛ راجعه مع محاسب قبل التقديم.")}</p></div><a className="button button-secondary" href="/dashboard">{tr("العودة للوحة التحكم")}</a></header>
    {error && <div className="alert alert-error" role="alert">{error}</div>}
    <section className="panel"><h2>{tr("مساحة العمل")}</h2><div className="form-grid">
      <label>{tr("المؤسسة")}<select value={organizationId} onChange={(e) => setOrganizationId(e.target.value)}>{organizations.map((o) => <option key={o.organization_id} value={o.organization_id}>{o.organizations?.name || o.organization_id}</option>)}</select></label>
      <label>{tr("الشركة")}<select value={companyId} onChange={(e) => setCompanyId(e.target.value)}>{companies.map((c) => <option key={c.id} value={c.id}>{c.legal_name}</option>)}</select></label>
    </div></section>
    <section className="panel"><h2>{tr("الفترة")}</h2><form className="form-grid" onSubmit={show}>
      <label>{tr("من تاريخ")}<input required type="date" value={from} onChange={(e) => setFrom(e.target.value)} /></label>
      <label>{tr("إلى تاريخ")}<input required type="date" value={to} onChange={(e) => setTo(e.target.value)} /></label>
      <button disabled={!companyId}>{tr("عرض التقرير")}</button>
    </form></section>
    {report && <section className="panel"><h2>{tr("الملخص")}</h2>
      <button type="button" className="button-secondary" onClick={() => downloadCsv("vat-" + from + "-" + to + ".csv", [tr("النوع"), tr("الكود"), tr("النسبة %"), tr("الوعاء"), tr("الضريبة")], report.lines.map((l) => [l.direction === "output" ? tr("مبيعات") : tr("مشتريات"), l.code || "", Number(l.rate), Number(l.base_amount), Number(l.tax_amount)]))}>{tr("تصدير CSV")}</button>
      <p>{tr("ضريبة المخرجات (المبيعات):")} <strong>{money(report.output_tax)}</strong></p>
      <p>{tr("ضريبة المدخلات (المشتريات):")} <strong>{money(report.input_tax)}</strong></p>
      <p>{tr("الصافي من الفواتير (مخرجات ناقص مدخلات):")} <strong>{money(Number(report.output_tax) - Number(report.input_tax))}</strong></p>
      {Math.abs(difference) >= 0.01 && <div className="alert alert-error" role="alert">{tr("حسابات الضريبة في الدفاتر تختلف عن الفواتير بمقدار {0}. راجع القيود اليدوية والإشعارات.", money(difference))}</div>}
      <div className="table-wrap"><table><thead><tr><th>{tr("النوع")}</th><th>{tr("الكود")}</th><th>{tr("النسبة %")}</th><th>{tr("الوعاء")}</th><th>{tr("الضريبة")}</th></tr></thead><tbody>
        {report.lines.map((l) => <tr key={l.direction + l.code + l.category + l.rate}><td>{l.direction === "output" ? tr("مبيعات") : tr("مشتريات")}</td><td>{l.code || tr("بدون كود ضريبي")}</td><td>{Number(l.rate)}</td><td>{money(l.base_amount)}</td><td>{money(l.tax_amount)}</td></tr>)}
        {!report.lines.length && <tr><td colSpan={5}>{tr("لا توجد فواتير مرحلة في هذه الفترة.")}</td></tr>}
      </tbody></table></div>
      {report.notes.length > 0 && <><h3>{tr("إشعارات الفترة")}</h3><p className="muted">{tr("هذه الإشعارات مرحلة بدون ضريبة ولا تدخل في الأرقام أعلاه. تأكد أنها لا تحتاج تعديلاً ضريبياً.")}</p>
        <div className="table-wrap"><table><thead><tr><th>{tr("التاريخ")}</th><th>{tr("النوع")}</th><th>{tr("الرقم")}</th><th>{tr("المبلغ")}</th></tr></thead><tbody>
          {report.notes.map((n) => <tr key={n.note_type + n.note_number}><td>{n.note_date}</td><td>{noteLabel[n.note_type] || n.note_type}</td><td>{n.note_number}</td><td>{money(n.total_amount)} {n.currency}</td></tr>)}
        </tbody></table></div></>}
    </section>}
  </main>;
}
