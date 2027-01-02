"use client";

import { tr, locale } from "@/lib/i18n";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";
import { downloadCsv } from "@/lib/csv-download";

type Organization = { organization_id: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string; base_currency: string };
type Partner = { id: string; partner_code: string; partner_type: "customer" | "supplier" | "both"; legal_name: string; currency: string };
type Account = { id: string; code: string; name: string; account_type: string; is_active: boolean; is_cash_bank?: boolean };
type Balance = { invoice_id: string; partner_id: string; document_type: "sales_invoice" | "purchase_bill"; document_number: string; document_date: string; due_date: string | null; currency: string; total_amount: string; settled_amount: string; outstanding_amount: string; reserved_amount: string; available_to_allocate: string; days_past_due: number };
type Aging = { partner_id: string; document_type: "sales_invoice" | "purchase_bill"; currency: string; invoice_count: number; current_amount: string; overdue_1_30: string; overdue_31_60: string; overdue_61_90: string; overdue_over_90: string; total_outstanding: string };
type Period = { id: string; name: string; starts_on: string; ends_on: string; status: string };
type Allocation = { invoice_id: string; amount: string };
type Payment = { id: string; partner_id: string; payment_type: "customer_receipt" | "supplier_payment"; payment_number: string; payment_date: string; currency: string; amount: string; status: string; journal_entry_id: string | null; reversal_journal_entry_id: string | null; commercial_payment_allocations?: { invoice_id: string; amount: string }[] };
type PendingReversal = { payment_id: string; reversal_journal_entry_id: string; requested_at: string; journal_status: string };

const API = process.env.NEXT_PUBLIC_API_BASE_URL?.replace(/\/$/, "") || "";
const money = (value: string, currency: string) => new Intl.NumberFormat(locale(), { style: "currency", currency }).format(Number(value || 0));

