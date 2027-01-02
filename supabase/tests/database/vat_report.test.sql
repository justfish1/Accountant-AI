-- VAT summary from posted invoices and reversals.
begin;
select plan(12);
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
select ('00000000-0000-4000-8000-00000000f00'||n)::uuid,'authenticated','authenticated','vat-'||n||'@example.invalid','',now(),now(),now()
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
from (values (1,'1000','Bank','asset',true),(2,'2100','Payable','liability',false),(3,'5100','Expense','expense',false),(4,'1300','Input VAT','asset',false),(5,'2200','Output VAT','liability',false)) v(n,code,name,type,bank);
insert into public.business_partners(id,organization_id,company_id,partner_code,partner_type,legal_name,currency) values
 ('40000000-0000-4000-8000-00000000f001','10000000-0000-4000-8000-00000000f001','20000000-0000-4000-8000-00000000f001','S-1','supplier','Supplier','USD');
insert into public.company_tax_codes(id,organization_id,company_id,code,name,tax_type,tax_category,rate_percent,input_tax_account_id,effective_from,created_by,updated_by) values
 ('50000000-0000-4000-8000-00000000f001','10000000-0000-4000-8000-00000000f001','20000000-0000-4000-8000-00000000f001','VAT','VAT','input','standard',14,'30000000-0000-4000-8000-00000000f004','2026-01-01','00000000-0000-4000-8000-00000000f001','00000000-0000-4000-8000-00000000f001');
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
set local role authenticated;
select set_config('request.jwt.claim.role','authenticated',true);
select pg_temp.act_as(1);
select * from public.set_business_partner_control_accounts('10000000-0000-4000-8000-00000000f001','20000000-0000-4000-8000-00000000f001','40000000-0000-4000-8000-00000000f001',null,'30000000-0000-4000-8000-00000000f002');
select * from public.create_commercial_invoice_draft('10000000-0000-4000-8000-00000000f001','20000000-0000-4000-8000-00000000f001','40000000-0000-4000-8000-00000000f001','purchase_bill','B-1','2026-06-01',null,'USD',
 '[{"account_id":"30000000-0000-4000-8000-00000000f003","description":"Rent","quantity":"1","unit_price":"100","line_total":"100"}]'::jsonb);
select pg_temp.act_as(3);
select * from public.apply_commercial_invoice_tax('20000000-0000-4000-8000-00000000f001',(select id from public.commercial_invoices where document_number='B-1'),
 jsonb_build_array(jsonb_build_object('line_id',(select id from public.commercial_invoice_lines),'tax_code_id','50000000-0000-4000-8000-00000000f001')));
select public.set_document_exchange_rate('20000000-0000-4000-8000-00000000f001','invoice',(select id from public.commercial_invoices),50);
select pg_temp.act_as(2);
select * from public.approve_commercial_invoice('20000000-0000-4000-8000-00000000f001',(select id from public.commercial_invoices));
select pg_temp.act_as(3);
select * from public.create_commercial_invoice_journal_draft('20000000-0000-4000-8000-00000000f001',(select id from public.commercial_invoices));
select is((public.get_vat_report('20000000-0000-4000-8000-00000000f001','2026-06-01','2026-06-30')->>'input_tax')::numeric,0::numeric,'unposted journals are not reported');
select pg_temp.post((select journal_entry_id from public.commercial_invoices));
select is((public.get_vat_report('20000000-0000-4000-8000-00000000f001','2026-06-01','2026-06-30')->>'input_tax')::numeric,700::numeric,'input VAT is reported in base currency');
select is((public.get_vat_report('20000000-0000-4000-8000-00000000f001','2026-06-01','2026-06-30')->'lines'->0->>'base_amount')::numeric,5000::numeric,'the taxable base is converted');
select is((public.get_vat_report('20000000-0000-4000-8000-00000000f001','2026-06-01','2026-06-30')->>'ledger_input_tax')::numeric,700::numeric,'the ledger agrees with the invoices');
select is((public.get_vat_report('20000000-0000-4000-8000-00000000f001','2026-07-01','2026-07-31')->>'input_tax')::numeric,0::numeric,'other periods are excluded');
select pg_temp.act_as(3);
select * from public.create_commercial_credit_debit_note('10000000-0000-4000-8000-00000000f001','20000000-0000-4000-8000-00000000f001',(select id from public.commercial_invoices),'purchase_credit_note','CN-1','2026-06-20','Returned goods',
 '[{"account_id":"30000000-0000-4000-8000-00000000f003","description":"Return","quantity":"1","unit_price":"20","line_total":"20"}]'::jsonb);
select pg_temp.act_as(2);
select throws_ok($$select * from public.approve_commercial_credit_debit_note('20000000-0000-4000-8000-00000000f001',(select id from public.commercial_credit_debit_notes))$$,'22023','Apply the note tax before approval','a note on a taxed invoice needs tax');
select pg_temp.act_as(3);
select is(public.apply_commercial_note_tax('20000000-0000-4000-8000-00000000f001',(select id from public.commercial_credit_debit_notes),'50000000-0000-4000-8000-00000000f001'),2.8::numeric,'the source rate is applied');
select is((select total_amount from public.commercial_credit_debit_notes),22.8::numeric,'the note total includes tax');
select pg_temp.act_as(2);
select * from public.approve_commercial_credit_debit_note('20000000-0000-4000-8000-00000000f001',(select id from public.commercial_credit_debit_notes));
select pg_temp.act_as(3);
select * from public.create_commercial_credit_debit_note_journal_draft('20000000-0000-4000-8000-00000000f001',(select id from public.commercial_credit_debit_notes));
select is(pg_temp.post((select journal_entry_id from public.commercial_credit_debit_notes)),'posted','the taxed note posts balanced');
select is((public.get_vat_report('20000000-0000-4000-8000-00000000f001','2026-06-01','2026-06-30')->>'input_tax')::numeric,560::numeric,'the note reduces input VAT');
select is((public.get_vat_report('20000000-0000-4000-8000-00000000f001','2026-06-01','2026-06-30')->>'ledger_input_tax')::numeric,560::numeric,'the ledger still agrees');
select pg_temp.act_as(4);
select is((public.get_vat_report('20000000-0000-4000-8000-00000000f001','2026-06-01','2026-06-30')->>'input_tax')::numeric,0::numeric,'another tenant sees nothing');
select * from finish();
rollback;
