"use client";

import { tr, locale } from "@/lib/i18n";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { createClient } from "@/lib/supabase/client";

type Organization = { organization_id: string; organizations?: { name?: string } };
type Company = { id: string; legal_name: string };
type Item = { id: string; sku: string; name: string; unit_of_measure: string; is_active: boolean; inventory_asset_account_id: string | null; cogs_account_id: string | null; receipt_clearing_account_id: string | null };
type Account = { id: string; code: string; name: string; account_type: string; is_active: boolean };
type Warehouse = { id: string; code: string; name: string; is_active: boolean };
type AdjustmentLine = { id: string; item_id: string; movement_type: "receipt" | "issue"; quantity: string; line_number: number };
type Adjustment = { id: string; warehouse_id: string; adjustment_number: string; adjustment_date: string; reason: string; status: string; journal_entry_id: string | null; journal_entries?: { status: string } | null; inventory_adjustment_lines: AdjustmentLine[] };
type OnHand = { warehouse_id: string; item_id: string; quantity_on_hand: string; inventory_value: string; weighted_average_unit_cost: string };
const API = process.env.NEXT_PUBLIC_API_BASE_URL || "http://localhost:8000";
const quantity = (value: string) => new Intl.NumberFormat(locale(), { maximumFractionDigits: 4 }).format(Number(value || 0));

