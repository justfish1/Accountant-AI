-- Period-end revaluation of an open foreign bill.
begin;
select plan(6);
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
select ('00000000-0000-4000-8000-00000000e00'||n)::uuid,'authenticated','authenticated','fx-'||n||'@example.invalid','',now(),now(),now()
from generate_series(1,4) n;
insert into public.organizations(id,name) values
 ('10000000-0000-4000-8000-00000000e001','Purchase tenant'),('10000000-0000-4000-8000-00000000e002','Purchase other');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-00000000e001','00000000-0000-4000-8000-00000000e001','admin'),
 ('10000000-0000-4000-8000-00000000e001','00000000-0000-4000-8000-00000000e002','approver'),
 ('10000000-0000-4000-8000-00000000e001','00000000-0000-4000-8000-00000000e003','accountant'),
 ('10000000-0000-4000-8000-00000000e002','00000000-0000-4000-8000-00000000e004','owner');
insert into public.companies(id,organization_id,legal_name) values
 ('20000000-0000-4000-8000-00000000e001','10000000-0000-4000-8000-00000000e001','Purchase company');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status) values
 ('25000000-0000-4000-8000-00000000e001','10000000-0000-4000-8000-00000000e001','20000000-0000-4000-8000-00000000e001','FY 2026','2026-01-01','2026-12-31','open');
insert into public.accounts(id,organization_id,company_id,code,name,account_type,is_cash_bank)
select ('30000000-0000-4000-8000-00000000e00'||n)::uuid,'10000000-0000-4000-8000-00000000e001','20000000-0000-4000-8000-00000000e001',code,name,type,bank
from (values (1,'1000','Bank','asset',true),(2,'2100','Payable','liability',false),(3,'5100','Expense','expense',false),(4,'4900','FX gain','revenue',false),(5,'6900','FX loss','expense',false)) v(n,code,name,type,bank);
insert into public.business_partners(id,organization_id,company_id,partner_code,partner_type,legal_name,currency) values
 ('40000000-0000-4000-8000-00000000e001','10000000-0000-4000-8000-00000000e001','20000000-0000-4000-8000-00000000e001','S-1','supplier','Supplier','USD');
create function pg_temp.act_as(n int) returns text language sql as $$
 select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-00000000e00'||n,true);
 select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-00000000e00'||n||'","role":"authenticated"}',true);
$$;
-- Independent approval then posting of any journal draft.
create function pg_temp.post(entry uuid) returns text language plpgsql as $$
begin
  perform pg_temp.act_as(2);
  perform * from public.approve_journal_entry('20000000-0000-4000-8000-00000000e001',entry);
  perform pg_temp.act_as(3);
  return (select status from public.post_journal_entry('20000000-0000-4000-8000-00000000e001',entry));
end $$;
create function pg_temp.pay(num text, amount numeric) returns uuid language sql as $$
 select payment_id from public.create_commercial_payment('10000000-0000-4000-8000-00000000e001','20000000-0000-4000-8000-00000000e001',
  '40000000-0000-4000-8000-00000000e001','supplier_payment',num,'2026-06-15','USD',amount,'30000000-0000-4000-8000-00000000e001',
  jsonb_build_array(jsonb_build_object('invoice_id',(select id from public.commercial_invoices where document_number='B-1'),'amount',amount)));
$$;
set local role authenticated;
select set_config('request.jwt.claim.role','authenticated',true);

select pg_temp.act_as(1);
select * from public.set_business_partner_control_accounts('10000000-0000-4000-8000-00000000e001','20000000-0000-4000-8000-00000000e001',
 '40000000-0000-4000-8000-00000000e001',null,'30000000-0000-4000-8000-00000000e002');
select * from public.create_commercial_invoice_draft('10000000-0000-4000-8000-00000000e001','20000000-0000-4000-8000-00000000e001',
 '40000000-0000-4000-8000-00000000e001','purchase_bill','B-1','2026-06-01',null,'USD',
 '[{"account_id":"30000000-0000-4000-8000-00000000e003","description":"Rent","quantity":"1","unit_price":"100","line_total":"100"}]'::jsonb);
select pg_temp.act_as(3);
select public.set_document_exchange_rate('20000000-0000-4000-8000-00000000e001','invoice',(select id from public.commercial_invoices where document_number='B-1'),50);
select pg_temp.act_as(2);
select * from public.approve_commercial_invoice('20000000-0000-4000-8000-00000000e001',(select id from public.commercial_invoices where document_number='B-1'));
select pg_temp.act_as(3);
select * from public.create_commercial_invoice_journal_draft('20000000-0000-4000-8000-00000000e001',(select id from public.commercial_invoices where document_number='B-1'));
select pg_temp.post((select journal_entry_id from public.commercial_invoices where document_number='B-1'));

create function pg_temp.settle(num text, amount numeric, rate numeric) returns uuid language plpgsql as $$
declare v_payment uuid;
begin
  v_payment:=pg_temp.pay(num,amount);
  perform public.set_document_exchange_rate('20000000-0000-4000-8000-00000000e001','payment',v_payment,rate);
  perform pg_temp.act_as(2);
  perform * from public.approve_commercial_payment('20000000-0000-4000-8000-00000000e001',v_payment);
  perform pg_temp.act_as(3);
  return v_payment;
end $$;
create function pg_temp.journal(payment uuid) returns uuid language sql as $$
 select journal_entry_id from public.create_commercial_payment_journal_draft('20000000-0000-4000-8000-00000000e001',payment);
$$;
select set_config('test.pay',pg_temp.settle('P-1',40,52)::text,true);
select public.set_company_fx_accounts('20000000-0000-4000-8000-00000000e001','30000000-0000-4000-8000-00000000e004','30000000-0000-4000-8000-00000000e005');
select pg_temp.post(pg_temp.journal(current_setting('test.pay')::uuid));
select throws_ok($$select public.create_fx_revaluation('20000000-0000-4000-8000-00000000e001','2026-06-30','{"EUR":"60"}')$$,'22023','A closing rate is missing for an open currency','every open currency needs a rate');
select public.create_fx_revaluation('20000000-0000-4000-8000-00000000e001','2026-06-30','{"USD":"55"}');
select is((select coalesce(sum(l.debit),0) from public.journal_entry_lines l join public.fx_revaluations f on f.journal_entry_id=l.journal_entry_id),300::numeric,'only the open part is revalued');
select is((select l.credit from public.journal_entry_lines l join public.fx_revaluations f on f.journal_entry_id=l.journal_entry_id join public.accounts a on a.id=l.account_id where a.code='2100'),300::numeric,'a higher rate raises the payable');
select is(pg_temp.post((select journal_entry_id from public.fx_revaluations)),'posted','the revaluation posts');
select pg_temp.act_as(3);
select throws_ok($$select public.create_fx_revaluation('20000000-0000-4000-8000-00000000e001','2026-06-30','{"USD":"56"}')$$,'22023','A revaluation already exists for this date','a date is revalued once');
select pg_temp.act_as(4);
select throws_ok($$select public.create_fx_revaluation('20000000-0000-4000-8000-00000000e001','2026-06-30','{"USD":"55"}')$$,'42501','Accounting access required','another tenant cannot revalue');
select * from finish();
rollback;
