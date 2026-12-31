begin;
select plan(26);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000071','authenticated','authenticated','inventory-admin@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000072','authenticated','authenticated','inventory-approver@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000073','authenticated','authenticated','inventory-other@example.invalid','',now(),now(),now());
insert into public.organizations(id,name) values
 ('10000000-0000-4000-8000-000000000071','Inventory tenant A'),
 ('10000000-0000-4000-8000-000000000072','Inventory tenant B');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-000000000071','00000000-0000-4000-8000-000000000071','admin'),
 ('10000000-0000-4000-8000-000000000071','00000000-0000-4000-8000-000000000072','approver'),
 ('10000000-0000-4000-8000-000000000072','00000000-0000-4000-8000-000000000073','owner');
insert into public.companies(id,organization_id,legal_name)
values ('20000000-0000-4000-8000-000000000071','10000000-0000-4000-8000-000000000071','Inventory company A'),
       ('20000000-0000-4000-8000-000000000072','10000000-0000-4000-8000-000000000072','Inventory company B');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status)
values ('25000000-0000-4000-8000-000000000071','10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','FY 2026','2026-01-01','2026-12-31','open');
insert into public.accounts(id,organization_id,company_id,code,name,account_type)
values
 ('30000000-0000-4000-8000-000000000071','10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','1400','Inventory','asset'),
 ('30000000-0000-4000-8000-000000000072','10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','5100','Cost of goods sold','expense'),
 ('30000000-0000-4000-8000-000000000073','10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','2100','Goods received clearing','liability');

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000071',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000071","role":"authenticated"}',true);

select set_config('test.item_id',(select item_id::text from public.create_inventory_item(
 '10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','SKU-001','Test item','pcs',
 '30000000-0000-4000-8000-000000000071','30000000-0000-4000-8000-000000000072','30000000-0000-4000-8000-000000000073')),true);
select set_config('test.warehouse_id',(select warehouse_id::text from public.create_inventory_warehouse(
 '10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','WH-01','Main warehouse')),true);

select is((select count(*)::integer from public.inventory_items where id=current_setting('test.item_id')::uuid),1,
 'authorized company administrator can create an inventory item');
select is((select count(*)::integer from public.inventory_warehouses where id=current_setting('test.warehouse_id')::uuid),1,
 'authorized company administrator can create a warehouse');

select set_config('test.adjustment_id',(select adjustment_id::text from public.create_inventory_adjustment(
 '10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071',
 current_setting('test.warehouse_id')::uuid,'ADJ-001','2026-06-01','Initial verified receipt',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
  'item_id',current_setting('test.item_id'),'movement_type','receipt','quantity','10','unit_cost','4.25')))),true);
select is((select status from public.inventory_adjustments where id=current_setting('test.adjustment_id')::uuid),'draft',
 'inventory adjustment is created as a draft with its lines');
select is((select count(*)::integer from public.inventory_adjustment_lines where adjustment_id=current_setting('test.adjustment_id')::uuid),1,
 'adjustment line is persisted atomically');

select throws_ok(
 $$select * from public.create_inventory_adjustment(
 '10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071',
 current_setting('test.warehouse_id')::uuid,'ADJ-DUP','2026-06-01','Duplicate item lines must be rejected',
 pg_catalog.jsonb_build_array(
  pg_catalog.jsonb_build_object('item_id',current_setting('test.item_id'),'movement_type','receipt','quantity','1','unit_cost','4.25'),
  pg_catalog.jsonb_build_object('item_id',current_setting('test.item_id'),'movement_type','issue','quantity','1')))$$,
 '22023','An inventory adjustment may contain each item only once',
 'database rejects duplicate item lines within one adjustment');

select throws_ok(
 $$select * from public.approve_inventory_adjustment('20000000-0000-4000-8000-000000000071',current_setting('test.adjustment_id')::uuid)$$,
 '42501','Adjustment creator cannot approve their own adjustment',
 'adjustment creator cannot self-approve');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000072',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000072","role":"authenticated"}',true);
select is((select status from public.approve_inventory_adjustment(
 '20000000-0000-4000-8000-000000000071',current_setting('test.adjustment_id')::uuid)),'approved',
 'separate approver can approve adjustment');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000071',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000071","role":"authenticated"}',true);
