begin;
select plan(18);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000091','authenticated','authenticated','inventory-auth-admin@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000092','authenticated','authenticated','inventory-auth-approver@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000093','authenticated','authenticated','inventory-auth-other@example.invalid','',now(),now(),now());

insert into public.organizations(id,name) values
 ('10000000-0000-4000-8000-000000000091','Inventory authorization tenant A'),
 ('10000000-0000-4000-8000-000000000092','Inventory authorization tenant B');

insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-000000000091','00000000-0000-4000-8000-000000000091','admin'),
 ('10000000-0000-4000-8000-000000000091','00000000-0000-4000-8000-000000000092','approver'),
 ('10000000-0000-4000-8000-000000000092','00000000-0000-4000-8000-000000000093','owner');

insert into public.companies(id,organization_id,legal_name) values
 ('20000000-0000-4000-8000-000000000091','10000000-0000-4000-8000-000000000091','Inventory authorization company A'),
 ('20000000-0000-4000-8000-000000000092','10000000-0000-4000-8000-000000000092','Inventory authorization company B');

insert into public.accounts(id,organization_id,company_id,code,name,account_type) values
 ('30000000-0000-4000-8000-000000000091','10000000-0000-4000-8000-000000000091','20000000-0000-4000-8000-000000000091','1300','Inventory asset','asset'),
 ('30000000-0000-4000-8000-000000000092','10000000-0000-4000-8000-000000000091','20000000-0000-4000-8000-000000000091','5100','Cost of goods sold','expense'),
 ('30000000-0000-4000-8000-000000000093','10000000-0000-4000-8000-000000000091','20000000-0000-4000-8000-000000000091','2100','Receipt clearing','liability');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status)
values ('25000000-0000-4000-8000-000000000091','10000000-0000-4000-8000-000000000091','20000000-0000-4000-8000-000000000091','FY2026','2026-01-01','2026-12-31','open');

create or replace procedure pg_temp.post_costed_inventory_adjustment(p_company_id uuid,p_adjustment_id uuid)
language plpgsql
as $test$
declare v_journal uuid;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000092',true);
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000092","role":"authenticated"}',true);
 perform public.approve_inventory_adjustment(p_company_id,p_adjustment_id);
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000091',true);
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000091","role":"authenticated"}',true);
 select journal_entry_id into v_journal
 from public.create_inventory_adjustment_journal(p_company_id,p_adjustment_id);
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000092',true);
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000092","role":"authenticated"}',true);
 perform public.approve_journal_entry(p_company_id,v_journal);
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000091',true);
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000091","role":"authenticated"}',true);
 perform public.post_journal_entry(p_company_id,v_journal);
 perform public.post_inventory_adjustment(p_company_id,p_adjustment_id);
end;
$test$;

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000091',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000091","role":"authenticated"}',true);

select set_config('test.item_id',(select item_id::text from public.create_inventory_item(
 '10000000-0000-4000-8000-000000000091','20000000-0000-4000-8000-000000000091',
 'SKU-AUTH-1','Authorization test item','pcs','30000000-0000-4000-8000-000000000091','30000000-0000-4000-8000-000000000092','30000000-0000-4000-8000-000000000093')),true);
select is((select count(*)::integer from public.inventory_items
 where id=current_setting('test.item_id')::uuid),1,'authorized tenant creates its inventory item');

select set_config('test.warehouse_id',(select warehouse_id::text from public.create_inventory_warehouse(
 '10000000-0000-4000-8000-000000000091','20000000-0000-4000-8000-000000000091',
 'WH-AUTH-1','Authorization test warehouse')),true);
select is((select count(*)::integer from public.inventory_warehouses
 where id=current_setting('test.warehouse_id')::uuid),1,'authorized tenant creates its warehouse');

select set_config('test.receipt_id',(select adjustment_id::text from public.create_inventory_adjustment(
 '10000000-0000-4000-8000-000000000091','20000000-0000-4000-8000-000000000091',
 current_setting('test.warehouse_id')::uuid,'AUTH-REC-001','2026-06-01','Authorization test stock receipt',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
  'item_id',current_setting('test.item_id'),'movement_type','receipt','quantity','5','unit_cost','4.25')))),true);
