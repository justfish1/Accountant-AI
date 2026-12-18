"use client";

import { useCallback, useEffect, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string };
type Period = { id: string; name: string; starts_on: string; ends_on: string; status: string };
type Account = { id: string; code: string; name: string; account_type: string; is_active: boolean };
type Asset = { id: string; asset_number: string; name: string; acquisition_date: string; in_service_date: string; acquisition_cost: string; salvage_value: string; useful_life_months: number; accumulated_depreciation: string; depreciation_expense_account_id: string; accumulated_depreciation_account_id: string; status: string };
type RunLine = { id: string; asset_id: string; depreciation_amount: string; closing_accumulated_depreciation: string };
type Run = { id: string; period_id: string; run_number: string; depreciation_date: string; status: string; journal_entry_id: string | null; fixed_asset_depreciation_run_lines: RunLine[] };
const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";
const money = (v: string) => new Intl.NumberFormat("ar-EG", { style: "decimal", maximumFractionDigits: 2 }).format(Number(v || 0));

export default function FixedAssetsPage() {
  const [organizations,setOrganizations]=useState<Organization[]>([]);
  const [companies,setCompanies]=useState<Company[]>([]);
  const [periods,setPeriods]=useState<Period[]>([]);
  const [accounts,setAccounts]=useState<Account[]>([]);
  const [assets,setAssets]=useState<Asset[]>([]);
  const [runs,setRuns]=useState<Run[]>([]);
  const [organizationId,setOrganizationId]=useState("");
  const [companyId,setCompanyId]=useState("");
  const [token,setToken]=useState("");
  const [assetNumber,setAssetNumber]=useState("");
  const [assetName,setAssetName]=useState("");
  const [acquisitionDate,setAcquisitionDate]=useState(new Date().toISOString().slice(0,10));
  const [serviceDate,setServiceDate]=useState(new Date().toISOString().slice(0,10));
  const [cost,setCost]=useState("");
  const [salvage,setSalvage]=useState("0");
  const [life,setLife]=useState("60");
  const [expenseAccountId,setExpenseAccountId]=useState("");
  const [accumulatedAccountId,setAccumulatedAccountId]=useState("");
  const [periodId,setPeriodId]=useState("");
  const [runNumber,setRunNumber]=useState("");
  const [depreciationDate,setDepreciationDate]=useState(new Date().toISOString().slice(0,10));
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
    const [a,r,p,ac]=await Promise.all([
      request("/v1/companies/"+companyId+"/fixed-assets"),
      request("/v1/companies/"+companyId+"/fixed-asset-depreciation-runs"),
      request("/v1/companies/"+companyId+"/accounting-periods"),
      request("/v1/companies/"+companyId+"/accounts")
    ]);
    setAssets(a.fixed_assets||[]);setRuns(r.fixed_asset_depreciation_runs||[]);
    const acs:Account[]=ac.accounts||[];setAccounts(acs);
    if(!expenseAccountId)setExpenseAccountId(acs.find(x=>x.account_type==="expense"&&x.is_active)?.id||"");
    if(!accumulatedAccountId)setAccumulatedAccountId(acs.find(x=>x.account_type==="asset"&&x.is_active)?.id||"");
    const ps:Period[]=p.accounting_periods||p.periods||[];setPeriods(ps);
    if(!periodId)setPeriodId(ps.find(x=>x.status==="open")?.id||"");
  },[companyId,token,request,periodId,expenseAccountId,accumulatedAccountId]);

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

  useEffect(()=>{setPeriodId("");setAccounts([]);setExpenseAccountId("");setAccumulatedAccountId("");},[companyId]);
  useEffect(()=>{if(companyId&&token)void load().catch(e=>setError(e instanceof Error?e.message:"تعذر تحميل سجل الأصول"));},[companyId,token,load]);

  async function action(fn:()=>Promise<void>,message:string){
    setSaving(true);setError("");setNotice("");
    try{await fn();await load();setNotice(message);}
    catch(e){setError(e instanceof Error?e.message:"تعذر تنفيذ العملية");}
    finally{setSaving(false);}
  }

  async function createAsset(e:FormEvent){
    e.preventDefault();
    await action(async()=>{
      await request("/v1/organizations/"+organizationId+"/companies/"+companyId+"/fixed-assets",{method:"POST",body:JSON.stringify({
        asset_number:assetNumber,name:assetName,acquisition_date:acquisitionDate,in_service_date:serviceDate,
        acquisition_cost:cost,salvage_value:salvage,useful_life_months:Number(life),
        depreciation_expense_account_id:expenseAccountId,accumulated_depreciation_account_id:accumulatedAccountId
      })});
      setAssetNumber("");setAssetName("");setCost("");setSalvage("0");
    },"تم حفظ الأصل كمسودة. يلزم اعتماد مستخدم آخر.");
  }

  async function createRun(e:FormEvent){
    e.preventDefault();
    await action(async()=>{
      await request("/v1/organizations/"+organizationId+"/companies/"+companyId+"/fixed-asset-depreciation-runs",{method:"POST",body:JSON.stringify({
        period_id:periodId,run_number:runNumber,depreciation_date:depreciationDate
      })});
      setRunNumber("");
    },"تم إعداد مسودة الإهلاك. لم تتغير الأرصدة حتى الاعتماد والترحيل.");
  }

  async function createJournal(runId:string){
    await action(async()=>{
      await request("/v1/companies/"+companyId+"/fixed-asset-depreciation-runs/"+runId+"/journal",{method:"POST"});
    },"تم إنشاء مسودة قيد الإهلاك. يجب اعتماد القيد وترحيله من دفتر الأستاذ قبل ترحيل دفعة الإهلاك.");
  }

  async function transition(id:string,kind:"approve"|"post",isRun:boolean){
    await action(async()=>{
      const base=isRun?"/v1/companies/"+companyId+"/fixed-asset-depreciation-runs/":"/v1/companies/"+companyId+"/fixed-assets/";
      await request(base+id+"/"+kind,{method:"POST"});
    },kind==="approve"?"تم الاعتماد بواسطة مستخدم منفصل.":"تم ترحيل دفعة الإهلاك بعد ترحيل قيد الأستاذ العام المرتبط.");
  }

  if(loading)return <main className="page-container" dir="rtl"><p>جارٍ تحميل الأصول الثابتة...</p></main>;
  return <main className="page-container" dir="rtl">
    <header className="page-header"><div><p className="eyebrow">ACCOUNTANT AI / الأصول</p><h1>الأصول الثابتة والإهلاك</h1><p>سجل الأصول والإهلاك بطريقة القسط الثابت مع اعتماد وترحيل منفصلين.</p></div><a className="button button-secondary" href="/dashboard">العودة للوحة التحكم</a></header>
    {error&&<div className="alert alert-error" role="alert">{error}</div>}{notice&&<div className="alert alert-success" role="status">{notice}</div>}
    <section className="panel"><h2>مساحة العمل</h2><div className="form-grid">
      <label>المؤسسة<select value={organizationId} onChange={e=>setOrganizationId(e.target.value)}>{organizations.map(o=><option key={o.organization_id} value={o.organization_id}>{o.organizations?.name||o.organization_id}</option>)}</select></label>
      <label>الشركة<select value={companyId} onChange={e=>setCompanyId(e.target.value)}>{companies.map(c=><option key={c.id} value={c.id}>{c.legal_name}</option>)}</select></label>
    </div></section>
    <section className="panel"><h2>تسجيل أصل جديد</h2><form onSubmit={createAsset} className="form-grid">
      <label>رقم الأصل<input required maxLength={80} value={assetNumber} onChange={e=>setAssetNumber(e.target.value)}/></label>
      <label>اسم الأصل<input required maxLength={200} value={assetName} onChange={e=>setAssetName(e.target.value)}/></label>
      <label>تاريخ الاقتناء<input required type="date" value={acquisitionDate} onChange={e=>setAcquisitionDate(e.target.value)}/></label>
      <label>تاريخ بدء الاستخدام<input required type="date" value={serviceDate} onChange={e=>setServiceDate(e.target.value)}/></label>
      <label>تكلفة الاقتناء<input required type="number" min="0.0001" step="0.0001" value={cost} onChange={e=>setCost(e.target.value)}/></label>
      <label>القيمة التخريدية<input required type="number" min="0" step="0.0001" value={salvage} onChange={e=>setSalvage(e.target.value)}/></label>
      <label>مصروف الإهلاك<select required value={expenseAccountId} onChange={e=>setExpenseAccountId(e.target.value)}><option value="">اختر حساب المصروف</option>{accounts.filter(a=>a.account_type==="expense"&&a.is_active).map(a=><option key={a.id} value={a.id}>{a.code} - {a.name}</option>)}</select></label>
      <label>مجمع الإهلاك (حساب أصل)<select required value={accumulatedAccountId} onChange={e=>setAccumulatedAccountId(e.target.value)}><option value="">اختر حساب مجمع الإهلاك</option>{accounts.filter(a=>a.account_type==="asset"&&a.is_active).map(a=><option key={a.id} value={a.id}>{a.code} - {a.name}</option>)}</select></label>
      <label>العمر الإنتاجي بالشهور<input required type="number" min="1" max="600" value={life} onChange={e=>setLife(e.target.value)}/></label>
      <button disabled={saving||!companyId||!expenseAccountId||!accumulatedAccountId}>حفظ كمسودة</button>
    </form><p className="muted">المستخدم الذي أنشأ الأصل لا يمكنه اعتماده. لا تُنشأ قيود دفتر أستاذ أو إهلاك ضريبي تلقائياً في هذه المرحلة.</p></section>
    <section className="panel"><h2>إنشاء مسودة إهلاك</h2><form onSubmit={createRun} className="form-grid">
      <label>الفترة المحاسبية المفتوحة<select required value={periodId} onChange={e=>setPeriodId(e.target.value)}><option value="">اختر الفترة</option>{periods.filter(p=>p.status==="open").map(p=><option key={p.id} value={p.id}>{p.name} ({p.starts_on} – {p.ends_on})</option>)}</select></label>
      <label>رقم مستند الإهلاك<input required maxLength={80} value={runNumber} onChange={e=>setRunNumber(e.target.value)}/></label>
      <label>تاريخ الإهلاك<input required type="date" value={depreciationDate} onChange={e=>setDepreciationDate(e.target.value)}/></label>
      <button disabled={saving||!companyId||!periodId}>احتساب مسودة الإهلاك</button>
    </form><p className="muted">الاحتساب يستخدم القسط الثابت الشهري وفق العمر الإنتاجي والقيمة التخريدية. بعد اعتماد الدفعة أنشئ قيد الأستاذ، ثم اعتمده ورحّله من مساحة القيود اليومية، وبعدها رحّل دفعة الإهلاك لتحديث مجمع الإهلاك.</p></section>
    <section className="panel"><h2>سجل الأصول</h2><div className="table-wrap"><table><thead><tr><th>رقم الأصل</th><th>الوصف</th><th>التكلفة</th><th>مجمع الإهلاك</th><th>الحالة</th><th>الإجراء</th></tr></thead><tbody>
      {assets.map(a=><tr key={a.id}><td>{a.asset_number}</td><td>{a.name}<small>العمر: {a.useful_life_months} شهر</small></td><td>{money(a.acquisition_cost)}</td><td>{money(a.accumulated_depreciation)}</td><td>{a.status==="draft"?"مسودة":a.status==="active"?"نشط":"مستبعد"}</td><td>{a.status==="draft"&&<button disabled={saving} onClick={()=>void transition(a.id,"approve",false)}>اعتماد</button>}</td></tr>)}
      {!assets.length&&<tr><td colSpan={6}>لا توجد أصول مسجلة.</td></tr>}
    </tbody></table></div></section>
    <section className="panel"><h2>سجل دفعات الإهلاك</h2><div className="table-wrap"><table><thead><tr><th>المستند</th><th>التاريخ</th><th>عدد الأصول</th><th>إجمالي الإهلاك</th><th>الحالة</th><th>الإجراء</th></tr></thead><tbody>
      {runs.map(r=>{const total=(r.fixed_asset_depreciation_run_lines||[]).reduce((sum,l)=>sum+Number(l.depreciation_amount),0);return <tr key={r.id}><td>{r.run_number}</td><td>{r.depreciation_date}</td><td>{r.fixed_asset_depreciation_run_lines?.length||0}</td><td>{money(String(total))}</td><td>{r.status==="draft"?"مسودة":r.status==="approved"?"معتمدة": "مُرحّلة"}{r.journal_entry_id&&<small>قيد الأستاذ: {r.journal_entry_id}</small>}</td><td>{r.status==="draft"&&<button disabled={saving} onClick={()=>void transition(r.id,"approve",true)}>اعتماد</button>}{r.status==="approved"&&!r.journal_entry_id&&<button disabled={saving} onClick={()=>void createJournal(r.id)}>إنشاء قيد الأستاذ</button>}{r.status==="approved"&&r.journal_entry_id&&<button disabled={saving} onClick={()=>void transition(r.id,"post",true)}>ترحيل دفعة الإهلاك</button>}</td></tr>})}
      {!runs.length&&<tr><td colSpan={6}>لا توجد دفعات إهلاك.</td></tr>}
    </tbody></table></div></section>
  </main>;
}
