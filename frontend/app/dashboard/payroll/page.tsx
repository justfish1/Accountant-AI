"use client";

import { downloadCsv } from "@/lib/csv-download";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { locale, tr } from "@/lib/i18n";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string };
type Account = { id: string; code: string; name: string; account_type: string; is_active: boolean; is_cash_bank?: boolean };
type Employee = { id: string; employee_code: string; full_name: string; monthly_salary: string; insurable_salary: string | null; is_active: boolean };
type RunLine = { employee_code: string; full_name: string; gross: string; employee_si: string; employer_si: string; income_tax: string; net_pay: string };
type Run = { id: string; payroll_month: string; status: string; journal_entry_id: string | null; payment_journal_entry_id: string | null; payroll_run_lines: RunLine[] };
type Bracket = { up_to: string; rate: string };

const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";
const money = (v: string | number) => new Intl.NumberFormat(locale(), { minimumFractionDigits: 2, maximumFractionDigits: 2 }).format(Number(v || 0));
const statusLabel: Record<string, string> = { draft: tr("مسودة"), approved: tr("معتمد"), journal_draft_created: tr("مسودة قيد"), void: tr("ملغى") };
const errorLabel: Record<string, string> = {
  "Post the payroll journal before paying salaries": tr("رحّل قيد المرتبات قبل الصرف"),
  "Salaries for this run already have a payment entry": tr("يوجد قيد صرف لهذا المسير بالفعل"),
  "Choose an active cash or bank account": tr("اختر حساب خزينة أو بنك نشطاً"),
  "Reverse the salary payment before voiding the run": tr("اعكس قيد صرف المرتبات قبل إلغاء المسير"),
  "Invalid tax brackets": tr("شرائح الضريبة غير صحيحة: رتّبها تصاعدياً واترك حد الشريحة الأخيرة فارغاً"),
  "Payroll accounts must be active expense and liability accounts": tr("حسابات المرتبات يجب أن تكون حسابات مصروف والتزام نشطة"),
  "Set up payroll settings first": tr("احفظ إعدادات المرتبات أولاً"),
  "No active employees": tr("لا يوجد موظفون نشطون"),
  "A payroll run already exists for this month": tr("يوجد مسير لهذا الشهر بالفعل"),
  "Deductions exceed the salary for an employee": tr("الاستقطاعات تتجاوز مرتب أحد الموظفين"),
  "Entry date must be inside an open accounting period": tr("تاريخ القيد خارج الفترات المحاسبية المفتوحة"),
  "Payroll run action is not allowed": tr("هذا الإجراء غير متاح لحالة المسير الحالية"),
  "Creator cannot approve their own payroll run": tr("لا يمكن لمنشئ المسير اعتماده"),
  "Payroll permission denied": tr("ليست لديك صلاحية على المرتبات"),
};

const rateFields = [
  ["employee_si_rate", tr("نسبة تأمينات الموظف %")], ["employer_si_rate", tr("نسبة تأمينات صاحب العمل %")],
  ["si_min_base", tr("الحد الأدنى لأجر التأمينات")], ["si_max_base", tr("الحد الأقصى لأجر التأمينات (اختياري)")],
  ["annual_exemption", tr("الإعفاء السنوي")],
] as const;
const accountFields = [
  ["salary_expense_account_id", tr("حساب مصروف المرتبات"), "expense"],
  ["employer_si_expense_account_id", tr("حساب مصروف تأمينات صاحب العمل"), "expense"],
  ["si_payable_account_id", tr("حساب التأمينات المستحقة"), "liability"],
  ["tax_payable_account_id", tr("حساب ضريبة المرتبات المستحقة"), "liability"],
  ["salaries_payable_account_id", tr("حساب المرتبات المستحقة"), "liability"],
] as const;
const emptyEmployee = { employee_code: "", full_name: "", monthly_salary: "", insurable_salary: "", is_active: true };

