"use client";

import { useCallback, useEffect, useState } from "react";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string; role: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string };
type MappingKind = "company_profile" | "partner" | "item" | "tax";
type MappingRow = {
  id: string;
  status?: string;
  created_by?: string;
  approved_by?: string | null;
  branch_code?: string;
  legal_name?: string;
  taxpayer_id?: string;
  partner_id?: string;
  eta_party_type?: string;
  eta_party_id?: string;
  item_id?: string;
  eta_item_type?: string;
  eta_item_code?: string;
  eta_unit_type?: string;
  tax_code_id?: string;
  eta_tax_type?: string;
  eta_sub_type?: string;
  document_type?: string;
  document_type_version?: string;
  schema_sha256?: string;
  retrieved_at?: string;
  [key: string]: string | null | undefined;
};
type EtaData = {
  company_profiles: MappingRow[];
  partner_mappings: MappingRow[];
  item_mappings: MappingRow[];
  tax_mappings: MappingRow[];
  document_schemas: MappingRow[];
};

const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";
const emptyData: EtaData = {
  company_profiles: [], partner_mappings: [], item_mappings: [], tax_mappings: [], document_schemas: [],
};
const sections: { key: keyof EtaData; title: string; kind?: MappingKind; fields: (keyof MappingRow)[] }[] = [
  { key: "company_profiles", title: "ملفات الشركة والفروع", kind: "company_profile", fields: ["branch_code", "issuer_type", "taxpayer_id", "legal_name", "taxpayer_activity_code"] },
  { key: "partner_mappings", title: "ربط العملاء والموردين", kind: "partner", fields: ["partner_id", "eta_party_type", "eta_party_id", "legal_name"] },
  { key: "item_mappings", title: "ربط الأصناف والوحدات", kind: "item", fields: ["item_id", "eta_item_type", "eta_item_code", "eta_unit_type"] },
  { key: "tax_mappings", title: "ربط أكواد الضرائب", kind: "tax", fields: ["tax_code_id", "eta_tax_type", "eta_sub_type"] },
  { key: "document_schemas", title: "إصدارات مخططات ETA", fields: ["document_type", "document_type_version", "schema_sha256", "retrieved_at"] },
];