select set_config('test.journal_id',(select journal_entry_id::text from public.create_inventory_adjustment_journal(
 '20000000-0000-4000-8000-000000000071',current_setting('test.adjustment_id')::uuid)),true);
select is((select sum(debit) from public.journal_entry_lines
 where journal_entry_id=current_setting('test.journal_id')::uuid
 and account_id='30000000-0000-4000-8000-000000000071'),42.5::numeric,
 'receipt journal debits the mapped inventory asset account');
select is((select sum(credit) from public.journal_entry_lines
 where journal_entry_id=current_setting('test.journal_id')::uuid
 and account_id='30000000-0000-4000-8000-000000000073'),42.5::numeric,
 'receipt journal credits the mapped receipt clearing account');
select throws_ok(
 $$select * from public.post_inventory_adjustment('20000000-0000-4000-8000-000000000071',current_setting('test.adjustment_id')::uuid)$$,
 '22023','Linked inventory journal must be posted before stock posting',
 'stock posting is blocked while the linked journal remains a draft');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000072',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000072","role":"authenticated"}',true);
select * from public.approve_journal_entry('20000000-0000-4000-8000-000000000071',current_setting('test.journal_id')::uuid);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000071',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000071","role":"authenticated"}',true);
select * from public.post_journal_entry('20000000-0000-4000-8000-000000000071',current_setting('test.journal_id')::uuid);
select is((select status from public.post_inventory_adjustment(
 '20000000-0000-4000-8000-000000000071',current_setting('test.adjustment_id')::uuid)),'posted',
 'approved adjustment posts only after its linked GL journal posts');

select is((select quantity_on_hand from public.inventory_on_hand
 where company_id='20000000-0000-4000-8000-000000000071'
 and warehouse_id=current_setting('test.warehouse_id')::uuid
 and item_id=current_setting('test.item_id')::uuid),10::numeric,
 'on-hand quantity includes posted receipts only');
select is((select inventory_value from public.inventory_valuation
 where company_id='20000000-0000-4000-8000-000000000071'
 and warehouse_id=current_setting('test.warehouse_id')::uuid
 and item_id=current_setting('test.item_id')::uuid),42.5::numeric,
 'inventory valuation records receipt cost using moving weighted average');

select set_config('test.receipt2_adjustment_id',(select adjustment_id::text from public.create_inventory_adjustment(
 '10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071',
 current_setting('test.warehouse_id')::uuid,'ADJ-AVG','2026-06-02','Second receipt for weighted average test',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
  'item_id',current_setting('test.item_id'),'movement_type','receipt','quantity','10','unit_cost','5.75')))),true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000072',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000072","role":"authenticated"}',true);
select * from public.approve_inventory_adjustment(
 '20000000-0000-4000-8000-000000000071',current_setting('test.receipt2_adjustment_id')::uuid);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000071',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000071","role":"authenticated"}',true);
select set_config('test.receipt2_journal_id',(select journal_entry_id::text from public.create_inventory_adjustment_journal(
 '20000000-0000-4000-8000-000000000071',current_setting('test.receipt2_adjustment_id')::uuid)),true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000072',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000072","role":"authenticated"}',true);
select * from public.approve_journal_entry('20000000-0000-4000-8000-000000000071',current_setting('test.receipt2_journal_id')::uuid);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000071',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000071","role":"authenticated"}',true);
select * from public.post_journal_entry('20000000-0000-4000-8000-000000000071',current_setting('test.receipt2_journal_id')::uuid);
select * from public.post_inventory_adjustment('20000000-0000-4000-8000-000000000071',current_setting('test.receipt2_adjustment_id')::uuid);
select is((select weighted_average_unit_cost from public.inventory_valuation
 where company_id='20000000-0000-4000-8000-000000000071'
 and warehouse_id=current_setting('test.warehouse_id')::uuid
 and item_id=current_setting('test.item_id')::uuid),5::numeric,
 'moving weighted average recalculates to 5.00 after a second receipt at a different cost');

select set_config('test.valid_issue_adjustment_id',(select adjustment_id::text from public.create_inventory_adjustment(
 '10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071',
 current_setting('test.warehouse_id')::uuid,'ADJ-ISSUE','2026-06-03','Valid issue at moving average cost',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
  'item_id',current_setting('test.item_id'),'movement_type','issue','quantity','5')))),true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000072',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000072","role":"authenticated"}',true);