export default function PayrollPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [organizationId, setOrganizationId] = useState("");
  const [companyId, setCompanyId] = useState("");
  const [token, setToken] = useState("");
  const [accounts, setAccounts] = useState<Account[]>([]);
  const [employees, setEmployees] = useState<Employee[]>([]);
  const [runs, setRuns] = useState<Run[]>([]);
  const [form, setForm] = useState<Record<string, string>>({});
  const [brackets, setBrackets] = useState<Bracket[]>([{ up_to: "", rate: "" }]);
  const [employee, setEmployee] = useState(emptyEmployee);
  const [month, setMonth] = useState(new Date().toISOString().slice(0, 7));
  const [payAccount, setPayAccount] = useState("");
  const [payDate, setPayDate] = useState(new Date().toISOString().slice(0, 10));
  const [slip, setSlip] = useState<{ month: string; line: RunLine } | null>(null);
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
    const [p, a] = await Promise.all([
      request("/v1/companies/" + companyId + "/payroll"),
      request("/v1/companies/" + companyId + "/accounts"),
    ]);
    setEmployees(p.employees || []);
    setRuns(p.runs || []);
    setAccounts((a.accounts || []).filter((x: Account) => x.is_active));
    if (p.settings) {
      const text = (value: unknown) => (value === null || value === undefined ? "" : String(value));
      setForm(Object.fromEntries([...rateFields, ...accountFields].map(([key]) => [key, text(p.settings[key])])));
      setBrackets(p.settings.tax_brackets.map((b: Record<string, unknown>) => ({ up_to: text(b.up_to), rate: text(b.rate) })));
    }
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
    setSlip(null); setPayAccount(""); setEmployees([]); setRuns([]); setForm({}); setBrackets([{ up_to: "", rate: "" }]); setEmployee(emptyEmployee); setError(""); setNotice("");
    void load().catch((e: Error) => setError(e.message));
  }, [load]);

  async function run(path: string, body: unknown, message: string) {
    setSaving(true); setError(""); setNotice("");
    try {
      await request("/v1/companies/" + companyId + "/payroll/" + path, { method: "POST", body: body === undefined ? undefined : JSON.stringify(body) });
      await load();
      setNotice(message);
    } catch (e) { setError(e instanceof Error ? e.message : tr("تعذر تنفيذ العملية")); }
    finally { setSaving(false); }
  }

  function saveSettings(e: FormEvent) {
    e.preventDefault();
    void run("settings", {
      ...form,
      si_max_base: form.si_max_base || null,
      tax_brackets: brackets.map((b) => ({ up_to: b.up_to || null, rate: b.rate })),
    }, tr("تم حفظ إعدادات المرتبات."));
  }

  function saveEmployee(e: FormEvent) {
    e.preventDefault();
    void run("employees", { ...employee, insurable_salary: employee.insurable_salary || null }, tr("تم حفظ الموظف."));
    setEmployee(emptyEmployee);
  }

  function exportRun(r: Run) {
    downloadCsv("payroll-" + r.payroll_month.slice(0, 7) + ".csv",
      [tr("الكود"), tr("الاسم"), tr("الإجمالي"), tr("تأمينات الموظف"), tr("تأمينات صاحب العمل"), tr("الضريبة"), tr("الصافي")],
      r.payroll_run_lines.map((l) => [l.employee_code, l.full_name, Number(l.gross), Number(l.employee_si), Number(l.employer_si), Number(l.income_tax), Number(l.net_pay)]));
  }

  const total = (lines: RunLine[], key: "gross" | "net_pay") => lines.reduce((sum, line) => sum + Number(line[key]), 0);
  const act = (id: string, action: string, label: string) => <button disabled={saving} onClick={() => void run("runs/" + id + "/" + action, undefined, tr("تم تنفيذ الإجراء."))}>{label}</button>;

  return <main className="page-container">
    <header className="page-header"><div><p className="eyebrow">{tr("ACCOUNTANT AI / المرتبات")}</p><h1>{tr("المرتبات")}</h1><p>{tr("النظام لا يفترض أي نسبة تأمينات أو شريحة ضريبة. أدخلها بعد مراجعتها مع محاسب قانوني.")}</p></div><a className="button button-secondary" href="/dashboard">{tr("العودة للوحة التحكم")}</a></header>
    {error && <div className="alert alert-error" role="alert">{error}</div>}{notice && <div className="alert alert-success" role="status">{notice}</div>}
    <section className="panel"><h2>{tr("مساحة العمل")}</h2><div className="form-grid">
      <label>{tr("المؤسسة")}<select value={organizationId} onChange={(e) => setOrganizationId(e.target.value)}>{organizations.map((o) => <option key={o.organization_id} value={o.organization_id}>{o.organizations?.name || o.organization_id}</option>)}</select></label>
      <label>{tr("الشركة")}<select value={companyId} onChange={(e) => setCompanyId(e.target.value)}>{companies.map((c) => <option key={c.id} value={c.id}>{c.legal_name}</option>)}</select></label>
    </div></section>
    <section className="panel"><h2>{tr("إعدادات المرتبات")}</h2><form className="form-grid" onSubmit={saveSettings}>
      {rateFields.map(([key, label]) => <label key={key}>{label}<input type="number" min="0" step="any" required={key !== "si_max_base"} value={form[key] || ""} onChange={(e) => setForm({ ...form, [key]: e.target.value })} /></label>)}
      {accountFields.map(([key, label, type]) => <label key={key}>{label}<select required value={form[key] || ""} onChange={(e) => setForm({ ...form, [key]: e.target.value })}><option value="">{tr("اختر الحساب")}</option>{accounts.filter((a) => a.account_type === type).map((a) => <option key={a.id} value={a.id}>{a.code} - {a.name}</option>)}</select></label>)}
      <fieldset><legend>{tr("شرائح الضريبة السنوية (اترك حد الشريحة الأخيرة فارغاً)")}</legend>
        {brackets.map((b, index) => <div className="form-grid" key={index}>
          <label>{tr("حتى مبلغ")}<input type="number" min="0" step="any" value={b.up_to} onChange={(e) => setBrackets(brackets.map((x, i) => i === index ? { ...x, up_to: e.target.value } : x))} /></label>
          <label>{tr("النسبة %")}<input type="number" min="0" max="100" step="any" required value={b.rate} onChange={(e) => setBrackets(brackets.map((x, i) => i === index ? { ...x, rate: e.target.value } : x))} /></label>
          <button type="button" className="button-secondary" disabled={brackets.length === 1} onClick={() => setBrackets(brackets.filter((_, i) => i !== index))}>{tr("حذف")}</button>
        </div>)}
        <button type="button" className="button-secondary" onClick={() => setBrackets([...brackets, { up_to: "", rate: "" }])}>{tr("إضافة شريحة")}</button>
      </fieldset>
      <button disabled={saving || !companyId}>{tr("حفظ")}</button>
    </form></section>
    <section className="panel"><h2>{tr("الموظفون")}</h2><form className="form-grid" onSubmit={saveEmployee}>
      <label>{tr("الكود")}<input required maxLength={30} value={employee.employee_code} onChange={(e) => setEmployee({ ...employee, employee_code: e.target.value })} /></label>
      <label>{tr("الاسم")}<input required maxLength={160} value={employee.full_name} onChange={(e) => setEmployee({ ...employee, full_name: e.target.value })} /></label>
      <label>{tr("المرتب الشهري")}<input required type="number" min="0" step="0.01" value={employee.monthly_salary} onChange={(e) => setEmployee({ ...employee, monthly_salary: e.target.value })} /></label>
      <label>{tr("أجر التأمينات (فارغ = المرتب)")}<input type="number" min="0" step="0.01" value={employee.insurable_salary} onChange={(e) => setEmployee({ ...employee, insurable_salary: e.target.value })} /></label>
      <label>{tr("الحالة")}<select value={employee.is_active ? "1" : "0"} onChange={(e) => setEmployee({ ...employee, is_active: e.target.value === "1" })}><option value="1">{tr("نشط")}</option><option value="0">{tr("موقوف")}</option></select></label>
      <button disabled={saving || !companyId}>{tr("حفظ")}</button>
    </form><div className="table-wrap"><table><thead><tr><th>{tr("الكود")}</th><th>{tr("الاسم")}</th><th>{tr("المرتب الشهري")}</th><th>{tr("الحالة")}</th><th>{tr("إجراء")}</th></tr></thead><tbody>
      {employees.map((p) => <tr key={p.id}><td>{p.employee_code}</td><td>{p.full_name}</td><td>{money(p.monthly_salary)}</td><td>{p.is_active ? tr("نشط") : tr("موقوف")}</td><td><button type="button" className="button-secondary" onClick={() => setEmployee({ employee_code: p.employee_code, full_name: p.full_name, monthly_salary: p.monthly_salary, insurable_salary: p.insurable_salary || "", is_active: p.is_active })}>{tr("تعديل")}</button></td></tr>)}
      {!employees.length && <tr><td colSpan={5}>{tr("لا يوجد موظفون بعد.")}</td></tr>}
    </tbody></table></div></section>
    <section className="panel"><h2>{tr("مسيرات المرتبات")}</h2><form className="form-grid" onSubmit={(e) => { e.preventDefault(); void run("runs", { payroll_month: month + "-01" }, tr("تم حساب مسير المرتبات كمسودة.")); }}>
      <label>{tr("الشهر")}<input required type="month" value={month} onChange={(e) => setMonth(e.target.value)} /></label>
      <button disabled={saving || !companyId}>{tr("حساب المسير")}</button>
    </form>
      {runs.map((r) => <div key={r.id}><h3>{r.payroll_month.slice(0, 7)} · {statusLabel[r.status] || r.status}</h3>
        <p className="muted">{tr("إجمالي المرتبات:")} {money(total(r.payroll_run_lines, "gross"))} · {tr("صافي المستحق:")} {money(total(r.payroll_run_lines, "net_pay"))}</p>
        <div className="table-wrap"><table><thead><tr><th>{tr("الموظف")}</th><th>{tr("الإجمالي")}</th><th>{tr("تأمينات الموظف")}</th><th>{tr("تأمينات صاحب العمل")}</th><th>{tr("الضريبة")}</th><th>{tr("الصافي")}</th><th>{tr("القسيمة")}</th></tr></thead><tbody>
          {r.payroll_run_lines.map((l) => <tr key={l.employee_code}><td>{l.employee_code} - {l.full_name}</td><td>{money(l.gross)}</td><td>{money(l.employee_si)}</td><td>{money(l.employer_si)}</td><td>{money(l.income_tax)}</td><td>{money(l.net_pay)}</td><td><button type="button" className="button-secondary" onClick={() => setSlip({ month: r.payroll_month.slice(0, 7), line: l })}>{tr("عرض")}</button></td></tr>)}
        </tbody></table></div>
        {r.status === "draft" && act(r.id, "approve", tr("اعتماد"))}
        {r.status === "approved" && act(r.id, "journal", tr("إنشاء مسودة القيد"))}
        <button type="button" className="button-secondary" onClick={() => exportRun(r)}>{tr("تصدير CSV")}</button>
        {r.status === "journal_draft_created" && <form className="form-grid" onSubmit={(e) => { e.preventDefault(); void run("runs/" + r.id + "/payment", { account_id: payAccount, payment_date: payDate }, tr("تم إنشاء مسودة قيد صرف المرتبات.")); }}>
          <label>{tr("حساب الصرف")}<select required value={payAccount} onChange={(e) => setPayAccount(e.target.value)}><option value="">{tr("اختر الحساب")}</option>{accounts.filter((a) => a.is_cash_bank).map((a) => <option key={a.id} value={a.id}>{a.code} - {a.name}</option>)}</select></label>
          <label>{tr("تاريخ الصرف")}<input required type="date" value={payDate} onChange={(e) => setPayDate(e.target.value)} /></label>
          <button disabled={saving}>{tr("صرف المرتبات")}</button>
        </form>}
        {r.payment_journal_entry_id && <small>{tr("قيد الصرف:")} {r.payment_journal_entry_id}</small>}
        {r.status !== "void" && act(r.id, "void", tr("إلغاء المسير"))}
        {r.journal_entry_id && <small>{tr("قيد اليومية:")} {r.journal_entry_id}</small>}
      </div>)}
      {!runs.length && <p className="muted">{tr("لا توجد مسيرات بعد.")}</p>}
    </section>
    {slip && <section className="panel print-area"><h2>{tr("قسيمة مرتب")} · {slip.month}</h2>
      <p>{companies.find((c) => c.id === companyId)?.legal_name}</p>
      <p>{slip.line.employee_code} - {slip.line.full_name}</p>
      <table><tbody>
        <tr><th>{tr("الإجمالي")}</th><td>{money(slip.line.gross)}</td></tr>
        <tr><th>{tr("تأمينات الموظف")}</th><td>{money(slip.line.employee_si)}</td></tr>
        <tr><th>{tr("الضريبة")}</th><td>{money(slip.line.income_tax)}</td></tr>
        <tr><th>{tr("الصافي")}</th><td>{money(slip.line.net_pay)}</td></tr>
      </tbody></table>
      <div className="no-print"><button type="button" onClick={() => window.print()}>{tr("طباعة")}</button> <button type="button" className="button-secondary" onClick={() => setSlip(null)}>{tr("إغلاق")}</button></div>
    </section>}
  </main>;
}
