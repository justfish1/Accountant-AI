-- One sales invoice followed through the whole cycle: tax, independent approval,
-- journal posting, reports, controlled reversal and cross-tenant denial.
begin;
select plan(23);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
select ('00000000-0000-4000-8000-00000000c00'||n)::uuid,'authenticated','authenticated',
       'cycle-'||n||'@example.invalid','',now(),now(),now()
from generate_series(1,4) n;
insert into public.organizations(id,name) values
 ('10000000-0000-4000-8000-00000000c001','Cycle tenant'),
 ('10000000-0000-4000-8000-00000000c002','Other tenant');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-00000000c001','00000000-0000-4000-8000-00000000c001','admin'),
 ('10000000-0000-4000-8000-00000000c001','00000000-0000-4000-8000-00000000c002','approver'),
 ('10000000-0000-4000-8000-00000000c001','00000000-0000-4000-8000-00000000c003','accountant'),
 ('10000000-0000-4000-8000-00000000c002','00000000-0000-4000-8000-00000000c004','owner');
insert into public.companies(id,organization_id,legal_name) values
 ('20000000-0000-4000-8000-00000000c001','10000000-0000-4000-8000-00000000c001','Cycle company');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status) values
 ('25000000-0000-4000-8000-00000000c001','10000000-0000-4000-8000-00000000c001','20000000-0000-4000-8000-00000000c001','FY 2026','2026-01-01','2026-12-31','open');
insert into public.accounts(id,organization_id,company_id,code,name,account_type)
select ('30000000-0000-4000-8000-00000000c00'||n)::uuid,'10000000-0000-4000-8000-00000000c001','20000000-0000-4000-8000-00000000c001',code,name,type
from (values (1,'1100','Receivable','asset'),(2,'4100','Sales','revenue'),(3,'2200','Output VAT','liability'),(4,'1300','Input VAT','asset')) v(n,code,name,type);
insert into public.business_partners(id,organization_id,company_id,partner_code,partner_type,legal_name,currency) values
 ('40000000-0000-4000-8000-00000000c001','10000000-0000-4000-8000-00000000c001','20000000-0000-4000-8000-00000000c001','C-1','customer','Cycle customer','EGP');

-- Switches the simulated signed-in user (n = 1 admin, 2 approver, 3 accountant, 4 outsider).
create function pg_temp.act_as(n int) returns text language sql as $$
 select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-00000000c00'||n,true);
 select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-00000000c00'||n||'","role":"authenticated"}',true);
$$;
set local role authenticated;
select set_config('request.jwt.claim.role','authenticated',true);

select pg_temp.act_as(1);
select * from public.set_company_tax_code('10000000-0000-4000-8000-00000000c001','20000000-0000-4000-8000-00000000c001',null,
 'VAT14','Configured test VAT','both','standard',14,'30000000-0000-4000-8000-00000000c003','30000000-0000-4000-8000-00000000c004','2026-01-01',null,true);
select * from public.set_business_partner_control_accounts('10000000-0000-4000-8000-00000000c001','20000000-0000-4000-8000-00000000c001',
 '40000000-0000-4000-8000-00000000c001','30000000-0000-4000-8000-00000000c001',null);
select * from public.create_commercial_invoice_draft('10000000-0000-4000-8000-00000000c001','20000000-0000-4000-8000-00000000c001',
 '40000000-0000-4000-8000-00000000c001','sales_invoice','CYCLE-1','2026-06-01',null,'EGP',
 '[{"account_id":"30000000-0000-4000-8000-00000000c002","description":"Services","quantity":"3","unit_price":"333.33","line_total":"999.99"}]'::jsonb);
select * from public.apply_commercial_invoice_tax('20000000-0000-4000-8000-00000000c001',
 (select id from public.commercial_invoices where document_number='CYCLE-1'),
 (select jsonb_agg(jsonb_build_object('line_id',l.id,'tax_code_id',t.id)) from public.commercial_invoice_lines l, public.company_tax_codes t));
select is((select total_amount from public.commercial_invoices where document_number='CYCLE-1'),1139.9886::numeric,'14% tax is calculated to four decimals');

