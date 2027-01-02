"use client";

import { tr } from "@/lib/i18n";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string };
type Invoice = { id: string; document_number: string; document_date: string; status: string };
type Item = { id: string; sku: string; name: string; is_active: boolean };
type Warehouse = { id: string; code: string; name: string; is_active: boolean };
const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";

export default function SalesStockIssuePage() {
  const [organizations,setOrganizations]=useState<Organization[]>([]);
  const [companies,setCompanies]=useState<Company[]>([]);
  const [invoices,setInvoices]=useState<Invoice[]>([]);
  const [items,setItems]=useState<Item[]>([]);
  const [warehouses,setWarehouses]=useState<Warehouse[]>([]);
  const [organizationId,setOrganizationId]=useState("");
  const [companyId,setCompanyId]=useState("");
  const [token,setToken]=useState("");
  const [invoiceId,setInvoiceId]=useState("");
  const [warehouseId,setWarehouseId]=useState("");
  const [itemId,setItemId]=useState("");
  const [quantity,setQuantity]=useState("");
  const [issueNumber,setIssueNumber]=useState("");
  const [issueDate,setIssueDate]=useState(new Date().toISOString().slice(0,10));
  const [loading,setLoading]=useState(true);
  const [saving,setSaving]=useState(false);
  const [error,setError]=useState("");
  const [notice,setNotice]=useState("");

  const request=useCallback(async(path:string,init:RequestInit={})=>{
    const response=await fetch(API+path,{...init,headers:{Authorization:"Bearer "+token,"Content-Type":"application/json",...(init.headers||{})},cache:"no-store"});
    const body=await response.json().catch(()=>({}));
    if(!response.ok) throw new Error(typeof body.detail==="string"?body.detail:tr("تعذر تنفيذ الطلب"));
    return body;
  },[token]);

  useEffect(()=>{
    let active=true;
    async function init(){
      try{
        const {data}=await createClient().auth.getSession();
        if(!data.session){window.location.href="/login";return;}
        if(!active)return;
        setToken(data.session.access_token);
        const response=await fetch(API+"/v1/organizations",{headers:{Authorization:"Bearer "+data.session.access_token}});
        const body=await response.json();if(!response.ok)throw new Error(tr("تعذر تحميل المؤسسات"));
        const orgs:Organization[]=body.organizations||[];setOrganizations(orgs);
        if(orgs[0])setOrganizationId(orgs[0].organization_id);
      }catch(e){if(active)setError(e instanceof Error?e.message:tr("تعذر التهيئة"));}
      finally{if(active)setLoading(false);}
    }
    void init();return()=>{active=false;};
  },[]);

  useEffect(()=>{
    if(!organizationId||!token)return;
    let active=true;
    void request("/v1/organizations/"+organizationId+"/companies").then(result=>{
      if(!active)return;const rows:Company[]=result.companies||[];setCompanies(rows);setCompanyId(rows[0]?.id||"");
    }).catch(e=>{if(active)setError(e instanceof Error?e.message:tr("تعذر تحميل الشركات"));});
    return()=>{active=false;};
  },[organizationId,token,request]);

  useEffect(()=>{
    setInvoices([]);setItems([]);setWarehouses([]);setInvoiceId("");setItemId("");setWarehouseId("");
    if(!companyId||!token)return;
    let active=true;
    void Promise.all([
      request("/v1/companies/"+companyId+"/commercial-invoices?document_type=sales_invoice&limit=200"),
      request("/v1/companies/"+companyId+"/inventory-items"),
      request("/v1/companies/"+companyId+"/inventory-warehouses")
    ]).then(([i,t,w])=>{
      if(!active)return;
      setInvoices((i.commercial_invoices||[]).filter((x:Invoice)=>x.status==="approved"||x.status==="journal_draft_created"));
      setItems((t.inventory_items||[]).filter((x:Item)=>x.is_active));
      setWarehouses((w.inventory_warehouses||[]).filter((x:Warehouse)=>x.is_active));
    }).catch(e=>{if(active)setError(e instanceof Error?e.message:tr("تعذر تحميل البيانات"));});
    return()=>{active=false;};
  },[companyId,token,request]);

  async function submit(e:FormEvent){
    e.preventDefault();setSaving(true);setError("");setNotice("");
    try{
      await request("/v1/companies/"+companyId+"/commercial-invoices/"+invoiceId+"/stock-issue",{method:"POST",body:JSON.stringify({
        warehouse_id:warehouseId,issue_number:issueNumber,issue_date:issueDate,lines:[{item_id:itemId,quantity}]})});
      setIssueNumber("");setQuantity("");
      setNotice(tr("تم إنشاء مسودة إذن الصرف. أكمل اعتمادها وقيد التكلفة من شاشة المخزون."));
    }catch(err){setError(err instanceof Error?err.message:tr("تعذر تنفيذ العملية"));}
    finally{setSaving(false);}
  }

  if(loading)return <main className="page-container" ><p>{tr("جارٍ التحميل...")}</p></main>;
  return <main className="page-container" >
    <header className="page-header"><div><p className="eyebrow">{tr("ACCOUNTANT AI / المخزون")}</p><h1>{tr("صرف بضاعة لفاتورة بيع")}</h1><p>{tr("ينشئ مسودة إذن صرف مرتبطة بالفاتورة. لا يتغير المخزون قبل الاعتماد وترحيل قيد تكلفة البضاعة.")}</p></div><a className="button button-secondary" href="/dashboard">{tr("العودة للوحة التحكم")}</a></header>
    {error&&<div className="alert alert-error" role="alert">{error}</div>}{notice&&<div className="alert alert-success" role="status">{notice}</div>}
    <section className="panel"><h2>{tr("مساحة العمل")}</h2><div className="form-grid">
      <label>{tr("المؤسسة")}<select value={organizationId} onChange={e=>setOrganizationId(e.target.value)}>{organizations.map(o=><option key={o.organization_id} value={o.organization_id}>{o.organizations?.name||o.organization_id}</option>)}</select></label>
      <label>{tr("الشركة")}<select value={companyId} onChange={e=>setCompanyId(e.target.value)}>{companies.map(c=><option key={c.id} value={c.id}>{c.legal_name}</option>)}</select></label>
    </div></section>
    <section className="panel"><h2>{tr("إذن الصرف")}</h2><form onSubmit={submit} className="form-grid">
      <label>{tr("فاتورة البيع المعتمدة")}<select required value={invoiceId} onChange={e=>setInvoiceId(e.target.value)}><option value="">{tr("اختر الفاتورة")}</option>{invoices.map(i=><option key={i.id} value={i.id}>{i.document_number} ({i.document_date})</option>)}</select></label>
      <label>{tr("المخزن")}<select required value={warehouseId} onChange={e=>setWarehouseId(e.target.value)}><option value="">{tr("اختر المخزن")}</option>{warehouses.map(w=><option key={w.id} value={w.id}>{w.code} - {w.name}</option>)}</select></label>
      <label>{tr("الصنف")}<select required value={itemId} onChange={e=>setItemId(e.target.value)}><option value="">{tr("اختر الصنف")}</option>{items.map(i=><option key={i.id} value={i.id}>{i.sku} - {i.name}</option>)}</select></label>
      <label>{tr("الكمية")}<input required type="number" min="0.0001" step="0.0001" value={quantity} onChange={e=>setQuantity(e.target.value)}/></label>
      <label>{tr("رقم إذن الصرف")}<input required maxLength={80} value={issueNumber} onChange={e=>setIssueNumber(e.target.value)}/></label>
      <label>{tr("تاريخ الصرف")}<input required type="date" value={issueDate} onChange={e=>setIssueDate(e.target.value)}/></label>
      <button disabled={saving||!invoiceId||!warehouseId||!itemId}>{tr("إنشاء مسودة الصرف")}</button>
    </form></section>
  </main>;
}