select * from public.approve_inventory_adjustment(
 '20000000-0000-4000-8000-000000000071',current_setting('test.valid_issue_adjustment_id')::uuid);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000071',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000071","role":"authenticated"}',true);
select set_config('test.valid_issue_journal_id',(select journal_entry_id::text from public.create_inventory_adjustment_journal(
 '20000000-0000-4000-8000-000000000071',current_setting('test.valid_issue_adjustment_id')::uuid)),true);
select is((select sum(debit) from public.journal_entry_lines
 where journal_entry_id=current_setting('test.valid_issue_journal_id')::uuid
 and account_id='30000000-0000-4000-8000-000000000072'),25::numeric,
 'issue journal debits COGS at the moving weighted average');
select is((select sum(credit) from public.journal_entry_lines
 where journal_entry_id=current_setting('test.valid_issue_journal_id')::uuid
 and account_id='30000000-0000-4000-8000-000000000071'),25::numeric,
 'issue journal credits inventory at the moving weighted average');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000072',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000072","role":"authenticated"}',true);
select * from public.approve_journal_entry('20000000-0000-4000-8000-000000000071',current_setting('test.valid_issue_journal_id')::uuid);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000071',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000071","role":"authenticated"}',true);
select * from public.post_journal_entry('20000000-0000-4000-8000-000000000071',current_setting('test.valid_issue_journal_id')::uuid);
select is((select status from public.post_inventory_adjustment(
 '20000000-0000-4000-8000-000000000071',current_setting('test.valid_issue_adjustment_id')::uuid)),'posted',
 'valid issue posts after its linked GL journal is posted');
select is((select quantity_on_hand from public.inventory_on_hand
 where company_id='20000000-0000-4000-8000-000000000071'
 and warehouse_id=current_setting('test.warehouse_id')::uuid
 and item_id=current_setting('test.item_id')::uuid),15::numeric,
 'valid issue reduces on-hand quantity from 20 to 15');
select is((select inventory_value from public.inventory_valuation
 where company_id='20000000-0000-4000-8000-000000000071'
 and warehouse_id=current_setting('test.warehouse_id')::uuid
 and item_id=current_setting('test.item_id')::uuid),75::numeric,
 'valid issue reduces inventory value by its moving-average cost');
select is((select weighted_average_unit_cost from public.inventory_valuation
 where company_id='20000000-0000-4000-8000-000000000071'
 and warehouse_id=current_setting('test.warehouse_id')::uuid
 and item_id=current_setting('test.item_id')::uuid),5::numeric,
 'moving weighted average remains stable after an issue');

select set_config('test.issue_adjustment_id',(select adjustment_id::text from public.create_inventory_adjustment(
 '10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071',
 current_setting('test.warehouse_id')::uuid,'ADJ-002','2026-06-02','Attempt to issue more stock than available',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
  'item_id',current_setting('test.item_id'),'movement_type','issue','quantity','16')))),true);
select is((select status from public.inventory_adjustments where id=current_setting('test.issue_adjustment_id')::uuid),'draft',
 'outbound quantity is captured in a draft before stock validation at posting');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000072',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000072","role":"authenticated"}',true);
select is((select status from public.approve_inventory_adjustment(
 '20000000-0000-4000-8000-000000000071',current_setting('test.issue_adjustment_id')::uuid)),'approved',
 'separate approver can approve outbound adjustment');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000071',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000071","role":"authenticated"}',true);
select throws_ok(
$$select * from public.create_inventory_adjustment_journal('20000000-0000-4000-8000-000000000071',current_setting('test.issue_adjustment_id')::uuid)$$,
 '22023','Insufficient valued on-hand stock for inventory issue',
 'costing an issue beyond available valued stock is rejected');

set local role service_role;
select throws_ok(
 $$update public.inventory_adjustments set reason='tampered posted record'
 where id=current_setting('test.adjustment_id')::uuid$$,
 '55000','Posted inventory adjustments are immutable',
 'posted adjustment records cannot be edited');
reset role;
set local role authenticated;

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000073',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000073","role":"authenticated"}',true);
select is((select count(*)::integer from public.inventory_items),0,
 'a member of another tenant cannot read inventory items');
select throws_ok(
 $$select * from public.create_inventory_warehouse(
 '10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','WH-X','Cross tenant')$$,
 '42501','Inventory permission required',
 'a member of another tenant cannot create inventory warehouses');

select * from finish();
reset role;
rollback;