select pg_temp.act_as(2);
select is((select status from public.approve_commercial_invoice('20000000-0000-4000-8000-00000000c001',(select id from public.commercial_invoices where document_number='CYCLE-1'))),'approved','invoice is independently approved');
select pg_temp.act_as(3);
select is((select status from public.create_commercial_invoice_journal_draft('20000000-0000-4000-8000-00000000c001',(select id from public.commercial_invoices where document_number='CYCLE-1'))),'journal_draft_created','journal draft is created');
select is((select count(*)::int from public.get_income_statement('20000000-0000-4000-8000-00000000c001','2026-01-01','2026-12-31') where amount<>0),0,'a draft journal does not reach the income statement');
select throws_ok($$select * from public.post_journal_entry('20000000-0000-4000-8000-00000000c001',(select journal_entry_id from public.commercial_invoices where document_number='CYCLE-1'))$$,null,null,'an unapproved journal cannot be posted');
select pg_temp.act_as(2);
select is((select status from public.approve_journal_entry('20000000-0000-4000-8000-00000000c001',(select journal_entry_id from public.commercial_invoices where document_number='CYCLE-1'))),'approved','journal is independently approved');
select pg_temp.act_as(3);
select is((select status from public.post_journal_entry('20000000-0000-4000-8000-00000000c001',(select journal_entry_id from public.commercial_invoices where document_number='CYCLE-1'))),'posted','journal is posted');

select is((select amount from public.get_income_statement('20000000-0000-4000-8000-00000000c001','2026-01-01','2026-12-31') where account_code='4100'),999.99::numeric,'revenue excludes tax in the income statement');
select is((select amount from public.get_balance_sheet('20000000-0000-4000-8000-00000000c001','2026-12-31') where account_code='1100'),1139.9886::numeric,'receivable includes tax in the balance sheet');
select is((select amount from public.get_balance_sheet('20000000-0000-4000-8000-00000000c001','2026-12-31') where account_code='2200'),139.9986::numeric,'output tax is a liability in the balance sheet');
select is((select sum(amount) filter (where account_type='asset') - coalesce(sum(amount) filter (where account_type<>'asset'),0) from public.get_balance_sheet('20000000-0000-4000-8000-00000000c001','2026-12-31')),0::numeric,'balance sheet balances after posting');

-- Another tenant must see nothing and change nothing.
select pg_temp.act_as(4);
select is((select count(*)::int from public.commercial_invoices),0,'outsider sees no invoices');
select is((select count(*)::int from public.journal_entry_lines),0,'outsider sees no ledger lines');
select is((select count(*)::int from public.get_income_statement('20000000-0000-4000-8000-00000000c001','2026-01-01','2026-12-31')),0,'outsider gets an empty income statement');
select is((select count(*)::int from public.get_balance_sheet('20000000-0000-4000-8000-00000000c001','2026-12-31')),0,'outsider gets an empty balance sheet');

select is((select count(*)::int from public.trial_balance),0,'outsider sees an empty trial balance');
select is((select count(*)::int from public.general_ledger),0,'outsider sees an empty general ledger');

-- Cancel the sale through the invoice module, never by editing posted rows.
select pg_temp.act_as(3);
select is((select journal_status from public.create_commercial_invoice_reversal('20000000-0000-4000-8000-00000000c001',
 (select id from public.commercial_invoices where document_number='CYCLE-1'),'25000000-0000-4000-8000-00000000c001','2026-06-10')),'draft','reversal starts as a draft journal');
select is((select amount from public.get_income_statement('20000000-0000-4000-8000-00000000c001','2026-01-01','2026-12-31') where account_code='4100'),999.99::numeric,'unposted reversal does not change reports');
select set_config('test.reversal',(select id::text from public.journal_entries where reversal_of_entry_id is not null),true);
select pg_temp.act_as(2);
select is((select status from public.approve_journal_entry('20000000-0000-4000-8000-00000000c001',current_setting('test.reversal')::uuid)),'approved','reversal is independently approved');
select pg_temp.act_as(3);
select is((select status from public.post_journal_entry('20000000-0000-4000-8000-00000000c001',current_setting('test.reversal')::uuid)),'posted','reversal is posted');
select is((select coalesce(sum(amount),0) from public.get_income_statement('20000000-0000-4000-8000-00000000c001','2026-01-01','2026-12-31')),0::numeric,'revenue nets to zero after reversal');
select is((select coalesce(sum(abs(amount)),0) from public.get_balance_sheet('20000000-0000-4000-8000-00000000c001','2026-12-31')),0::numeric,'receivable and tax net to zero after reversal');

select * from finish();
rollback;