export default function EtaMasterDataPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [organizationId, setOrganizationId] = useState("");
  const [companyId, setCompanyId] = useState("");
  const [token, setToken] = useState("");
  const [data, setData] = useState<EtaData>(emptyData);
  const [loading, setLoading] = useState(true);
  const [savingId, setSavingId] = useState("");
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");

  const request = useCallback(async (path: string, init?: RequestInit) => {
    const response = await fetch(API + path, {
      ...init,
      headers: { Authorization: "Bearer " + token, "Content-Type": "application/json", ...(init?.headers || {}) },
      cache: "no-store",
    });
    const body = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(typeof body.detail === "string" ? body.detail : "تعذر تنفيذ الطلب");
    return body;
  }, [token]);

  const loadData = useCallback(async () => {
    if (!companyId || !token) return;
    const result = await request("/v1/companies/" + companyId + "/eta/master-data");
    setData({ ...emptyData, ...(result.eta_master_data || {}) });
  }, [companyId, token, request]);

  useEffect(() => {
    let active = true;
    async function initialize() {
      try {
        const { data: sessionData } = await createClient().auth.getSession();
        if (!sessionData.session) { window.location.href = "/login"; return; }
        if (!active) return;
        setToken(sessionData.session.access_token);
        const response = await fetch(API + "/v1/organizations", {
          headers: { Authorization: "Bearer " + sessionData.session.access_token },
          cache: "no-store",
        });
        const body = await response.json();
        if (!response.ok) throw new Error("تعذر تحميل المؤسسات");
        if (!active) return;
        const rows: Organization[] = body.organizations || [];
        setOrganizations(rows);
        setOrganizationId(rows[0]?.organization_id || "");
      } catch (e) {
        if (active) setError(e instanceof Error ? e.message : "تعذر تحميل بيانات ETA");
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
    }).catch(e => { if (active) setError(e instanceof Error ? e.message : "تعذر تحميل الشركات"); });
    return () => { active = false; };
  }, [organizationId, token, request]);

  useEffect(() => {
    if (!companyId || !token) { setData(emptyData); return; }
    let active = true;
    void loadData().catch(e => { if (active) setError(e instanceof Error ? e.message : "تعذر تحميل إعدادات ETA"); });
    return () => { active = false; };
  }, [companyId, token, loadData]);

  async function approve(kind: MappingKind, row: MappingRow) {
    setSavingId(row.id); setError(""); setNotice("");
    try {
      await request("/v1/companies/" + companyId + "/eta/master-data/approve", {
        method: "POST",
        body: JSON.stringify({ mapping_kind: kind, mapping_id: row.id }),
      });
      setNotice("تم إرسال الاعتماد وتسجيله في سجل التدقيق.");
      await loadData();
    } catch (e) {
      setError(e instanceof Error ? e.message : "تعذر اعتماد الربط");
    } finally {
      setSavingId("");
    }
  }

  const selectedRole = organizations.find(o => o.organization_id === organizationId)?.role || "";
  const mayApprove = ["owner", "admin", "approver"].includes(selectedRole);

  return <main className="bp-shell" dir="rtl">
    <header className="bp-header">
      <div><a href="/dashboard" className="bp-back">← العودة للوحة التحكم</a><p className="bp-eyebrow">ACCOUNTANT AI · ETA INTEGRATION</p><h1>إعدادات الفاتورة الإلكترونية ETA</h1><p>مراجعة بيانات الشركة والعملاء والأصناف والضرائب المرتبطة بمنظومة الفاتورة الإلكترونية.</p></div>
      <span className="bp-dev">مرحلة التأسيس</span>
    </header>
    <div className="bp-warning">لا يتم إرسال فواتير إلى ETA من هذه الشاشة. يجب التحقق من الأكواد والتصنيفات مع بيانات الممول الفعلية، كما أن الاعتماد لا يسمح لصاحب الربط باعتماد تعديله بنفسه.</div>
    {error && <div className="bp-error" role="alert">{error}</div>}
    {notice && <div className="bp-notice" role="status">{notice}</div>}
    {loading ? <p>جارٍ تحميل المؤسسات...</p> : <>
      <section className="bp-panel bp-selectors">
        <label>المؤسسة<select value={organizationId} onChange={e => setOrganizationId(e.target.value)}>{organizations.map(o => <option key={o.organization_id} value={o.organization_id}>{o.organizations?.name || o.organization_id}</option>)}</select></label>
        <label>الشركة<select value={companyId} onChange={e => setCompanyId(e.target.value)}>{companies.map(c => <option key={c.id} value={c.id}>{c.legal_name}</option>)}</select></label>
      </section>
      {!companyId ? <section className="bp-panel"><p className="bp-empty">لا توجد شركة متاحة في المؤسسة المختارة.</p></section> : sections.map(section => {
        const rows = data[section.key] || [];
        return <section className="bp-panel" key={section.key}>
          <div className="bp-list-head"><div><h2>{section.title}</h2><p>{rows.length} سجل</p></div></div>
          {!rows.length ? <p className="bp-empty">لا توجد بيانات محفوظة في هذا القسم حتى الآن.</p> : <div className="bp-table-wrap"><table className="bp-table"><thead><tr>{section.fields.map(field => <th key={field}>{String(field)}</th>)}<th>الحالة</th>{section.kind && <th>إجراء</th>}</tr></thead><tbody>{rows.map(row => <tr key={row.id}>{section.fields.map(field => <td key={field}>{row[field] || "—"}</td>)}<td>{row.status === "approved" ? "معتمد" : row.status === "rejected" ? "مرفوض" : row.status === "pending" ? "بانتظار الاعتماد" : "—"}</td>{section.kind && <td>{row.status === "pending" && mayApprove ? <button className="bp-submit" disabled={savingId === row.id} onClick={() => void approve(section.kind!, row)}>{savingId === row.id ? "جارٍ الاعتماد..." : "اعتماد"}</button> : "—"}</td>}</tr>)}</tbody></table></div>}
        </section>;
      })}
      <section className="bp-panel"><p>هذه النسخة تعرض بيانات الربط المحفوظة وتتيح اعتمادها. إنشاء وتعديل بيانات الربط، وجلب مخططات ETA الرسمية تلقائياً، وفحص الفواتير قبل الإرسال ما زالت مراحل تطوير لاحقة.</p></section>
    </>}
  </main>;
}
