-- A purchase bill followed to supplier payment, aging, payment reversal and isolation.
begin;
select plan(15);
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
select ('00000000-0000-4000-8000-00000000f00'||n)::uuid,'authenticated','authenticated','buy-'||n||'@example.invalid','',now(),now(),now()
from generate_series(1,4) n;
insert into public.organizations(id,name) values
 ('10000000-0000-4000-8000-00000000f001','Purchase tenant'),('10000000-0000-4000-8000-00000000f002','Purchase other');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-00000000f001','00000000-0000-4000-8000-00000000f001','admin'),
 ('10000000-0000-4000-8000-00000000f001','00000000-0000-4000-8000-00000000f002','approver'),
 ('10000000-0000-4000-8000-00000000f001','00000000-0000-4000-8000-00000000f003','accountant'),
 ('10000000-0000-4000-8000-00000000f002','00000000-0000-4000-8000-00000000f004','owner');
insert into public.companies(id,organization_id,legal_name) values
 ('20000000-0000-4000-8000-00000000f001','10000000-0000-4000-8000-00000000f001','Purchase company');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status) values
 ('25000000-0000-4000-8000-00000000f001','10000000-0000-4000-8000-00000000f001','20000000-0000-4000-8000-00000000f001','FY 2026','2026-01-01','2026-12-31','open');
insert into public.accounts(id,organization_id,company_id,code,name,account_type,is_cash_bank)
select ('30000000-0000-4000-8000-00000000f00'||n)::uuid,'10000000-0000-4000-8000-00000000f001','20000000-0000-4000-8000-00000000f001',code,name,type,bank
from (values (1,'1000','Bank','asset',true),(2,'2100','Payable','liability',false),(3,'5100','Expense','expense',false)) v(n,code,name,type,bank);
insert into public.business_partners(id,organization_id,company_id,partner_code,partner_type,legal_name,currency) values
 ('40000000-0000-4000-8000-00000000f001','10000000-0000-4000-8000-00000000f001','20000000-0000-4000-8000-00000000f001','S-1','supplier','Supplier','EGP');
create function pg_temp.act_as(n int) returns text language sql as $$
 select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-00000000f00'||n,true);
 select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-00000000f00'||n||'","role":"authenticated"}',true);
$$;
-- Independent approval then posting of any journal draft.
create function pg_temp.post(entry uuid) returns text language plpgsql as $$
begin
  perform pg_temp.act_as(2);
  perform * from public.approve_journal_entry('20000000-0000-4000-8000-00000000f001',entry);
  perform pg_temp.act_as(3);
  return (select status from public.post_journal_entry('20000000-0000-4000-8000-00000000f001',entry));
end $$;
create function pg_temp.pay(num text, amount numeric) returns uuid language sql as $$
 select payment_id from public.create_commercial_payment('10000000-0000-4000-8000-00000000f001','20000000-0000-4000-8000-00000000f001',
  '40000000-0000-4000-8000-00000000f001','supplier_payment',num,'2026-06-15','EGP',amount,'30000000-0000-4000-8000-00000000f001',
  jsonb_build_array(jsonb_build_object('invoice_id',(select id from public.commercial_invoices where document_number='B-1'),'amount',amount)));
$$;
set local role authenticated;
select set_config('request.jwt.claim.role','authenticated',true);

select pg_temp.act_as(1);
select * from public.set_business_partner_control_accounts('10000000-0000-4000-8000-00000000f001','20000000-0000-4000-8000-00000000f001',
 '40000000-0000-4000-8000-00000000f001',null,'30000000-0000-4000-8000-00000000f002');
select * from public.create_commercial_invoice_draft('10000000-0000-4000-8000-00000000f001','20000000-0000-4000-8000-00000000f001',
 '40000000-0000-4000-8000-00000000f001','purchase_bill','B-1','2026-06-01',null,'EGP',
 '[{"account_id":"30000000-0000-4000-8000-00000000f003","description":"Rent","quantity":"1","unit_price":"1000","line_total":"1000"}]'::jsonb);
select pg_temp.act_as(2);
select * from public.approve_commercial_invoice('20000000-0000-4000-8000-00000000f001',(select id from public.commercial_invoices where document_number='B-1'));
select pg_temp.act_as(3);
select * from public.create_commercial_invoice_journal_draft('20000000-0000-4000-8000-00000000f001',(select id from public.commercial_invoices where document_number='B-1'));
select throws_ok($$select pg_temp.pay('P-EARLY',100)$$,'22023',null,'an unposted bill cannot be paid');
select is(pg_temp.post((select journal_entry_id from public.commercial_invoices where document_number='B-1')),'posted','bill journal is posted');
select is((select outstanding_amount from public.commercial_invoice_balances),1000::numeric,'the full bill is outstanding');
select is((select total_outstanding from public.commercial_invoice_aging),1000::numeric,'aging agrees with the balance');

select set_config('test.pay',pg_temp.pay('P-1',400)::text,true);
select throws_ok($$select pg_temp.pay('P-OVER',601)$$,'22023',null,'reserved amounts cannot be paid twice');
select pg_temp.act_as(2);
select is((select status from public.approve_commercial_payment('20000000-0000-4000-8000-00000000f001',current_setting('test.pay')::uuid)),'approved','payment is independently approved');
select pg_temp.act_as(3);
select set_config('test.entry',(select journal_entry_id::text from public.create_commercial_payment_journal_draft('20000000-0000-4000-8000-00000000f001',current_setting('test.pay')::uuid)),true);
select is((select outstanding_amount from public.commercial_invoice_balances),1000::numeric,'an unposted payment does not reduce the balance');
select is(pg_temp.post(current_setting('test.entry')::uuid),'posted','payment journal is posted');
select is((select outstanding_amount from public.commercial_invoice_balances),600::numeric,'the posted payment reduces the balance');
select is((select amount from public.get_balance_sheet('20000000-0000-4000-8000-00000000f001','2026-12-31') where account_code='2100'),600::numeric,'the payable ledger agrees with the subledger');

select set_config('test.rev',(select reversal_journal_entry_id::text from public.create_commercial_payment_reversal('20000000-0000-4000-8000-00000000f001',
 current_setting('test.pay')::uuid,'25000000-0000-4000-8000-00000000f001','2026-06-20')),true);
select is((select outstanding_amount from public.commercial_invoice_balances),600::numeric,'an unposted reversal changes nothing');
select is(pg_temp.post(current_setting('test.rev')::uuid),'posted','payment reversal is posted');
select is((select outstanding_amount from public.commercial_invoice_balances),1000::numeric,'reversal releases the settlement');
select is((select amount from public.get_balance_sheet('20000000-0000-4000-8000-00000000f001','2026-12-31') where account_code='2100'),1000::numeric,'the payable ledger is restored');

select pg_temp.act_as(4);
select is((select count(*)::int from public.commercial_invoice_balances)+(select count(*)::int from public.commercial_invoice_aging)+(select count(*)::int from public.commercial_payments),0,'another tenant sees no balances, aging or payments');
select * from finish();
rollback;
