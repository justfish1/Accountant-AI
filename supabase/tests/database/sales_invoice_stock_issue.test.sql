-- Sales invoice to stock issue to cost of goods sold.
begin;
select plan(9);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-0000000000a1','authenticated','authenticated','stock-issue-admin@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-0000000000a2','authenticated','authenticated','stock-issue-approver@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-0000000000a3','authenticated','authenticated','stock-issue-other-tenant@example.invalid','',now(),now(),now());
insert into public.organizations(id,name) values
 ('10000000-0000-4000-8000-0000000000a1','Stock issue tenant A'),
 ('10000000-0000-4000-8000-0000000000a3','Stock issue tenant B');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-0000000000a1','00000000-0000-4000-8000-0000000000a1','admin'),
 ('10000000-0000-4000-8000-0000000000a1','00000000-0000-4000-8000-0000000000a2','approver'),
 ('10000000-0000-4000-8000-0000000000a3','00000000-0000-4000-8000-0000000000a3','owner');
insert into public.companies(id,organization_id,legal_name) values
 ('20000000-0000-4000-8000-0000000000a1','10000000-0000-4000-8000-0000000000a1','Stock issue company A'),
 ('20000000-0000-4000-8000-0000000000a3','10000000-0000-4000-8000-0000000000a3','Stock issue company B');

insert into public.accounts(id,organization_id,company_id,code,name,account_type) values
 ('30000000-0000-4000-8000-0000000000a1','10000000-0000-4000-8000-0000000000a1','20000000-0000-4000-8000-0000000000a1','1300','Inventory asset','asset'),
 ('30000000-0000-4000-8000-0000000000a2','10000000-0000-4000-8000-0000000000a1','20000000-0000-4000-8000-0000000000a1','5100','Cost of goods sold','expense'),
 ('30000000-0000-4000-8000-0000000000a3','10000000-0000-4000-8000-0000000000a1','20000000-0000-4000-8000-0000000000a1','2100','Receipt clearing','liability');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status)
values ('25000000-0000-4000-8000-0000000000a1','10000000-0000-4000-8000-0000000000a1','20000000-0000-4000-8000-0000000000a1','FY2026','2026-01-01','2026-12-31','open');

create or replace procedure pg_temp.post_costed_inventory_adjustment(p_company_id uuid,p_adjustment_id uuid,p_post_stock boolean default true)
language plpgsql
as $test$
declare v_journal uuid;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-0000000000a2',true);
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-0000000000a2","role":"authenticated"}',true);
 perform public.approve_inventory_adjustment(p_company_id,p_adjustment_id);
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-0000000000a1',true);
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-0000000000a1","role":"authenticated"}',true);
 select journal_entry_id into v_journal
 from public.create_inventory_adjustment_journal(p_company_id,p_adjustment_id);
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-0000000000a2',true);
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-0000000000a2","role":"authenticated"}',true);
 perform public.approve_journal_entry(p_company_id,v_journal);
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-0000000000a1',true);
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-0000000000a1","role":"authenticated"}',true);
 perform public.post_journal_entry(p_company_id,v_journal);
 if p_post_stock then perform public.post_inventory_adjustment(p_company_id,p_adjustment_id); end if;
end;
$test$;

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-0000000000a1',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-0000000000a1","role":"authenticated"}',true);

reset role;
insert into public.accounts(id,organization_id,company_id,code,name,account_type) values
 ('30000000-0000-4000-8000-0000000000a4','10000000-0000-4000-8000-0000000000a1','20000000-0000-4000-8000-0000000000a1','1100','Receivable','asset'),
 ('30000000-0000-4000-8000-0000000000a5','10000000-0000-4000-8000-0000000000a1','20000000-0000-4000-8000-0000000000a1','4100','Sales','revenue');
insert into public.business_partners(id,organization_id,company_id,partner_code,partner_type,legal_name,currency,created_by) values
 ('40000000-0000-4000-8000-0000000000a1','10000000-0000-4000-8000-0000000000a1','20000000-0000-4000-8000-0000000000a1','C-1','customer','Buyer','EGP','00000000-0000-4000-8000-0000000000a1');
set local role authenticated;
create function pg_temp.act_as(n text) returns text language sql as $$
 select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-0000000000'||n,true);
 select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-0000000000'||n||'","role":"authenticated"}',true);
