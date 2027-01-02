"use client";

import { tr } from "@/lib/i18n";
import { useCallback, useEffect, useState, type FormEvent } from "react";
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
  issuer_type?: string;
  taxpayer_id?: string;
  taxpayer_activity_code?: string;
  legal_name?: string;
  address?: Record<string, string>;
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
  [key: string]: string | null | undefined | Record<string, string>;
};
type EtaData = {
  company_profiles: MappingRow[];
  partner_mappings: MappingRow[];
  item_mappings: MappingRow[];
  tax_mappings: MappingRow[];
  document_schemas: MappingRow[];
};
type SourceOption = { id: string; label: string };
type Draft = Record<string, string>;

const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";
const emptyData: EtaData = {
  company_profiles: [], partner_mappings: [], item_mappings: [], tax_mappings: [], document_schemas: [],
};
const sections: { key: keyof EtaData; title: string; kind?: MappingKind; fields: (keyof MappingRow)[] }[] = [
  { key: "company_profiles", title: tr("ملفات الشركة والفروع"), kind: "company_profile", fields: ["branch_code", "issuer_type", "taxpayer_id", "legal_name", "taxpayer_activity_code"] },
  { key: "partner_mappings", title: tr("ربط العملاء والموردين"), kind: "partner", fields: ["partner_id", "eta_party_type", "eta_party_id", "legal_name"] },
  { key: "item_mappings", title: tr("ربط الأصناف والوحدات"), kind: "item", fields: ["item_id", "eta_item_type", "eta_item_code", "eta_unit_type"] },
  { key: "tax_mappings", title: tr("ربط أكواد الضرائب"), kind: "tax", fields: ["tax_code_id", "eta_tax_type", "eta_sub_type"] },
  { key: "document_schemas", title: tr("إصدارات مخططات ETA"), fields: ["document_type", "document_type_version", "schema_sha256", "retrieved_at"] },
];
const emptyDraft: Draft = {
  branch_code: "", issuer_type: "B", taxpayer_id: "", legal_name: "", taxpayer_activity_code: "",
  address: '{"country":"EG"}', partner_id: "", eta_party_type: "", eta_party_id: "",
  item_id: "", eta_item_type: "EGS", eta_item_code: "", eta_unit_type: "",
  tax_code_id: "", eta_tax_type: "", eta_sub_type: "",
};