export default function CommercialPaymentsPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [partners, setPartners] = useState<Partner[]>([]);
  const [accounts, setAccounts] = useState<Account[]>([]);
  const [balances, setBalances] = useState<Balance[]>([]);
  const [aging, setAging] = useState<Aging[]>([]);
  const [periods, setPeriods] = useState<Period[]>([]);
  const [reversalPeriodId, setReversalPeriodId] = useState("");
  const [reversalDate, setReversalDate] = useState(new Date().toISOString().slice(0, 10));
  const [payments, setPayments] = useState<Payment[]>([]);
  const [pendingReversals, setPendingReversals] = useState<PendingReversal[]>([]);
  const [organizationId, setOrganizationId] = useState("");
  const [companyId, setCompanyId] = useState("");
  const [token, setToken] = useState("");
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [filter, setFilter] = useState<"customer_receipt" | "supplier_payment">("customer_receipt");
  const [partnerId, setPartnerId] = useState("");
  const [cashAccountId, setCashAccountId] = useState("");
  const [paymentNumber, setPaymentNumber] = useState("");
  const [paymentDate, setPaymentDate] = useState(new Date().toISOString().slice(0, 10));
  const [amount, setAmount] = useState("");
  const [reference, setReference] = useState("");
  const [notes, setNotes] = useState("");
  const [allocations, setAllocations] = useState<Allocation[]>([{ invoice_id: "", amount: "" }]);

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

  const loadData = useCallback(async () => {
    if (!companyId || !token) return;
    const [partnerResult, accountResult, balanceResult, paymentResult, agingResult, periodResult, reversalResult] = await Promise.all([
      request("/v1/companies/" + companyId + "/business-partners"),
      request("/v1/companies/" + companyId + "/accounts"),
      request("/v1/companies/" + companyId + "/invoice-balances"),
      request("/v1/companies/" + companyId + "/commercial-payments"),
      request("/v1/companies/" + companyId + "/invoice-aging"),
      request("/v1/companies/" + companyId + "/accounting-periods"),
      request("/v1/companies/" + companyId + "/commercial-payment-reversals"),
    ]);
    setPartners((partnerResult.business_partners || []).filter((p: Partner) => p.partner_type === "both" || (filter === "customer_receipt" ? p.partner_type === "customer" : p.partner_type === "supplier")));
    setAccounts((accountResult.accounts || []).filter((a: Account) => a.is_active && a.account_type === "asset"));
    setBalances((balanceResult.invoice_balances || []).filter((b: Balance) => b.document_type === (filter === "customer_receipt" ? "sales_invoice" : "purchase_bill")));
    setPayments(paymentResult.commercial_payments || []);
    setPendingReversals(reversalResult.payment_reversals || []);
    setAging(agingResult.invoice_aging || []);
    const openPeriods: Period[] = (periodResult.accounting_periods || []).filter((p: Period) => p.status === "open");
    setPeriods(periodResult.accounting_periods || []);
    const matching = openPeriods.find(p => reversalDate >= p.starts_on && reversalDate <= p.ends_on) || openPeriods[0];
    setReversalPeriodId(current => current && openPeriods.some(p => p.id === current && reversalDate >= p.starts_on && reversalDate <= p.ends_on)
      ? current : matching?.id || "");
  }, [companyId, filter, request, reversalDate, token]);

  useEffect(() => {
    let active = true;
    async function initialize() {
      try {
        if (!API) throw new Error(tr("رابط API غير مضبوط. أضف NEXT_PUBLIC_API_BASE_URL إلى إعدادات بيئة التشغيل."));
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
  }, [organizationId, request, token]);

  useEffect(() => {
    if (!companyId || !token) return;
    let active = true;
    void loadData().catch(e => { if (active) setError(e instanceof Error ? e.message : tr("تعذر تحميل بيانات التحصيلات")); });
    return () => { active = false; };
  }, [companyId, filter, loadData, token]);

  const eligibleInvoices = balances.filter(b => b.partner_id === partnerId && b.currency === (partners.find(p => p.id === partnerId)?.currency || "") && Number(b.available_to_allocate) > 0);
  const allocated = allocations.reduce((sum, a) => sum + Number(a.amount || 0), 0);
  const allocatedUnits = allocations.reduce((sum, a) => sum + Math.round(Number(a.amount || 0) * 10000), 0);
  const amountUnits = Math.round(Number(amount || 0) * 10000);
  const selectedReversalPeriod = periods.find(p => p.id === reversalPeriodId && p.status === "open");
  const reversalDateInPeriod = !!selectedReversalPeriod && reversalDate >= selectedReversalPeriod.starts_on && reversalDate <= selectedReversalPeriod.ends_on;

  function changeFilter(next: "customer_receipt" | "supplier_payment") {
    setFilter(next); setPartnerId(""); setAllocations([{ invoice_id: "", amount: "" }]);
    setAmount(""); setNotice(""); setError("");
  }

  async function toggleCashBank(account: Account) {
    setSaving(true); setError(""); setNotice("");
    try {
      await request("/v1/organizations/" + organizationId + "/companies/" + companyId + "/accounts/" + account.id + "/cash-bank", {
        method: "POST",
        body: JSON.stringify({ enabled: !account.is_cash_bank }),
      });
      setNotice(account.is_cash_bank ? tr("تم إلغاء تصنيف الحساب كصندوق/بنك.") : tr("تم تصنيف الحساب كصندوق/بنك وتسجيل التغيير في سجل التدقيق."));
      await loadData();
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر تحديث تصنيف الحساب"));
    } finally {
      setSaving(false);
    }
  }

  async function submit(event: FormEvent) {
    event.preventDefault();
    if (!organizationId || !companyId || !partnerId || !cashAccountId) return;
    setSaving(true); setError(""); setNotice("");
    try {
      const result = await request("/v1/organizations/" + organizationId + "/companies/" + companyId + "/commercial-payments", {
        method: "POST",
        body: JSON.stringify({
          partner_id: partnerId,
          payment_type: filter,
          payment_number: paymentNumber,
          payment_date: paymentDate,
          currency: partners.find(p => p.id === partnerId)?.currency || "EGP",
          amount,
          cash_account_id: cashAccountId,
          allocations: allocations.filter(a => a.invoice_id && Number(a.amount) > 0).map(a => ({ invoice_id: a.invoice_id, amount: a.amount })),
          reference: reference || null,
          notes: notes || null,
        }),
      });
      const payment = result.commercial_payment;
      setNotice(tr("تم إنشاء مسودة الحركة. المبلغ غير المخصص: ") + money(payment.unapplied_amount, partners.find(p => p.id === partnerId)?.currency || "EGP") + tr(". لم يتم ترحيل أي قيد."));
      setPaymentNumber(""); setAmount(""); setReference(""); setNotes("");
      setAllocations([{ invoice_id: "", amount: "" }]);
      await loadData();
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر حفظ الحركة"));
    } finally {
      setSaving(false);
    }
  }

  async function action(payment: Payment, kind: "approve" | "journal-draft" | "void" | "reverse" | "cancel-reversal") {
    setSaving(true); setError(""); setNotice("");
    try {
      let body: RequestInit = { method: "POST" };
      if (kind === "void") {
        const reason = window.prompt(tr("اكتب سبب إلغاء المسودة (من 5 إلى 500 حرف):"));
        if (reason === null) return;
        body = { ...body, body: JSON.stringify({ reason }) };
      }
      const endpoint = kind === "reverse" ? "reverse" : kind === "cancel-reversal" ? "cancel-reversal" : kind;
      if (kind === "reverse") {
        if (!reversalPeriodId) throw new Error(tr("اختر فترة محاسبية مفتوحة لعكس القيد."));
        body = { ...body, body: JSON.stringify({ period_id: reversalPeriodId, reversal_date: reversalDate, description: tr("عكس حركة ") + payment.payment_number }) };
      }
      await request("/v1/companies/" + companyId + "/commercial-payments/" + payment.id + "/" + endpoint, body);
      setNotice(kind === "approve" ? tr("تم اعتماد الحركة بشكل مستقل.") : kind === "journal-draft" ? tr("تم إنشاء مسودة القيد؛ ما زالت بحاجة إلى اعتماد وترحيل منفصلين.") : kind === "reverse" ? tr("تم إنشاء مسودة عكس القيد. يجب اعتمادها وترحيلها من دفتر الأستاذ قبل تحرير تخصيص الفاتورة.") : kind === "cancel-reversal" ? tr("تم إلغاء مسودة العكس وتحرير الحركة لمحاولة جديدة.") : tr("تم إلغاء المسودة وتحرير مخصصاتها."));
      await loadData();
    } catch (e) {
      const message = e instanceof Error ? e.message : tr("تعذر تنفيذ الإجراء");
      setError(message === "Set the exchange rate before approval" ? tr("أدخل سعر الصرف من صفحة أسعار الصرف قبل الاعتماد.")
        : message === "Set the exchange gain and loss accounts first" ? tr("حدد حسابي أرباح وخسائر العملة من صفحة أسعار الصرف أولاً.") : message);
    } finally {
      setSaving(false);
    }
  }

  return <main className="bp-shell" >
    <header className="bp-header">
      <div><a href="/dashboard" className="bp-back">{tr("← العودة للوحة التحكم")}</a><p className="bp-eyebrow">ACCOUNTANT AI · RECEIVABLES & PAYABLES</p><h1>{tr("التحصيلات والمدفوعات")}</h1><p>{tr("إيصالات العملاء، مدفوعات الموردين، وتوزيعها على الفواتير مع دورة اعتماد مستقلة.")}</p></div>
      <span className="bp-dev">{tr("بيئة تطوير")}</span>
    </header>
    <div className="bp-warning">{tr("بيانات تجريبية فقط. الأرصدة المعروضة تخص الفواتير ذات القيود المرحلة ومدفوعاتها المرحلة فقط؛ المسودات لا تخفض الرصيد.")}</div>
    {error && <div className="bp-error" role="alert">{error}</div>}
    {notice && <div className="bp-notice" role="status">{notice}</div>}
    {loading ? <p>{tr("جارٍ تحميل المؤسسات...")}</p> : <>
      <section className="bp-panel bp-selectors">
        <label>{tr("المؤسسة")}<select value={organizationId} onChange={e => setOrganizationId(e.target.value)}>{organizations.map(o => <option key={o.organization_id} value={o.organization_id}>{o.organizations?.name || o.organization_id}</option>)}</select></label>
        <label>{tr("الشركة")}<select value={companyId} onChange={e => setCompanyId(e.target.value)}>{companies.map(c => <option key={c.id} value={c.id}>{c.legal_name} · {c.base_currency}</option>)}</select></label>
      </section>
      <section className="bp-panel">
        <h2>{tr("تصنيف حسابات الصندوق والبنوك")}</h2>
        <p>{tr("يجب تحديد حسابات النقدية والبنوك صراحةً؛ لا يكفي أن يكون الحساب من نوع الأصول.")}</p>
        {!accounts.length ? <p className="bp-empty">{tr("لا توجد حسابات أصول نشطة.")}</p> : <div className="bp-table-wrap"><table className="bp-table"><thead><tr><th>{tr("كود الحساب")}</th><th>{tr("الحساب")}</th><th>{tr("التصنيف الحالي")}</th><th>{tr("الإجراء")}</th></tr></thead><tbody>{accounts.map(a => <tr key={a.id}><td>{a.code}</td><td>{a.name}</td><td>{a.is_cash_bank ? tr("صندوق / بنك") : tr("أصل آخر")}</td><td><button type="button" className="bp-submit" disabled={saving} onClick={() => void toggleCashBank(a)}>{a.is_cash_bank ? tr("إلغاء التصنيف") : tr("تعيين كصندوق / بنك")}</button></td></tr>)}</tbody></table></div>}
      </section>
      <section className="bp-panel">
        <div className="bp-list-head"><div><h2>{tr("نوع الحركة")}</h2><p>{tr("اختر التحصيل أو السداد")}</p></div><select value={filter} onChange={e => changeFilter(e.target.value as typeof filter)}><option value="customer_receipt">{tr("إيصال تحصيل عميل")}</option><option value="supplier_payment">{tr("مدفوعات مورد")}</option></select></div>
        <form className="bp-form" onSubmit={submit}>
          <label>{tr("العميل / المورد")}<select required value={partnerId} onChange={e => { setPartnerId(e.target.value); setAllocations([{ invoice_id: "", amount: "" }]); }}><option value="">{tr("اختر الطرف التجاري")}</option>{partners.map(p => <option key={p.id} value={p.id}>{p.partner_code} · {p.legal_name} ({p.currency})</option>)}</select></label>
          <label>{tr("حساب الصندوق / البنك")}<select required value={cashAccountId} onChange={e => setCashAccountId(e.target.value)}><option value="">{tr("اختر حسابًا نقديًا أو بنكيًا")}</option>{accounts.filter(a => a.is_cash_bank).map(a => <option key={a.id} value={a.id}>{a.code} · {a.name}</option>)}</select></label>
          <label>{tr("رقم الحركة")}<input required maxLength={80} value={paymentNumber} onChange={e => setPaymentNumber(e.target.value)} /></label>
          <label>{tr("تاريخ الحركة")}<input required type="date" value={paymentDate} onChange={e => setPaymentDate(e.target.value)} /></label>
          <label>{tr("إجمالي المبلغ")}<input required type="number" min="0.0001" step="0.0001" value={amount} onChange={e => setAmount(e.target.value)} /></label>
          <label>{tr("المرجع")}<input maxLength={120} value={reference} onChange={e => setReference(e.target.value)} /></label>
          <div className="bp-wide">
            <div className="bp-list-head"><div><h3>{tr("توزيع المبلغ على الفواتير")}</h3><p>{tr("المتاح فقط الفواتير ذات القيود المرحلة وبنفس العميل والعملة.")}</p></div><button type="button" className="bp-submit" disabled={allocations.length >= 100} onClick={() => setAllocations([...allocations, { invoice_id: "", amount: "" }])}>{tr("إضافة فاتورة")}</button></div>
            {allocations.map((allocation, index) => <div className="bp-form" key={index}>
              <label>{tr("الفاتورة")}<select required value={allocation.invoice_id} onChange={e => setAllocations(allocations.map((a, i) => i === index ? { ...a, invoice_id: e.target.value } : a))}><option value="">{tr("اختر فاتورة مفتوحة")}</option>{eligibleInvoices.filter(b => b.invoice_id === allocation.invoice_id || !allocations.some((other, i) => i !== index && other.invoice_id === b.invoice_id)).map(b => <option key={b.invoice_id} value={b.invoice_id}>{b.document_number}{tr(" · متاح للتوزيع ")}{money(b.available_to_allocate,b.currency)}</option>)}</select></label>
              <label>{tr("المبلغ المخصص")}<input required type="number" min="0.0001" max={balances.find(b => b.invoice_id === allocation.invoice_id)?.available_to_allocate || undefined} step="0.0001" value={allocation.amount} onChange={e => setAllocations(allocations.map((a, i) => i === index ? { ...a, amount: e.target.value } : a))} /></label>
              <button type="button" className="bp-remove" disabled={allocations.length === 1} onClick={() => setAllocations(allocations.filter((_, i) => i !== index))}>{tr("حذف التوزيع")}</button>
            </div>)}
            <p>{tr("إجمالي التوزيع: ")}{allocated.toFixed(4)}{tr(" · غير المخصص: ")}{Math.max(0, Number(amount || 0) - allocated).toFixed(4)}</p><p className="bp-hint">{tr("يجب توزيع كامل قيمة الحركة على الفواتير قبل الحفظ والاعتماد. لا يمكن ترحيل المبالغ غير المخصصة حاليًا.")}</p>
          </div>
          <label className="bp-wide">{tr("ملاحظات")}<textarea maxLength={2000} rows={2} value={notes} onChange={e => setNotes(e.target.value)} /></label>
          <button className="bp-submit" disabled={saving || !companyId || !partnerId || !cashAccountId || !paymentNumber || !amount || allocatedUnits <= 0 || allocatedUnits !== amountUnits}>{saving ? tr("جارٍ الحفظ...") : tr("حفظ مسودة الحركة")}</button>
        </form>
      </section>
      <section className="bp-panel">
        <div className="bp-list-head"><h2>{tr("أرصدة الفواتير المفتوحة")}</h2><button type="button" className="bp-submit" disabled={!balances.length} onClick={() => downloadCsv("open-invoice-balances.csv", [tr("رقم الفاتورة"), tr("معرف الطرف"), tr("النوع"), tr("التاريخ"), tr("الاستحقاق"), tr("العملة"), tr("الإجمالي"), tr("المسدد"), tr("المتبقي"), tr("محجوز"), tr("متاح للتوزيع"), tr("أيام التأخير")], balances.map(b => [b.document_number, b.partner_id, b.document_type, b.document_date, b.due_date || "", b.currency, b.total_amount, b.settled_amount, b.outstanding_amount, b.reserved_amount, b.available_to_allocate, b.days_past_due]))}>{tr("تصدير CSV")}</button></div>
        {!eligibleInvoices.length ? <p className="bp-empty">{tr("اختر عميلًا أو موردًا لعرض فواتيره المفتوحة.")}</p> : <div className="bp-table-wrap"><table className="bp-table"><thead><tr><th>{tr("رقم الفاتورة")}</th><th>{tr("التاريخ")}</th><th>{tr("الاستحقاق")}</th><th>{tr("الإجمالي")}</th><th>{tr("المسدد")}</th><th>{tr("المتبقي محاسبيًا")}</th><th>{tr("محجوز بمسودات")}</th><th>{tr("متاح للتوزيع")}</th><th>{tr("تأخير بالأيام")}</th></tr></thead><tbody>{eligibleInvoices.map(b => <tr key={b.invoice_id}><td>{b.document_number}</td><td>{b.document_date}</td><td>{b.due_date || "—"}</td><td>{money(b.total_amount,b.currency)}</td><td>{money(b.settled_amount,b.currency)}</td><td>{money(b.outstanding_amount,b.currency)}</td><td>{money(b.reserved_amount,b.currency)}</td><td>{money(b.available_to_allocate,b.currency)}</td><td>{b.days_past_due}</td></tr>)}</tbody></table></div>}
      </section>
      <section className="bp-panel">
        <div className="bp-list-head"><div><h2>{tr("تقرير أعمار الديون")}</h2><p>{tr("الأرصدة المفتوحة موزعة حسب مدة التأخير، مع فصل العملة ونوع المستند.")}</p></div><button type="button" className="bp-submit" disabled={!aging.length} onClick={() => downloadCsv("invoice-aging.csv", [tr("معرف الطرف"), tr("نوع المستند"), tr("العملة"), tr("عدد الفواتير"), tr("غير مستحق"), tr("1-30 يوم"), tr("31-60 يوم"), tr("61-90 يوم"), tr("أكثر من 90 يوم"), tr("إجمالي المستحق")], aging.map(a => [a.partner_id, a.document_type, a.currency, a.invoice_count, a.current_amount, a.overdue_1_30, a.overdue_31_60, a.overdue_61_90, a.overdue_over_90, a.total_outstanding]))}>{tr("تصدير CSV")}</button></div>
        {!partnerId || !aging.some(a => a.partner_id === partnerId && a.document_type === (filter === "customer_receipt" ? "sales_invoice" : "purchase_bill")) ? <p className="bp-empty">{tr("اختر عميلًا أو موردًا لعرض شرائح أعمار الديون.")}</p> : <div className="bp-table-wrap"><table className="bp-table"><thead><tr><th>{tr("العملة")}</th><th>{tr("غير مستحق")}</th><th>{tr("1–30 يوم")}</th><th>{tr("31–60 يوم")}</th><th>{tr("61–90 يوم")}</th><th>{tr("أكثر من 90 يوم")}</th><th>{tr("الإجمالي")}</th><th>{tr("عدد الفواتير")}</th></tr></thead><tbody>{aging.filter(a => a.partner_id === partnerId && a.document_type === (filter === "customer_receipt" ? "sales_invoice" : "purchase_bill")).map(a => <tr key={a.currency}><td>{a.currency}</td><td>{money(a.current_amount,a.currency)}</td><td>{money(a.overdue_1_30,a.currency)}</td><td>{money(a.overdue_31_60,a.currency)}</td><td>{money(a.overdue_61_90,a.currency)}</td><td>{money(a.overdue_over_90,a.currency)}</td><td>{money(a.total_outstanding,a.currency)}</td><td>{a.invoice_count}</td></tr>)}</tbody></table></div>}
      </section>
      <section className="bp-panel">
        <h2>{tr("إعدادات عكس قيد حركة مرحلة")}</h2>
        <p>{tr("عكس الحركة يتم بقيد مستقل يحتاج اعتمادًا وترحيلًا منفصلين، ولا تُحرر مخصصات الفاتورة قبل ترحيل قيد العكس.")}</p>
        <div className="bp-form">
          <label>{tr("فترة عكس القيد")}<select value={reversalPeriodId} onChange={e => setReversalPeriodId(e.target.value)}><option value="">{tr("اختر فترة مفتوحة")}</option>{periods.filter(p => p.status === "open").map(p => <option key={p.id} value={p.id}>{p.name} ({p.starts_on} – {p.ends_on})</option>)}</select></label>
          <label>{tr("تاريخ العكس")}<input type="date" value={reversalDate} onChange={e => setReversalDate(e.target.value)} /></label>
        </div>
      </section>
      <section className="bp-panel">
        <div className="bp-list-head"><h2>{tr("سجل التحصيلات والمدفوعات")}</h2><button type="button" className="bp-submit" disabled={!payments.length} onClick={() => downloadCsv("commercial-payments.csv", [tr("رقم الحركة"), tr("النوع"), tr("معرف الطرف"), tr("التاريخ"), tr("العملة"), tr("المبلغ"), tr("الحالة"), tr("معرف القيد")], payments.map(p => [p.payment_number, p.payment_type, p.partner_id, p.payment_date, p.currency, p.amount, p.status === "reversed" ? tr("معكوس") : pendingReversals.some(r => r.payment_id === p.id) ? tr("عكس قيد قيد المراجعة") : p.status, p.journal_entry_id || ""]))}>{tr("تصدير CSV")}</button></div>
        {!payments.length ? <p className="bp-empty">{tr("لا توجد حركات مسجلة.")}</p> : <div className="bp-table-wrap"><table className="bp-table"><thead><tr><th>{tr("رقم الحركة")}</th><th>{tr("النوع")}</th><th>{tr("التاريخ")}</th><th>{tr("المبلغ")}</th><th>{tr("الحالة")}</th><th>{tr("الإجراءات")}</th></tr></thead><tbody>{payments.map(p => <tr key={p.id}><td>{p.payment_number}</td><td>{p.payment_type === "customer_receipt" ? tr("تحصيل عميل") : tr("سداد مورد")}</td><td>{p.payment_date}</td><td>{money(p.amount,p.currency)}</td><td>{p.status === "reversed" ? tr("قيد معكوس") : pendingReversals.some(r => r.payment_id === p.id) ? tr("مسودة عكس قيد") : p.status === "draft" ? tr("مسودة") : p.status === "approved" ? tr("معتمدة") : p.status === "journal_draft_created" ? tr("قيد منشأ") : tr("ملغاة")}</td><td>{p.status === "reversed" ? <small>{tr("القيد عُكس؛ تم تحرير تخصيص الفاتورة.")}</small> : pendingReversals.find(r => r.payment_id === p.id) ? <div className="bp-actions"><small>{tr("قيد العكس: ")}{pendingReversals.find(r => r.payment_id === p.id)?.reversal_journal_entry_id} · {pendingReversals.find(r => r.payment_id === p.id)?.journal_status === "posted" ? tr("مرحّل") : tr("بانتظار الاعتماد والترحيل")}</small><button type="button" className="bp-remove" disabled={saving} onClick={() => void action(p,"cancel-reversal")}>{tr("إلغاء طلب العكس")}</button></div> : p.status === "journal_draft_created" ? <button type="button" className="bp-remove" disabled={saving || !reversalPeriodId || !reversalDateInPeriod} onClick={() => void action(p,"reverse")}>{tr("عكس القيد")}</button> : p.status === "draft" ? <div className="bp-actions"><button type="button" className="bp-submit" disabled={saving} onClick={() => void action(p,"approve")}>{tr("اعتماد")}</button><button type="button" className="bp-remove" disabled={saving} onClick={() => void action(p,"void")}>{tr("إلغاء")}</button></div> : p.status === "approved" ? <button type="button" className="bp-submit" disabled={saving} onClick={() => void action(p,"journal-draft")}>{tr("إنشاء مسودة القيد")}</button> : p.journal_entry_id ? <small>{tr("القيد: ")}{p.journal_entry_id}</small> : "—"}</td></tr>)}</tbody></table></div>}
      </section>
    </>}
  </main>;
}
