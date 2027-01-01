"use client";

import { useCallback, useEffect, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string };
type Account = { id: string; code: string; name: string; is_active: boolean };
type Template = { id: string; name: string; description: string; frequency: "monthly" | "quarterly" | "yearly"; next_run_date: string; end_date: string | null; runs_count: number; is_active: boolean };
const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";
const FREQUENCY = { monthly: "شهري", quarterly: "ربع سنوي", yearly: "سنوي" };

export default function RecurringJournalsPage() {
  const [organizations,setOrganizations]=useState<Organization[]>([]);
  const [companies,setCompanies]=useState<Company[]>([]);
  const [accounts,setAccounts]=useState<Account[]>([]);
  const [templates,setTemplates]=useState<Template[]>([]);
  const [organizationId,setOrganizationId]=useState("");
  const [companyId,setCompanyId]=useState("");
  const [token,setToken]=useState("");
  const [name,setName]=useState("");
  const [description,setDescription]=useState("");
  const [frequency,setFrequency]=useState("monthly");
  const [startDate,setStartDate]=useState(new Date().toISOString().slice(0,10));
  const [endDate,setEndDate]=useState("");
  const [debitAccountId,setDebitAccountId]=useState("");
  const [creditAccountId,setCreditAccountId]=useState("");
  const [amount,setAmount]=useState("");
  const [loading,setLoading]=useState(true);
  const [saving,setSaving]=useState(false);
  const [error,setError]=useState("");
  const [notice,setNotice]=useState("");

  const request=useCallback(async(path:string,init:RequestInit={})=>{
    const response=await fetch(API+path,{...init,headers:{Authorization:"Bearer "+token,"Content-Type":"application/json",...(init.headers||{})},cache:"no-store"});
    const body=await response.json().catch(()=>({}));
    if(!response.ok) throw new Error(typeof body.detail==="string"?body.detail:"تعذر تنفيذ الطلب");
    return body;
  },[token]);

  const load=useCallback(async()=>{
    if(!companyId||!token)return;
    const [t,a]=await Promise.all([
      request("/v1/companies/"+companyId+"/recurring-journals"),
      request("/v1/companies/"+companyId+"/accounts")
    ]);
    setTemplates(t.recurring_journals||[]);setAccounts(a.accounts||[]);
  },[companyId,token,request]);

  useEffect(()=>{
    let active=true;
    async function init(){
      try{
        const {data}=await createClient().auth.getSession();
        if(!data.session){window.location.href="/login";return;}
        if(!active)return;
        setToken(data.session.access_token);
        const response=await fetch(API+"/v1/organizations",{headers:{Authorization:"Bearer "+data.session.access_token}});
        const body=await response.json();if(!response.ok)throw new Error("تعذر تحميل المؤسسات");
        const orgs:Organization[]=body.organizations||[];setOrganizations(orgs);
        if(orgs[0])setOrganizationId(orgs[0].organization_id);
      }catch(e){if(active)setError(e instanceof Error?e.message:"تعذر التهيئة");}
      finally{if(active)setLoading(false);}
    }
    void init();return()=>{active=false;};
  },[]);

  useEffect(()=>{
    if(!organizationId||!token)return;
    let active=true;
    void request("/v1/organizations/"+organizationId+"/companies").then(result=>{
      if(!active)return;const rows:Company[]=result.companies||[];setCompanies(rows);setCompanyId(rows[0]?.id||"");
    }).catch(e=>{if(active)setError(e instanceof Error?e.message:"تعذر تحميل الشركات");});
    return()=>{active=false;};
  },[organizationId,token,request]);

  useEffect(()=>{setDebitAccountId("");setCreditAccountId("");setTemplates([]);setAccounts([]);},[companyId]);
  useEffect(()=>{if(companyId&&token)void load().catch(e=>setError(e instanceof Error?e.message:"تعذر تحميل القيود المتكررة"));},[companyId,token,load]);

  async function action(fn:()=>Promise<void>,message:string){
    setSaving(true);setError("");setNotice("");
    try{await fn();await load();setNotice(message);}
    catch(e){setError(e instanceof Error?e.message:"تعذر تنفيذ العملية");}
    finally{setSaving(false);}
  }

  async function createTemplate(e:FormEvent){
    e.preventDefault();
    await action(async()=>{
      await request("/v1/organizations/"+organizationId+"/companies/"+companyId+"/recurring-journals",{method:"POST",body:JSON.stringify({
        name,description,frequency,start_date:startDate,end_date:endDate||null,
        lines:[{account_id:debitAccountId,debit:amount},{account_id:creditAccountId,credit:amount}]
      })});
      setName("");setDescription("");setAmount("");
    },"تم حفظ قالب القيد المتكرر.");
  }

  const post=(id:string,kind:string,payload?:unknown)=>request("/v1/companies/"+companyId+"/recurring-journals/"+id+"/"+kind,{method:"POST",body:payload?JSON.stringify(payload):undefined});
  const today=new Date().toISOString().slice(0,10);
  const options=accounts.filter(a=>a.is_active).map(a=><option key={a.id} value={a.id}>{a.code} - {a.name}</option>);

  if(loading)return <main className="page-container" dir="rtl"><p>جارٍ تحميل القيود المتكررة...</p></main>;
  return <main className="page-container" dir="rtl">
    <header className="page-header"><div><p className="eyebrow">ACCOUNTANT AI / المحاسبة</p><h1>القيود المتكررة</h1><p>قوالب للإيجار والاشتراكات وغيرها. كل توليد ينشئ مسودة قيد فقط، ثم تمر بالاعتماد والترحيل.</p></div><a className="button button-secondary" href="/dashboard">العودة للوحة التحكم</a></header>
    {error&&<div className="alert alert-error" role="alert">{error}</div>}{notice&&<div className="alert alert-success" role="status">{notice}</div>}
    <section className="panel"><h2>مساحة العمل</h2><div className="form-grid">
      <label>المؤسسة<select value={organizationId} onChange={e=>setOrganizationId(e.target.value)}>{organizations.map(o=><option key={o.organization_id} value={o.organization_id}>{o.organizations?.name||o.organization_id}</option>)}</select></label>
      <label>الشركة<select value={companyId} onChange={e=>setCompanyId(e.target.value)}>{companies.map(c=><option key={c.id} value={c.id}>{c.legal_name}</option>)}</select></label>
    </div></section>
    <section className="panel"><h2>قالب جديد</h2><form onSubmit={createTemplate} className="form-grid">
      <label>اسم القالب<input required maxLength={120} value={name} onChange={e=>setName(e.target.value)}/></label>
      <label>بيان القيد<input required maxLength={500} value={description} onChange={e=>setDescription(e.target.value)}/></label>
      <label>التكرار<select value={frequency} onChange={e=>setFrequency(e.target.value)}><option value="monthly">شهري</option><option value="quarterly">ربع سنوي</option><option value="yearly">سنوي</option></select></label>
      <label>تاريخ أول قيد<input required type="date" value={startDate} onChange={e=>setStartDate(e.target.value)}/></label>
      <label>تاريخ الانتهاء (اختياري)<input type="date" min={startDate} value={endDate} onChange={e=>setEndDate(e.target.value)}/></label>
      <label>الحساب المدين<select required value={debitAccountId} onChange={e=>setDebitAccountId(e.target.value)}><option value="">اختر الحساب</option>{options}</select></label>
      <label>الحساب الدائن<select required value={creditAccountId} onChange={e=>setCreditAccountId(e.target.value)}><option value="">اختر الحساب</option>{options}</select></label>
      <label>المبلغ<input required type="number" min="0.0001" step="0.0001" value={amount} onChange={e=>setAmount(e.target.value)}/></label>
      <button disabled={saving||!companyId||!debitAccountId||!creditAccountId}>حفظ القالب</button>
    </form></section>
    <section className="panel"><h2>القوالب</h2><div className="table-wrap"><table><thead><tr><th>القالب</th><th>التكرار</th><th>القيد القادم</th><th>عدد المرات</th><th>الحالة</th><th>الإجراء</th></tr></thead><tbody>
      {templates.map(t=>{const ended=!!t.end_date&&t.next_run_date>t.end_date;return <tr key={t.id}><td>{t.name}<small>{t.description}</small></td><td>{FREQUENCY[t.frequency]}</td><td>{ended?"—":t.next_run_date}</td><td>{t.runs_count}</td><td>{ended?"منتهي":t.is_active?"نشط":"موقوف"}</td><td>
        <button disabled={saving||!t.is_active||ended||t.next_run_date>today} onClick={()=>void action(async()=>{await post(t.id,"generate");},"تم إنشاء مسودة القيد. راجعها من القيود اليومية.")}>إنشاء القيد المستحق</button>
        <button disabled={saving} onClick={()=>void action(async()=>{await post(t.id,"status",{is_active:!t.is_active});},t.is_active?"تم إيقاف القالب.":"تم تفعيل القالب.")}>{t.is_active?"إيقاف":"تفعيل"}</button>
      </td></tr>})}
      {!templates.length&&<tr><td colSpan={6}>لا توجد قوالب بعد.</td></tr>}
    </tbody></table></div></section>
  </main>;
}