export default function EtaMasterDataPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [organizationId, setOrganizationId] = useState("");
  const [companyId, setCompanyId] = useState("");
  const [token, setToken] = useState("");
  const [userId, setUserId] = useState("");
  const [data, setData] = useState<EtaData>(emptyData);
  const [options, setOptions] = useState<{ partners: SourceOption[]; items: SourceOption[]; tax_codes: SourceOption[] }>({ partners: [], items: [], tax_codes: [] });
  const [mappingKind, setMappingKind] = useState<MappingKind>("company_profile");
  const [draft, setDraft] = useState<Draft>(emptyDraft);
  const [editId, setEditId] = useState("");
  const [loading, setLoading] = useState(true);
  const [savingId, setSavingId] = useState("");
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [schemaDocumentType, setSchemaDocumentType] = useState("i");
  const [syncingSchema, setSyncingSchema] = useState(false);

  const request = useCallback(async (path: string, init?: RequestInit) => {
    const response = await fetch(API + path, {
      ...init,
      headers: { Authorization: "Bearer " + token, "Content-Type": "application/json", ...(init?.headers || {}) },
      cache: "no-store",
    });
    const body = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(typeof body.detail === "string" ? body.detail : tr("تعذر تنفيذ الطلب"));
    return body;
  }, [token]);

  const loadData = useCallback(async () => {
    if (!companyId || !token) return;
    const result = await request("/v1/companies/" + companyId + "/eta/master-data");
    setData({ ...emptyData, ...(result.eta_master_data || {}) });
    const source = await request("/v1/companies/" + companyId + "/eta/master-data/options");
    const rows = source.options || {};
    setOptions({
      partners: (rows.partners || []).map((x: { id: string; partner_code: string; legal_name: string }) => ({ id: x.id, label: x.partner_code + " · " + x.legal_name })),
      items: (rows.items || []).map((x: { id: string; sku: string; name: string; unit_of_measure: string }) => ({ id: x.id, label: x.sku + " · " + x.name + " (" + x.unit_of_measure + ")" })),
      tax_codes: (rows.tax_codes || []).map((x: { id: string; code: string; name: string; tax_category: string }) => ({ id: x.id, label: x.code + " · " + x.name + " (" + x.tax_category + ")" })),
    });
  }, [companyId, token, request]);

  useEffect(() => {
    let active = true;
    async function initialize() {
      try {
        const { data: sessionData } = await createClient().auth.getSession();
        if (!sessionData.session) { window.location.href = "/login"; return; }
        if (!active) return;
        setToken(sessionData.session.access_token);
        setUserId(sessionData.session.user.id);
        const response = await fetch(API + "/v1/organizations", {
          headers: { Authorization: "Bearer " + sessionData.session.access_token },
          cache: "no-store",
        });
        const body = await response.json();
        if (!response.ok) throw new Error(tr("تعذر تحميل المؤسسات"));
        if (!active) return;
        const rows: Organization[] = body.organizations || [];
        setOrganizations(rows);
        setOrganizationId(rows[0]?.organization_id || "");
      } catch (e) {
        if (active) setError(e instanceof Error ? e.message : tr("تعذر تحميل بيانات ETA"));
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
    if (!companyId || !token) { setData(emptyData); setOptions({ partners: [], items: [], tax_codes: [] }); return; }
    let active = true;
    void loadData().catch(e => { if (active) setError(e instanceof Error ? e.message : tr("تعذر تحميل إعدادات ETA")); });
    return () => { active = false; };
  }, [companyId, token, loadData]);

  function startEdit(kind: MappingKind, row: MappingRow) {
    setMappingKind(kind);
    setEditId(row.id);
    setDraft({
      ...emptyDraft,
      branch_code: row.branch_code || "", issuer_type: row.issuer_type || "B",
      taxpayer_id: row.taxpayer_id || "", legal_name: row.legal_name || "",
      taxpayer_activity_code: row.taxpayer_activity_code || "",
      address: JSON.stringify(row.address || { country: "EG" }),
      partner_id: row.partner_id || "", eta_party_type: row.eta_party_type || "",
      eta_party_id: row.eta_party_id || "", item_id: row.item_id || "",
      eta_item_type: row.eta_item_type || "EGS", eta_item_code: row.eta_item_code || "",
      eta_unit_type: row.eta_unit_type || "", tax_code_id: row.tax_code_id || "",
      eta_tax_type: row.eta_tax_type || "", eta_sub_type: row.eta_sub_type || "",
    });
    setError("");
    setNotice(tr("تعديل مسودة معلقة فقط. السجلات المعتمدة لا يمكن تعديلها."));
    window.scrollTo({ top: 0, behavior: "smooth" });
  }

  async function saveMapping(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setSaving(true); setError(""); setNotice("");
    try {
      const payload: Record<string, unknown> = {};
      if (mappingKind === "company_profile") {
        Object.assign(payload, {
          branch_code: draft.branch_code, issuer_type: draft.issuer_type, taxpayer_id: draft.taxpayer_id,
          legal_name: draft.legal_name, taxpayer_activity_code: draft.taxpayer_activity_code,
          address: JSON.parse(draft.address),
        });
      } else if (mappingKind === "partner") {
        Object.assign(payload, {
          partner_id: draft.partner_id, eta_party_type: draft.eta_party_type, eta_party_id: draft.eta_party_id,
          legal_name: draft.legal_name, address: JSON.parse(draft.address),
        });
      } else if (mappingKind === "item") {
        Object.assign(payload, { item_id: draft.item_id, eta_item_type: draft.eta_item_type, eta_item_code: draft.eta_item_code, eta_unit_type: draft.eta_unit_type });
      } else {
        Object.assign(payload, { tax_code_id: draft.tax_code_id, eta_tax_type: draft.eta_tax_type, eta_sub_type: draft.eta_sub_type });
      }
      await request("/v1/companies/" + companyId + "/eta/master-data/save", {
        method: "POST", body: JSON.stringify({ mapping_kind: mappingKind, mapping_id: editId || null, payload }),
      });
      setNotice(tr("تم حفظ الربط كمسودة معلقة. يلزم اعتماد مستقل قبل استخدامه."));
      setEditId(""); setDraft(emptyDraft);
      await loadData();
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر حفظ الربط. تحقق من صيغة العنوان وأكواد ETA."));
    } finally {
      setSaving(false);
    }
  }


  async function syncEtaSchema() {
    if (!companyId) return;
    setSyncingSchema(true); setError(""); setNotice("");
    try {
      const result = await request("/v1/companies/" + companyId + "/eta/master-data/schemas/sync", {
        method: "POST", body: JSON.stringify({ document_type: schemaDocumentType }),
      });
      const version = result.schema?.document_type_version || "";
      setNotice(tr("تمت مزامنة مخطط ETA PreProd ") + schemaDocumentType + tr(" إصدار ") + version + tr(" وحفظ بصمته. لم يتم إرسال أي فاتورة."));
      await loadData();
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر مزامنة مخطط ETA"));
    } finally {
      setSyncingSchema(false);
    }
  }

  async function approve(kind: MappingKind, row: MappingRow) {
    setSavingId(row.id); setError(""); setNotice("");
    try {
      await request("/v1/companies/" + companyId + "/eta/master-data/approve", {
        method: "POST", body: JSON.stringify({ mapping_kind: kind, mapping_id: row.id }),
      });
      setNotice(tr("تم اعتماد الربط وتسجيله في سجل التدقيق."));
      await loadData();
    } catch (e) {
      setError(e instanceof Error ? e.message : tr("تعذر اعتماد الربط"));
    } finally {
      setSavingId("");
    }
  }

  const selectedRole = organizations.find(o => o.organization_id === organizationId)?.role || "";
  const mayApprove = ["owner", "admin", "approver"].includes(selectedRole);
  const mayEdit = ["owner", "admin", "accountant"].includes(selectedRole);

  return <main className="bp-shell" >
    <header className="bp-header">
      <div><a href="/dashboard" className="bp-back">{tr("← العودة للوحة التحكم")}</a><p className="bp-eyebrow">ACCOUNTANT AI · ETA INTEGRATION</p><h1>{tr("إعدادات الفاتورة الإلكترونية ETA")}</h1><p>{tr("إدارة بيانات الشركة والعملاء والأصناف والضرائب المرتبطة بمنظومة الفاتورة الإلكترونية.")}</p></div>
      <span className="bp-dev">{tr("مرحلة التأسيس")}</span>
    </header>
    <div className="bp-warning">{tr("لا يتم إرسال فواتير إلى ETA من هذه الشاشة. أدخل الأكواد المعتمدة من بيانات الممول أو كتالوج ETA فقط. كل ربط جديد يبدأ كمعلق ويتطلب اعتماد مستخدم آخر.")}</div>
    {error && <div className="bp-error" role="alert">{error}</div>}
    {notice && <div className="bp-notice" role="status">{notice}</div>}
    {loading ? <p>{tr("جارٍ تحميل المؤسسات...")}</p> : <>
      <section className="bp-panel bp-selectors">
        <label>{tr("المؤسسة")}<select value={organizationId} onChange={e => setOrganizationId(e.target.value)}>{organizations.map(o => <option key={o.organization_id} value={o.organization_id}>{o.organizations?.name || o.organization_id}</option>)}</select></label>
        <label>{tr("الشركة")}<select value={companyId} onChange={e => setCompanyId(e.target.value)}>{companies.map(c => <option key={c.id} value={c.id}>{c.legal_name}</option>)}</select></label>
      </section>
      {!companyId ? <section className="bp-panel"><p className="bp-empty">{tr("لا توجد شركة متاحة في المؤسسة المختارة.")}</p></section> : <>
        {mayEdit && <section className="bp-panel">
          <div className="bp-list-head"><div><h2>{editId ? tr("تعديل مسودة ربط") : tr("إضافة ربط جديد")}</h2><p>{tr("المعلومات تحفظ كمسودة ولا تصبح قابلة للاستخدام قبل الاعتماد المستقل.")}</p></div></div>
          <form onSubmit={saveMapping} className="bp-form">
            <label>{tr("نوع الربط")}<select value={mappingKind} disabled={!!editId} onChange={e => { setMappingKind(e.target.value as MappingKind); setDraft(emptyDraft); }}><option value="company_profile">{tr("ملف الشركة / الفرع")}</option><option value="partner">{tr("عميل أو مورد")}</option><option value="item">{tr("صنف ووحدة")}</option><option value="tax">{tr("كود ضريبة")}</option></select></label>
            {mappingKind === "company_profile" && <>
              <label>{tr("كود الفرع")}<input required maxLength={40} value={draft.branch_code} onChange={e => setDraft({...draft,branch_code:e.target.value})}/></label>
              <label>{tr("نوع الممول / المصدر")}<select required value={draft.issuer_type} onChange={e => setDraft({...draft,issuer_type:e.target.value})}><option value="B">{tr("شركة / نشاط تجاري (B)")}</option><option value="F">{tr("جهة أجنبية (F)")}</option></select></label>
              <label>{tr("رقم التسجيل الضريبي")}<input required maxLength={80} value={draft.taxpayer_id} onChange={e => setDraft({...draft,taxpayer_id:e.target.value})}/></label>
              <label>{tr("الاسم القانوني")}<input required maxLength={200} value={draft.legal_name} onChange={e => setDraft({...draft,legal_name:e.target.value})}/></label>
              <label>{tr("كود النشاط")}<input required maxLength={20} value={draft.taxpayer_activity_code} onChange={e => setDraft({...draft,taxpayer_activity_code:e.target.value})}/></label>
              <label>{tr("العنوان الرسمي بصيغة JSON")}<textarea required rows={4} value={draft.address} onChange={e => setDraft({...draft,address:e.target.value})}/></label>
            </>}
            {mappingKind === "partner" && <>
              <label>{tr("العميل / المورد")}<select required value={draft.partner_id} onChange={e => setDraft({...draft,partner_id:e.target.value})}><option value="">{tr("اختر من بيانات الشركة")}</option>{options.partners.map(x => <option key={x.id} value={x.id}>{x.label}</option>)}</select></label>
              <label>{tr("نوع الطرف حسب ETA")}<select required value={draft.eta_party_type} onChange={e => setDraft({...draft,eta_party_type:e.target.value})}><option value="">{tr("اختر النوع")}</option><option value="B">{tr("شركة (B)")}</option><option value="P">{tr("شخص (P)")}</option><option value="F">{tr("أجنبي (F)")}</option></select></label>
              <label>{tr("رقم الطرف لدى ETA")}<input required maxLength={80} value={draft.eta_party_id} onChange={e => setDraft({...draft,eta_party_id:e.target.value})}/></label>
              <label>{tr("الاسم القانوني المسجل لدى ETA")}<input required maxLength={200} value={draft.legal_name} onChange={e => setDraft({...draft,legal_name:e.target.value})}/></label>
              <label>{tr("العنوان الرسمي بصيغة JSON")}<textarea required rows={4} value={draft.address} onChange={e => setDraft({...draft,address:e.target.value})}/></label>
            </>}
            {mappingKind === "item" && <>
              <label>{tr("الصنف")}<select required value={draft.item_id} onChange={e => setDraft({...draft,item_id:e.target.value})}><option value="">{tr("اختر من أصناف الشركة")}</option>{options.items.map(x => <option key={x.id} value={x.id}>{x.label}</option>)}</select></label>
              <label>{tr("نوع كود الصنف")}<select value={draft.eta_item_type} onChange={e => setDraft({...draft,eta_item_type:e.target.value})}><option value="EGS">EGS</option><option value="GS1">GS1</option></select></label>
              <label>{tr("كود الصنف المعتمد")}<input required maxLength={100} value={draft.eta_item_code} onChange={e => setDraft({...draft,eta_item_code:e.target.value})}/></label>
              <label>{tr("كود وحدة القياس لدى ETA")}<input required maxLength={10} value={draft.eta_unit_type} onChange={e => setDraft({...draft,eta_unit_type:e.target.value})}/></label>
            </>}
            {mappingKind === "tax" && <>
              <label>{tr("كود الضريبة الداخلي")}<select required value={draft.tax_code_id} onChange={e => setDraft({...draft,tax_code_id:e.target.value})}><option value="">{tr("اختر من أكواد الشركة")}</option>{options.tax_codes.map(x => <option key={x.id} value={x.id}>{x.label}</option>)}</select></label>
              <label>{tr("نوع الضريبة لدى ETA")}<input required maxLength={10} value={draft.eta_tax_type} onChange={e => setDraft({...draft,eta_tax_type:e.target.value})}/></label>
              <label>{tr("التصنيف الفرعي لدى ETA")}<input required maxLength={10} value={draft.eta_sub_type} onChange={e => setDraft({...draft,eta_sub_type:e.target.value})}/></label>
            </>}
            <div className="bp-actions">
              <button className="bp-submit" type="submit" disabled={saving}>{saving ? tr("جارٍ الحفظ...") : editId ? tr("حفظ التعديل") : tr("حفظ كمسودة")}</button>
              {editId && <button type="button" className="bp-submit" onClick={() => {setEditId("");setDraft(emptyDraft);}}>{tr("إلغاء التعديل")}</button>}
            </div>
          </form>
        </section>}

        {mayEdit && <section className="bp-panel">
          <div className="bp-list-head"><div><h2>{tr("مزامنة مخططات ETA الرسمية")}</h2><p>{tr("تجلب النسخة المنشورة والفعالة من بيئة PreProd وتحفظ المخطط وبصمته. لا ترسل فواتير.")}</p></div></div>
          <div className="bp-actions">
            <label>{tr("نوع المستند")}<select value={schemaDocumentType} onChange={e => setSchemaDocumentType(e.target.value)}>
              <option value="i">{tr("فاتورة (i)")}</option><option value="c">{tr("إشعار دائن (c)")}</option><option value="d">{tr("إشعار مدين (d)")}</option>
              <option value="ii">{tr("فاتورة استيراد (ii)")}</option><option value="ei">{tr("فاتورة تصدير (ei)")}</option>
              <option value="ec">{tr("إشعار دائن تصدير (ec)")}</option><option value="ed">{tr("إشعار مدين تصدير (ed)")}</option>
            </select></label>
            <button type="button" className="bp-submit" disabled={syncingSchema} onClick={() => void syncEtaSchema()}>
              {syncingSchema ? tr("جارٍ جلب المخطط...") : tr("مزامنة المخطط")}
            </button>
          </div>
          <p className="bp-empty">{tr("تحتاج العملية إلى إعداد بيانات اعتماد ETA PreProd على الخادم فقط. لا تضع Client Secret في المتصفح أو المحادثة. يلزم تثبيت شهادة الجذر الرسمية لبيئة الاختبار مع إبقاء التحقق من TLS مفعلاً.")}</p>
        </section>}

        {sections.map(section => {
          const rows = data[section.key] || [];
          return <section className="bp-panel" key={section.key}>
            <div className="bp-list-head"><div><h2>{section.title}</h2><p>{rows.length}{tr(" سجل")}</p></div></div>
            {!rows.length ? <p className="bp-empty">{tr("لا توجد بيانات محفوظة في هذا القسم حتى الآن.")}</p> : <div className="bp-table-wrap"><table className="bp-table"><thead><tr>{section.fields.map(field => <th key={field}>{String(field)}</th>)}<th>{tr("الحالة")}</th>{section.kind && <th>{tr("إجراء")}</th>}</tr></thead><tbody>{rows.map(row => <tr key={row.id}>{section.fields.map(field => <td key={field}>{typeof row[field] === "object" ? JSON.stringify(row[field]) : row[field] || "—"}</td>)}<td>{row.status === "approved" ? tr("معتمد") : row.status === "rejected" ? tr("مرفوض") : row.status === "pending" ? tr("بانتظار الاعتماد") : "—"}</td>{section.kind && <td className="bp-actions">{row.status === "pending" && row.created_by === userId && mayEdit ? <button className="bp-submit" disabled={saving} onClick={() => startEdit(section.kind!, row)}>{tr("تعديل")}</button> : null}{row.status === "pending" && mayApprove ? <button className="bp-submit" disabled={savingId === row.id} onClick={() => void approve(section.kind!, row)}>{savingId === row.id ? tr("جارٍ الاعتماد...") : tr("اعتماد")}</button> : null}{row.status !== "pending" ? "—" : null}</td>}</tr>)}</tbody></table></div>}
          </section>;
        })}
        <section className="bp-panel"><p>{tr("السجلات المعتمدة غير قابلة للتعديل المباشر. أي تعديل قبل الاعتماد متاح لمنشئ المسودة فقط، ويظل اعتمادها من مستخدم آخر مطلوباً. جلب مخططات ETA تلقائياً، وفحص الفواتير قبل الإرسال، والتوقيع والإرسال ما زالت مراحل مستقلة لاحقة.")}</p></section>
      </>}
    </>}
  </main>;
}