$$;
select set_config('test.item',(select item_id::text from public.create_inventory_item('10000000-0000-4000-8000-0000000000a1','20000000-0000-4000-8000-0000000000a1',
 'SKU-1','Item','pcs','30000000-0000-4000-8000-0000000000a1','30000000-0000-4000-8000-0000000000a2','30000000-0000-4000-8000-0000000000a3')),true);
select set_config('test.wh',(select warehouse_id::text from public.create_inventory_warehouse('10000000-0000-4000-8000-0000000000a1','20000000-0000-4000-8000-0000000000a1','WH-1','Main')),true);
select set_config('test.receipt',(select adjustment_id::text from public.create_inventory_adjustment('10000000-0000-4000-8000-0000000000a1','20000000-0000-4000-8000-0000000000a1',
 current_setting('test.wh')::uuid,'REC-1','2026-06-01','Opening receipt',jsonb_build_array(jsonb_build_object('item_id',current_setting('test.item'),'movement_type','receipt','quantity','10','unit_cost','4.25')))),true);
call pg_temp.post_costed_inventory_adjustment('20000000-0000-4000-8000-0000000000a1',current_setting('test.receipt')::uuid);
select pg_temp.act_as('a1');
select * from public.set_business_partner_control_accounts('10000000-0000-4000-8000-0000000000a1','20000000-0000-4000-8000-0000000000a1','40000000-0000-4000-8000-0000000000a1','30000000-0000-4000-8000-0000000000a4',null);
select set_config('test.inv',(select invoice_id::text from public.create_commercial_invoice_draft('10000000-0000-4000-8000-0000000000a1','20000000-0000-4000-8000-0000000000a1',
 '40000000-0000-4000-8000-0000000000a1','sales_invoice','S-1','2026-06-05',null,'EGP',
 '[{"account_id":"30000000-0000-4000-8000-0000000000a5","description":"Goods","quantity":"4","unit_price":"10","line_total":"40"}]'::jsonb)),true);
create function pg_temp.issue(num text, on_date date, qty text) returns uuid language sql as $$
 select public.create_sales_invoice_stock_issue('20000000-0000-4000-8000-0000000000a1',current_setting('test.inv')::uuid,current_setting('test.wh')::uuid,
  num,on_date,jsonb_build_array(jsonb_build_object('item_id',current_setting('test.item'),'quantity',qty,'movement_type','receipt')));
$$;
select throws_ok($$select pg_temp.issue('ISS-0','2026-06-05','4')$$,'22023','Stock can only be issued for an approved sales invoice','a draft invoice cannot issue stock');
select pg_temp.act_as('a2');
select * from public.approve_commercial_invoice('20000000-0000-4000-8000-0000000000a1',current_setting('test.inv')::uuid);
select pg_temp.act_as('a1');
select throws_ok($$select pg_temp.issue('ISS-0','2026-06-04','4')$$,'22023','Issue date cannot be before the invoice date','issue cannot predate the sale');
select set_config('test.issue',pg_temp.issue('ISS-1','2026-06-05','4')::text,true);
select is((select status from public.inventory_adjustments where id=current_setting('test.issue')::uuid),'draft','the issue starts as a draft');
select is((select movement_type from public.inventory_adjustment_lines where adjustment_id=current_setting('test.issue')::uuid),'issue','a caller cannot turn it into a receipt');
call pg_temp.post_costed_inventory_adjustment('20000000-0000-4000-8000-0000000000a1',current_setting('test.issue')::uuid);
select pg_temp.act_as('a1');
select is((select quantity_on_hand from public.inventory_on_hand where item_id=current_setting('test.item')::uuid),6::numeric,'stock is reduced');
select is((select amount from public.get_income_statement('20000000-0000-4000-8000-0000000000a1','2026-01-01','2026-12-31') where account_code='5100'),17::numeric,'cost of goods sold uses the weighted average');
select is((select count(*)::int from public.commercial_invoice_stock_issues where invoice_id=current_setting('test.inv')::uuid),1,'the issue is traceable to the invoice');
select pg_temp.act_as('a3');
select is((select count(*)::int from public.commercial_invoice_stock_issues),0,'another tenant sees no links');
select throws_ok($$select pg_temp.issue('ISS-2','2026-06-05','1')$$,'42501',null,'another tenant cannot issue against the invoice');
select * from finish();
rollback;
