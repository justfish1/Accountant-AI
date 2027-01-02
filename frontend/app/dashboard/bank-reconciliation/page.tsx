"use client";

import { tr, locale } from "@/lib/i18n";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string };
type Account = { id: string; code: string; name: string; account_type: string; is_active: boolean; is_cash_bank?: boolean };
type ReconciliationLine = { id: string; line_number: number; transaction_date: string; description: string; reference: string | null; signed_amount: string; bank_reconciliation_matches?: { id: string; journal_entry_line_id: string; voided_at: string | null }[] };
type Statement = { id: string; bank_account_id: string; statement_number: string; currency: string; period_start: string; period_end: string; opening_balance: string; closing_balance: string; status: string; bank_reconciliation_lines?: ReconciliationLine[] };
type LedgerLine = { id: string; description: string | null; debit: string; credit: string; journal_entries: { entry_number: number; entry_date: string; description: string } };
const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";
const money = (n: string) => new Intl.NumberFormat(locale(), { maximumFractionDigits: 4 }).format(Number(n || 0));

export default function BankReconciliationPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [organizationId, setOrganizationId] = useState("");
  const [companyId, setCompanyId] = useState("");
  const [token, setToken] = useState("");
  const [accounts, setAccounts] = useState<Account[]>([]);
  const [statements, setStatements] = useState<Statement[]>([]);
  const [ledgerLines, setLedgerLines] = useState<LedgerLine[]>([]);
  const [bankAccountId, setBankAccountId] = useState("");
  const [selectedStatementId, setSelectedStatementId] = useState("");
  const [selectedStatementLineId, setSelectedStatementLineId] = useState("");
  const [selectedLedgerLineId, setSelectedLedgerLineId] = useState("");
  const [statementNumber, setStatementNumber] = useState("");
  const [periodStart, setPeriodStart] = useState("");
  const [periodEnd, setPeriodEnd] = useState("");
  const [openingBalance, setOpeningBalance] = useState("");
  const [closingBalance, setClosingBalance] = useState("");
  const [transactionDate, setTransactionDate] = useState("");
  const [description, setDescription] = useState("");
  const [reference, setReference] = useState("");
  const [signedAmount, setSignedAmount] = useState("");
  const [voidReason, setVoidReason] = useState("");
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

  const loadStatements = useCallback(async () => {
    if (!companyId || !token) return;
    const [accountResult, statementResult] = await Promise.all([
      request("/v1/companies/" + companyId + "/accounts"),
      request("/v1/companies/" + companyId + "/bank-reconciliation-statements"),
    ]);
    setAccounts((accountResult.accounts || []).filter((a: Account) => a.is_active && a.account_type === "asset"));
    const rows: Statement[] = statementResult.bank_reconciliation_statements || [];
    setStatements(rows);
    if (!bankAccountId) setBankAccountId((accountResult.accounts || []).find((a: Account) => a.is_active && a.is_cash_bank)?.id || "");
    if (!selectedStatementId && rows[0]) setSelectedStatementId(rows[0].id);
  }, [companyId, token, request, bankAccountId, selectedStatementId]);

  const loadLedgerLines = useCallback(async () => {
    if (!companyId || !token || !bankAccountId) { setLedgerLines([]); return; }
    const result = await request("/v1/companies/" + companyId + "/bank-ledger-lines?bank_account_id=" + bankAccountId);
    setLedgerLines(result.bank_ledger_lines || []);
  }, [companyId, token, bankAccountId, request]);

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
        const rows: Organization[] = body.organizations || [];
        if (!active) return;
        setOrganizations(rows);
        if (rows[0]) setOrganizationId(rows[0].organization_id);
      } catch (e) {
        if (active) setError(e instanceof Error ? e.message : tr("تعذر تحميل البيانات"));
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
    void loadStatements().catch(e => setError(e instanceof Error ? e.message : tr("تعذر تحميل التسويات")));
  }, [companyId, token, loadStatements]);

  useEffect(() => {
    if (!companyId || !token || !bankAccountId) return;
    void loadLedgerLines().catch(e => setError(e instanceof Error ? e.message : tr("تعذر تحميل قيود البنك")));
  }, [companyId, token, bankAccountId, loadLedgerLines]);

  const selectedStatement = statements.find(s => s.id === selectedStatementId);
  const openStatements = statements.filter(s => s.status === "draft");

  async function runAction(action: () => Promise<void>, success: string) {
    setSaving(true); setError(""); setNotice("");
    try { await action(); setNotice(success); await loadStatements(); await loadLedgerLines(); }
    catch (e) { setError(e instanceof Error ? e.message : tr("تعذر تنفيذ العملية")); }
    finally { setSaving(false); }
  }

  async function createStatement(event: FormEvent) {
    event.preventDefault();
    await runAction(async () => {
      const result = await request("/v1/organizations/" + organizationId + "/companies/" + companyId + "/bank-reconciliation-statements", {
        method: "POST",
        body: JSON.stringify({ bank_account_id: bankAccountId, statement_number: statementNumber, period_start: periodStart, period_end: periodEnd, opening_balance: openingBalance, closing_balance: closingBalance }),
      });
      setSelectedStatementId(result.bank_reconciliation_statement.statement_id);
      setStatementNumber(""); setOpeningBalance(""); setClosingBalance("");
    }, tr("تم إنشاء كشف البنك كمسودة."));
  }

  async function addLine(event: FormEvent) {
    event.preventDefault();
    if (!selectedStatementId) return;
    await runAction(async () => {
      await request("/v1/companies/" + companyId + "/bank-reconciliation-statements/" + selectedStatementId + "/lines", {
        method: "POST", body: JSON.stringify({ transaction_date: transactionDate, description, reference: reference || null, signed_amount: signedAmount }),
      });
      setDescription(""); setReference(""); setSignedAmount("");
    }, tr("تمت إضافة حركة كشف البنك."));
  }

  async function matchLine() {
    if (!selectedStatementId || !selectedStatementLineId || !selectedLedgerLineId) return;
    await runAction(async () => {
      await request("/v1/companies/" + companyId + "/bank-reconciliation-statements/" + selectedStatementId + "/matches", {
        method: "POST", body: JSON.stringify({ statement_line_id: selectedStatementLineId, journal_entry_line_id: selectedLedgerLineId }),
      });
    }, tr("تمت مطابقة الحركة مع قيد مُرحّل."));
  }

  async function finalizeStatement() {
    if (!selectedStatementId) return;
    await runAction(async () => {
      await request("/v1/companies/" + companyId + "/bank-reconciliation-statements/" + selectedStatementId + "/finalize", { method: "POST" });
    }, tr("تم اعتماد التسوية البنكية بعد التحقق من المطابقة والأرصدة."));
  }

  async function voidStatement() {
    if (!selectedStatementId || voidReason.trim().length < 5) return;
    await runAction(async () => {
      await request("/v1/companies/" + companyId + "/bank-reconciliation-statements/" + selectedStatementId + "/void", {
        method: "POST", body: JSON.stringify({ reason: voidReason }),
      });
      setVoidReason("");
    }, tr("تم إلغاء المسودة مع الاحتفاظ بسجل المطابقات."));
  }

  if (loading) return <main className="page-container" ><p>{tr("جارٍ تحميل التسويات البنكية...")}</p></main>;

  return <main className="page-container" >
    <header className="page-header">
      <div><p className="eyebrow">{tr("ACCOUNTANT AI / الخزينة والبنوك")}</p><h1>{tr("التسوية البنكية")}</h1><p>{tr("مطابقة كشف البنك مع القيود المُرحّلة، دون إنشاء قيود تلقائية.")}</p></div>
      <a className="button button-secondary" href="/dashboard">{tr("العودة للوحة التحكم")}</a>
    </header>
    {error && <div className="alert alert-error" role="alert">{error}</div>}
    {notice && <div className="alert alert-success" role="status">{notice}</div>}
    <section className="panel">
      <h2>{tr("اختيار المؤسسة والشركة والحساب البنكي")}</h2>
      <div className="form-grid">
        <label>{tr("المؤسسة")}<select value={organizationId} onChange={e => setOrganizationId(e.target.value)}>{organizations.map(o => <option key={o.organization_id} value={o.organization_id}>{o.organizations?.name || o.organization_id}</option>)}</select></label>
        <label>{tr("الشركة")}<select value={companyId} onChange={e => setCompanyId(e.target.value)}>{companies.map(c => <option key={c.id} value={c.id}>{c.legal_name}</option>)}</select></label>
        <label>{tr("حساب البنك")}<select value={bankAccountId} onChange={e => setBankAccountId(e.target.value)}><option value="">{tr("اختر حساباً")}</option>{accounts.filter(a => a.is_cash_bank).map(a => <option key={a.id} value={a.id}>{a.code} - {a.name}</option>)}</select></label>
      </div>
      {!accounts.some(a => a.is_cash_bank && a.is_active) && <p className="muted">{tr("لا يوجد حساب مُصنّف كصندوق/بنك. صنّف حساباً من شاشة التحصيلات والمدفوعات أولاً.")}</p>}
    </section>
    <section className="panel">
      <h2>{tr("إنشاء كشف بنك")}</h2>
      <form onSubmit={createStatement} className="form-grid">
        <label>{tr("رقم الكشف")}<input required maxLength={120} value={statementNumber} onChange={e => setStatementNumber(e.target.value)} /></label>
        <label>{tr("من تاريخ")}<input required type="date" value={periodStart} onChange={e => setPeriodStart(e.target.value)} /></label>
        <label>{tr("إلى تاريخ")}<input required type="date" value={periodEnd} onChange={e => setPeriodEnd(e.target.value)} /></label>
        <label>{tr("رصيد أول المدة")}<input required type="number" step="0.0001" value={openingBalance} onChange={e => setOpeningBalance(e.target.value)} /></label>
        <label>{tr("رصيد آخر المدة")}<input required type="number" step="0.0001" value={closingBalance} onChange={e => setClosingBalance(e.target.value)} /></label>
        <button disabled={saving || !bankAccountId || !companyId}>{tr("إنشاء مسودة كشف")}</button>
      </form>
    </section>
    <section className="panel">
      <h2>{tr("الكشوف المسجلة")}</h2>
      <div className="form-grid">
        <label>{tr("الكشف الحالي")}<select value={selectedStatementId} onChange={e => { const id = e.target.value; setSelectedStatementId(id); const statement = statements.find(s => s.id === id); if (statement) setBankAccountId(statement.bank_account_id); }}><option value="">{tr("اختر كشفاً")}</option>{statements.map(s => <option key={s.id} value={s.id}>{s.statement_number} — {s.status}</option>)}</select></label>
      </div>
      {selectedStatement && <>
        <p>{tr("العملة: ")}{selectedStatement.currency}{tr(" · الفترة: ")}{selectedStatement.period_start}{tr(" إلى ")}{selectedStatement.period_end}{tr(" · أول المدة: ")}{money(selectedStatement.opening_balance)}{tr(" · آخر المدة: ")}{money(selectedStatement.closing_balance)}</p>
        <p>{tr("الحالة: ")}<strong>{selectedStatement.status === "draft" ? tr("مسودة") : selectedStatement.status === "reconciled" ? tr("تمت التسوية") : tr("ملغي")}</strong></p>
        <div className="table-wrap"><table><thead><tr><th>{tr("التاريخ")}</th><th>{tr("البيان")}</th><th>{tr("المرجع")}</th><th>{tr("المبلغ (+ إيداع / - سحب)")}</th><th>{tr("المطابقة")}</th></tr></thead><tbody>
          {(selectedStatement.bank_reconciliation_lines || []).map(line => <tr key={line.id}><td>{line.transaction_date}</td><td>{line.description}</td><td>{line.reference || "—"}</td><td>{money(line.signed_amount)}</td><td>{(line.bank_reconciliation_matches || []).some(m => !m.voided_at) ? tr("مطابق") : tr("غير مطابق")}</td></tr>)}
        </tbody></table></div>
      </>}
    </section>
    {selectedStatement?.status === "draft" && <>
      <section className="panel">
        <h2>{tr("إضافة حركة من كشف البنك")}</h2>
        <form onSubmit={addLine} className="form-grid">
          <label>{tr("التاريخ")}<input required type="date" value={transactionDate} onChange={e => setTransactionDate(e.target.value)} /></label>
          <label>{tr("البيان")}<input required maxLength={500} value={description} onChange={e => setDescription(e.target.value)} /></label>
          <label>{tr("المرجع")}<input maxLength={120} value={reference} onChange={e => setReference(e.target.value)} /></label>
          <label>{tr("المبلغ الموقّع")}<input required type="number" step="0.0001" value={signedAmount} onChange={e => setSignedAmount(e.target.value)} /><small>{tr("الإيداع موجب والسحب سالب.")}</small></label>
          <button disabled={saving}>{tr("إضافة الحركة")}</button>
        </form>
      </section>
      <section className="panel">
        <h2>{tr("مطابقة مع دفتر الأستاذ")}</h2>
        <div className="form-grid">
          <label>{tr("حركة كشف البنك غير المطابقة")}<select value={selectedStatementLineId} onChange={e => setSelectedStatementLineId(e.target.value)}><option value="">{tr("اختر حركة")}</option>{(selectedStatement.bank_reconciliation_lines || []).filter(l => !(l.bank_reconciliation_matches || []).some(m => !m.voided_at)).map(l => <option key={l.id} value={l.id}>{l.transaction_date} · {l.description} · {money(l.signed_amount)}</option>)}</select></label>
          <label>{tr("قيد بنكي مُرحّل")}<select value={selectedLedgerLineId} onChange={e => setSelectedLedgerLineId(e.target.value)}><option value="">{tr("اختر قيداً")}</option>{ledgerLines.map(l => <option key={l.id} value={l.id}>{l.journal_entries.entry_date} · #{l.journal_entries.entry_number} · {l.description || l.journal_entries.description} · {money(String(Number(l.debit) - Number(l.credit)))}</option>)}</select></label>
          <button type="button" disabled={saving || !selectedStatementLineId || !selectedLedgerLineId} onClick={matchLine}>{tr("مطابقة الحركة")}</button>
        </div>
        <p className="muted">{tr("المطابقة لا تقبل إلا القيد المُرحّل على نفس حساب البنك وبنفس المبلغ والإشارة تماماً. لا يتم إنشاء قيود تلقائية للرسوم أو الحركات المجهولة.")}</p>
      </section>
      <section className="panel">
        <h2>{tr("إنهاء أو إلغاء الكشف")}</h2>
        <p>{tr("لن يتم إنهاء التسوية إلا بعد مطابقة كل الحركات وتساوي رصيد أول المدة زائد صافي الحركات مع رصيد آخر المدة.")}</p>
        <button disabled={saving || !(selectedStatement.bank_reconciliation_lines || []).length || (selectedStatement.bank_reconciliation_lines || []).some(l => !(l.bank_reconciliation_matches || []).some(m => !m.voided_at))} onClick={finalizeStatement}>{tr("إنهاء التسوية")}</button>
        <div className="form-grid"><label>{tr("سبب إلغاء المسودة")}<input value={voidReason} minLength={5} maxLength={500} onChange={e => setVoidReason(e.target.value)} /></label><button className="button-secondary" disabled={saving || voidReason.trim().length < 5} onClick={voidStatement}>{tr("إلغاء المسودة")}</button></div>
      </section>
    </>}
    <section className="panel"><h2>{tr("ضوابط مهمة")}</h2><ul><li>{tr("المطابقة مرتبطة بحركات دفتر الأستاذ المُرحّلة فقط.")}</li><li>{tr("لا يمكن استخدام حركة كشف أو قيد أستاذ في مطابقتين نشطتين.")}</li><li>{tr("الإلغاء يحتفظ بتاريخ المطابقات ويتيح استخدام القيود في كشف بديل.")}</li><li>{tr("الرسوم البنكية والفروق تحتاج قيداً مستقلاً ومراجعة واعتماداً قبل الترحيل.")}</li></ul></section>
  </main>;
}