export default function InventoryPage() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [companies, setCompanies] = useState<Company[]>([]);
  const [organizationId, setOrganizationId] = useState("");
  const [companyId, setCompanyId] = useState("");
  const [token, setToken] = useState("");
  const [items, setItems] = useState<Item[]>([]);
  const [accounts, setAccounts] = useState<Account[]>([]);
  const [inventoryAssetAccountId, setInventoryAssetAccountId] = useState("");
  const [cogsAccountId, setCogsAccountId] = useState("");
  const [receiptClearingAccountId, setReceiptClearingAccountId] = useState("");
  const [warehouses, setWarehouses] = useState<Warehouse[]>([]);
  const [adjustments, setAdjustments] = useState<Adjustment[]>([]);
  const [onHand, setOnHand] = useState<OnHand[]>([]);
  const [sku, setSku] = useState("");
  const [itemName, setItemName] = useState("");
  const [unit, setUnit] = useState(tr("قطعة"));
  const [warehouseCode, setWarehouseCode] = useState("");
  const [warehouseName, setWarehouseName] = useState("");
  const [warehouseId, setWarehouseId] = useState("");
  const [adjustmentNumber, setAdjustmentNumber] = useState("");
  const [adjustmentDate, setAdjustmentDate] = useState(new Date().toISOString().slice(0, 10));
  const [reason, setReason] = useState("");
  const [itemId, setItemId] = useState("");
  const [movementType, setMovementType] = useState<"receipt" | "issue">("receipt");
  const [quantityValue, setQuantityValue] = useState("");
  const [unitCost, setUnitCost] = useState("");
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

  const loadInventory = useCallback(async () => {
    if (!companyId || !token) return;
    const [itemResult, warehouseResult, adjustmentResult, balanceResult, accountResult] = await Promise.all([
      request("/v1/companies/" + companyId + "/inventory-items"),
      request("/v1/companies/" + companyId + "/inventory-warehouses"),
      request("/v1/companies/" + companyId + "/inventory-adjustments"),
      request("/v1/companies/" + companyId + "/inventory-valuation"),
      request("/v1/companies/" + companyId + "/accounts"),
    ]);
    const itemRows: Item[] = itemResult.inventory_items || [];
    const warehouseRows: Warehouse[] = warehouseResult.inventory_warehouses || [];
    setItems(itemRows);
    const accountRows: Account[] = accountResult.accounts || [];
    setAccounts(accountRows);
    setInventoryAssetAccountId(prev => prev || accountRows.find(x => x.account_type === "asset" && x.is_active)?.id || "");
    setCogsAccountId(prev => prev || accountRows.find(x => x.account_type === "expense" && x.is_active)?.id || "");
    setReceiptClearingAccountId(prev => prev || accountRows.find(x => x.account_type === "liability" && x.is_active)?.id || "");
    setWarehouses(warehouseRows);
    setAdjustments(adjustmentResult.inventory_adjustments || []);
    setOnHand(balanceResult.inventory_valuation || []);
    if (!itemId) setItemId(itemRows.find(x => x.is_active)?.id || "");
    if (!warehouseId) setWarehouseId(warehouseRows.find(x => x.is_active)?.id || "");
  }, [companyId, token, request, itemId, warehouseId]);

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
        if (active) { setOrganizations(rows); setOrganizationId(rows[0]?.organization_id || ""); }
      } catch (e) {
        if (active) setError(e instanceof Error ? e.message : tr("تعذر تحميل البيانات"));
      } finally { if (active) setLoading(false); }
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
      setCompanies(rows); setCompanyId(rows[0]?.id || "");
    }).catch(e => { if (active) setError(e instanceof Error ? e.message : tr("تعذر تحميل الشركات")); });
    return () => { active = false; };
  }, [organizationId, token, request]);

  useEffect(() => {
    setItemId("");
    setWarehouseId("");
    setInventoryAssetAccountId("");
    setCogsAccountId("");
    setReceiptClearingAccountId("");
  }, [companyId]);

  useEffect(() => {
    if (!companyId || !token) return;
    void loadInventory().catch(e => setError(e instanceof Error ? e.message : tr("تعذر تحميل المخزون")));
  }, [companyId, token, loadInventory]);

  async function runAction(action: () => Promise<void>, success: string) {
    setSaving(true); setError(""); setNotice("");
    try { await action(); await loadInventory(); setNotice(success); }
    catch (e) { setError(e instanceof Error ? e.message : tr("تعذر تنفيذ العملية")); }
    finally { setSaving(false); }
  }

  async function createItem(event: FormEvent) {
    event.preventDefault();
    await runAction(async () => {
      const result = await request("/v1/organizations/" + organizationId + "/companies/" + companyId + "/inventory-items", {
        method: "POST", body: JSON.stringify({ sku, name: itemName, unit_of_measure: unit, inventory_asset_account_id: inventoryAssetAccountId, cogs_account_id: cogsAccountId, receipt_clearing_account_id: receiptClearingAccountId }),
      });
      setItemId(result.inventory_item.item_id); setSku(""); setItemName("");
    }, tr("تم إنشاء صنف المخزون."));
  }

  async function createWarehouse(event: FormEvent) {
    event.preventDefault();
    await runAction(async () => {
      const result = await request("/v1/organizations/" + organizationId + "/companies/" + companyId + "/inventory-warehouses", {
        method: "POST", body: JSON.stringify({ code: warehouseCode, name: warehouseName }),
      });
      setWarehouseId(result.inventory_warehouse.warehouse_id); setWarehouseCode(""); setWarehouseName("");
    }, tr("تم إنشاء المخزن."));
  }

  async function createAdjustment(event: FormEvent) {
    event.preventDefault();
    await runAction(async () => {
      await request("/v1/organizations/" + organizationId + "/companies/" + companyId + "/inventory-adjustments", {
        method: "POST", body: JSON.stringify({
          warehouse_id: warehouseId, adjustment_number: adjustmentNumber, adjustment_date: adjustmentDate,
          reason, lines: [{ item_id: itemId, movement_type: movementType, quantity: quantityValue, ...(movementType === "receipt" ? { unit_cost: unitCost } : {}) }],
        }),
      });
      setAdjustmentNumber(""); setReason(""); setQuantityValue(""); setUnitCost("");
    }, tr("تم حفظ التسوية كمسودة؛ لم تتغير أرصدة المخزون بعد."));
  }

  async function transition(adjustmentId: string, action: "approve" | "post" | "journal") {
    await runAction(async () => {
      await request("/v1/companies/" + companyId + "/inventory-adjustments/" + adjustmentId + "/" + action, { method: "POST" });
    }, action === "approve" ? tr("تم اعتماد التسوية بواسطة مستخدم منفصل.") : action === "journal" ? tr("تم إنشاء مسودة القيد؛ يجب اعتمادها وترحيلها من دفتر اليومية قبل ترحيل المخزون.") : tr("تم ترحيل التسوية وتحديث رصيد الكميات."));
  }

  const itemById = (id: string) => items.find(x => x.id === id);
  const warehouseById = (id: string) => warehouses.find(x => x.id === id);

  if (loading) return <main className="page-container" ><p>{tr("جارٍ تحميل المخزون...")}</p></main>;

  return <main className="page-container" >
    <header className="page-header">
      <div><p className="eyebrow">{tr("ACCOUNTANT AI / المخازن")}</p><h1>{tr("إدارة المخزون")}</h1><p>{tr("الأصناف والمخازن وتسويات الكميات مع اعتماد وترحيل منفصلين.")}</p></div>
      <a className="button button-secondary" href="/dashboard">{tr("العودة للوحة التحكم")}</a>
    </header>
    {error && <div className="alert alert-error" role="alert">{error}</div>}
    {notice && <div className="alert alert-success" role="status">{notice}</div>}
    <section className="panel">
      <h2>{tr("مساحة العمل")}</h2>
      <div className="form-grid">
        <label>{tr("المؤسسة")}<select value={organizationId} onChange={e => setOrganizationId(e.target.value)}>{organizations.map(o => <option key={o.organization_id} value={o.organization_id}>{o.organizations?.name || o.organization_id}</option>)}</select></label>
        <label>{tr("الشركة")}<select value={companyId} onChange={e => setCompanyId(e.target.value)}>{companies.map(c => <option key={c.id} value={c.id}>{c.legal_name}</option>)}</select></label>
      </div>
    </section>
    <div className="two-column-grid">
      <section className="panel">
        <h2>{tr("إضافة صنف")}</h2>
        <form onSubmit={createItem} className="form-grid">
          <label>{tr("كود الصنف")}<input required maxLength={80} value={sku} onChange={e => setSku(e.target.value)} /></label>
          <label>{tr("اسم الصنف")}<input required maxLength={200} value={itemName} onChange={e => setItemName(e.target.value)} /></label>
          <label>{tr("وحدة القياس")}<input required maxLength={24} value={unit} onChange={e => setUnit(e.target.value)} /></label>
          <label>{tr("حساب المخزون")}<select required value={inventoryAssetAccountId} onChange={e => setInventoryAssetAccountId(e.target.value)}><option value="">{tr("اختر حساب أصل")}</option>{accounts.filter(a => a.account_type === "asset" && a.is_active).map(a => <option key={a.id} value={a.id}>{a.code} — {a.name}</option>)}</select></label>
          <label>{tr("حساب تكلفة المبيعات")}<select required value={cogsAccountId} onChange={e => setCogsAccountId(e.target.value)}><option value="">{tr("اختر حساب مصروف")}</option>{accounts.filter(a => a.account_type === "expense" && a.is_active).map(a => <option key={a.id} value={a.id}>{a.code} — {a.name}</option>)}</select></label>
          <label>{tr("حساب مقابل الاستلام")}<select required value={receiptClearingAccountId} onChange={e => setReceiptClearingAccountId(e.target.value)}><option value="">{tr("اختر حساب التزام")}</option>{accounts.filter(a => a.account_type === "liability" && a.is_active).map(a => <option key={a.id} value={a.id}>{a.code} — {a.name}</option>)}</select></label>
          <button disabled={saving || !companyId || !inventoryAssetAccountId || !cogsAccountId || !receiptClearingAccountId}>{tr("حفظ الصنف")}</button>
        </form>
      </section>
      <section className="panel">
        <h2>{tr("إضافة مخزن")}</h2>
        <form onSubmit={createWarehouse} className="form-grid">
          <label>{tr("كود المخزن")}<input required maxLength={40} value={warehouseCode} onChange={e => setWarehouseCode(e.target.value)} /></label>
          <label>{tr("اسم المخزن")}<input required maxLength={160} value={warehouseName} onChange={e => setWarehouseName(e.target.value)} /></label>
          <button disabled={saving || !companyId}>{tr("حفظ المخزن")}</button>
        </form>
      </section>
    </div>
    <section className="panel">
      <h2>{tr("تسوية مخزون جديدة")}</h2>
      <form onSubmit={createAdjustment} className="form-grid">
        <label>{tr("رقم المستند")}<input required maxLength={80} value={adjustmentNumber} onChange={e => setAdjustmentNumber(e.target.value)} /></label>
        <label>{tr("التاريخ")}<input required type="date" value={adjustmentDate} onChange={e => setAdjustmentDate(e.target.value)} /></label>
        <label>{tr("المخزن")}<select required value={warehouseId} onChange={e => setWarehouseId(e.target.value)}><option value="">{tr("اختر مخزناً")}</option>{warehouses.filter(w => w.is_active).map(w => <option key={w.id} value={w.id}>{w.code} — {w.name}</option>)}</select></label>
        <label>{tr("الصنف")}<select required value={itemId} onChange={e => setItemId(e.target.value)}><option value="">{tr("اختر صنفاً")}</option>{items.filter(i => i.is_active).map(i => <option key={i.id} value={i.id}>{i.sku} — {i.name}</option>)}</select></label>
        <label>{tr("نوع الحركة")}<select value={movementType} onChange={e => setMovementType(e.target.value as "receipt" | "issue")}><option value="receipt">{tr("إضافة رصيد")}</option><option value="issue">{tr("صرف من المخزون")}</option></select></label>
        <label>{tr("الكمية")}<input required type="number" min="0.0001" step="0.0001" value={quantityValue} onChange={e => setQuantityValue(e.target.value)} /></label>
        {movementType === "receipt" && <label>{tr("تكلفة الوحدة")}<input required type="number" min="0.0001" step="0.0001" value={unitCost} onChange={e => setUnitCost(e.target.value)} /></label>}
        <label className="full-width">{tr("سبب التسوية")}<input required minLength={5} maxLength={500} value={reason} onChange={e => setReason(e.target.value)} /></label>
        <button disabled={saving || !warehouseId || !itemId || !companyId}>{tr("حفظ كمسودة")}</button>
      </form>
      <p className="muted">{tr("طريقة التكلفة: المتوسط المرجح المتحرك لكل صنف ومخزن. إيصالات المخزون تتطلب تكلفة وحدة. بعد اعتماد التسوية أنشئ مسودة القيد، ثم اعتمدها ورحّلها من دفتر اليومية، وبعدها رحّل حركة المخزون. لا تتغير الكمية أو القيمة قبل اكتمال الخطوات.")}</p>
    </section>
    <section className="panel">
      <h2>{tr("أرصدة الكميات المُرحّلة")}</h2>
      <div className="table-wrap"><table><thead><tr><th>{tr("المخزن")}</th><th>{tr("الصنف")}</th><th>{tr("الكمية المتاحة")}</th><th>{tr("متوسط التكلفة")}</th><th>{tr("قيمة المخزون")}</th></tr></thead><tbody>
        {onHand.map((row, i) => <tr key={row.warehouse_id + row.item_id + i}><td>{warehouseById(row.warehouse_id)?.name || row.warehouse_id}</td><td>{itemById(row.item_id)?.name || row.item_id}</td><td>{quantity(row.quantity_on_hand)}</td><td>{quantity(row.weighted_average_unit_cost)}</td><td>{quantity(row.inventory_value)}</td></tr>)}
        {!onHand.length && <tr><td colSpan={5}>{tr("لا توجد حركات مخزون مُرحّلة بعد.")}</td></tr>}
      </tbody></table></div>
    </section>
    <section className="panel">
      <h2>{tr("سجل تسويات المخزون")}</h2>
      <div className="table-wrap"><table><thead><tr><th>{tr("المستند")}</th><th>{tr("التاريخ")}</th><th>{tr("المخزن")}</th><th>{tr("السطور")}</th><th>{tr("الحالة")}</th><th>{tr("الإجراء")}</th></tr></thead><tbody>
        {adjustments.map(a => <tr key={a.id}>
          <td>{a.adjustment_number}<small>{a.reason}</small></td><td>{a.adjustment_date}</td><td>{warehouseById(a.warehouse_id)?.name || a.warehouse_id}</td>
          <td>{(a.inventory_adjustment_lines || []).map(l => <div key={l.id}>{itemById(l.item_id)?.name || l.item_id}: {l.movement_type === "receipt" ? "+" : "−"}{quantity(l.quantity)}</div>)}</td>
          <td>{a.status === "draft" ? tr("مسودة") : a.status === "approved" ? tr("معتمدة") : tr("مُرحّلة")}</td>
          <td>{a.status === "draft" && <button disabled={saving} onClick={() => void transition(a.id, "approve")}>{tr("اعتماد")}</button>}{a.status === "approved" && !a.journal_entry_id && <button disabled={saving} onClick={() => void transition(a.id, "journal")}>{tr("إنشاء قيد")}</button>}{a.status === "approved" && a.journal_entry_id && <><small>{tr("قيد اليومية: ")}{a.journal_entry_id} — {a.journal_entries?.status === "posted" ? tr("مُرحّل") : tr("غير مُرحّل")}</small><button disabled={saving || a.journal_entries?.status !== "posted"} onClick={() => void transition(a.id, "post")}>{tr("ترحيل المخزون")}</button>{a.journal_entries?.status !== "posted" && <small>{tr("يجب اعتماد قيد اليومية وترحيله أولاً.")}</small>}</>}</td>
        </tr>)}
        {!adjustments.length && <tr><td colSpan={6}>{tr("لا توجد تسويات مسجلة.")}</td></tr>}
      </tbody></table></div>
    </section>
  </main>;
}
