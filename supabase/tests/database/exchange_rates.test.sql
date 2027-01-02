-- Foreign currency bill, payments, gains and losses.
begin;
select plan(14);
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
select pg_temp.act_as(2);
select throws_ok($$select * from public.approve_commercial_invoice('20000000-0000-4000-8000-00000000e001',(select id from public.commercial_invoices where document_number='B-1'))$$,'22023','Set the exchange rate before approval','a foreign bill needs a rate before approval');
select pg_temp.act_as(3);
select is(public.set_document_exchange_rate('20000000-0000-4000-8000-00000000e001','invoice',(select id from public.commercial_invoices where document_number='B-1'),50),50::numeric,'the draft takes a rate');
select pg_temp.act_as(2);
select * from public.approve_commercial_invoice('20000000-0000-4000-8000-00000000e001',(select id from public.commercial_invoices where document_number='B-1'));
select pg_temp.act_as(3);
select throws_ok($$select public.set_document_exchange_rate('20000000-0000-4000-8000-00000000e001','invoice',(select id from public.commercial_invoices where document_number='B-1'),60)$$,'22023','Only draft foreign currency documents take a rate','the rate is fixed after approval');
select * from public.create_commercial_invoice_journal_draft('20000000-0000-4000-8000-00000000e001',(select id from public.commercial_invoices where document_number='B-1'));
select pg_temp.post((select journal_entry_id from public.commercial_invoices where document_number='B-1'));
select is((select coalesce(sum(l.debit-l.credit),0) from public.journal_entry_lines l join public.journal_entries j on j.id=l.journal_entry_id join public.accounts a on a.id=l.account_id where j.status='posted' and a.code='2100'),-5000::numeric,'the ledger holds the bill in base currency');
select is((select outstanding_amount from public.commercial_invoice_balances),100::numeric,'the subledger stays in document currency');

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
select throws_ok($$select pg_temp.journal(current_setting('test.pay')::uuid)$$,'22023','Set the exchange gain and loss accounts first','a difference needs its accounts');
select throws_ok($$select public.set_company_fx_accounts('20000000-0000-4000-8000-00000000e001','30000000-0000-4000-8000-00000000e005','30000000-0000-4000-8000-00000000e004')$$,'22023',null,'gain and loss accounts are type checked');
select public.set_company_fx_accounts('20000000-0000-4000-8000-00000000e001','30000000-0000-4000-8000-00000000e004','30000000-0000-4000-8000-00000000e005');
select is(pg_temp.post(pg_temp.journal(current_setting('test.pay')::uuid)),'posted','the payment with a loss posts');
select is((select coalesce(sum(l.debit-l.credit),0) from public.journal_entry_lines l join public.journal_entries j on j.id=l.journal_entry_id join public.accounts a on a.id=l.account_id where j.status='posted' and a.code='6900'),80::numeric,'paying at a higher rate is a loss');
select is(pg_temp.post(pg_temp.journal(pg_temp.settle('P-2',60,49))),'posted','the payment with a gain posts');
select is((select coalesce(sum(l.debit-l.credit),0) from public.journal_entry_lines l join public.journal_entries j on j.id=l.journal_entry_id join public.accounts a on a.id=l.account_id where j.status='posted' and a.code='4900'),-60::numeric,'paying at a lower rate is a gain');
select is((select coalesce(sum(l.debit-l.credit),0) from public.journal_entry_lines l join public.journal_entries j on j.id=l.journal_entry_id join public.accounts a on a.id=l.account_id where j.status='posted' and a.code='2100'),0::numeric,'full settlement clears the payable exactly');
select pg_temp.act_as(4);
select throws_ok($$select public.set_company_fx_accounts('20000000-0000-4000-8000-00000000e001','30000000-0000-4000-8000-00000000e004','30000000-0000-4000-8000-00000000e005')$$,'42501',null,'another tenant cannot configure accounts');
select is((select count(*)::int from public.get_foreign_currency_drafts('20000000-0000-4000-8000-00000000e001')),0,'another tenant sees no drafts');
select * from finish();
rollback;