select is((select status from public.inventory_adjustments
 where id=current_setting('test.receipt_id')::uuid),'draft','source receipt starts as a draft');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000092',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000092","role":"authenticated"}',true);
select is((select status from public.approve_inventory_adjustment(
 '20000000-0000-4000-8000-000000000091',current_setting('test.receipt_id')::uuid)),
 'approved','independent approver approves source receipt');

call pg_temp.post_costed_inventory_adjustment('20000000-0000-4000-8000-000000000091',current_setting('test.receipt_id')::uuid);
select is((select status from public.inventory_adjustments where id=current_setting('test.receipt_id')::uuid),'posted','authorized accountant posts source receipt and linked journal');

-- An owner in a different organization must not create a reversal for this tenant.
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000093',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000093","role":"authenticated"}',true);
select throws_ok(
 $$select * from public.create_inventory_adjustment_reversal(
  '20000000-0000-4000-8000-000000000091',current_setting('test.receipt_id')::uuid,
  'AUTH-REC-CROSS-1','2026-06-02','Cross-tenant reversal creation attempt')$$,
 '42501','Inventory reversal permission required',
 'cross-tenant owner cannot create a reversal');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000091',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000091","role":"authenticated"}',true);
select is((select count(*)::integer from public.inventory_adjustments
 where adjustment_number='AUTH-REC-CROSS-1'),0,
 'denied cross-tenant creation leaves no reversal adjustment behind');
select is((select status from public.inventory_adjustments
 where id=current_setting('test.receipt_id')::uuid),'posted',
 'denied cross-tenant creation leaves the posted source unchanged');
select set_config('test.reversal_id',r.reversal_adjustment_id::text,true)
from public.create_inventory_adjustment_reversal(
 '20000000-0000-4000-8000-000000000091',current_setting('test.receipt_id')::uuid,
 'AUTH-REC-REV-1','2026-06-02','Authorized reversal draft') r;
select is((select status from public.inventory_adjustments
 where id=current_setting('test.reversal_id')::uuid),'draft',
 'authorized reversal request creates a draft adjustment');

-- A foreign tenant owner cannot cancel another tenant's pending reversal.
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000093',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000093","role":"authenticated"}',true);
select throws_ok(
 $$select * from public.cancel_inventory_adjustment_reversal(
  '20000000-0000-4000-8000-000000000091',current_setting('test.receipt_id')::uuid)$$,
 '42501','Inventory reversal permission required',
 'cross-tenant owner cannot cancel a pending reversal');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000091',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000091","role":"authenticated"}',true);
select is((select count(*)::integer from public.audit_events
 where event_type='inventory.adjustment_reversal_draft_cancelled'
  and entity_id=current_setting('test.receipt_id')::uuid),0,
 'denied cross-tenant cancellation writes no audit event');
select is((select status from public.inventory_adjustments
 where id=current_setting('test.receipt_id')::uuid),'posted',
 'denied cross-tenant cancellation leaves the source posted');
select is((select status from public.inventory_adjustments
 where id=current_setting('test.reversal_id')::uuid),'draft',
 'denied cross-tenant cancellation leaves reversal draft unchanged');

select is((select status from public.cancel_inventory_adjustment_reversal(
 '20000000-0000-4000-8000-000000000091',current_setting('test.receipt_id')::uuid)),
 'cancelled','authorized tenant member can cancel its unposted reversal');

select is((select status from public.inventory_adjustments
 where id=current_setting('test.receipt_id')::uuid),'posted',
 'cancellation leaves the original posted adjustment unchanged');

select is((select count(*)::integer from public.inventory_adjustments
 where id=current_setting('test.reversal_id')::uuid),0,
 'cancellation removes only the unposted reversal adjustment');

select is((select count(*)::integer from public.audit_events
 where event_type='inventory.adjustment_reversal_draft_cancelled'
  and entity_id=current_setting('test.receipt_id')::uuid),1,
 'authorized reversal cancellation writes an audit event');

select is((select status from public.create_inventory_adjustment_reversal(
 '20000000-0000-4000-8000-000000000091',current_setting('test.receipt_id')::uuid,
 'AUTH-REC-REV-2','2026-06-03','Retry after cancelled reversal')),
 'reversal_draft_created','cancelled request releases original adjustment for a controlled retry');

select * from finish();
reset role;
rollback;
