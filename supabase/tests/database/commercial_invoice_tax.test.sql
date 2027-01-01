begin;
select plan(29);
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000031','authenticated','authenticated','tax-invoice-creator@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000032','authenticated','authenticated','tax-invoice-approver@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000033','authenticated','authenticated','tax-invoice-accountant@example.invalid','',now(),now(),now());
insert into public.organizations(id,name) values ('10000000-0000-4000-8000-000000000031','Tax invoice tenant');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-000000000031','00000000-0000-4000-8000-000000000031','admin'),
 ('10000000-0000-4000-8000-000000000031','00000000-0000-4000-8000-000000000032','approver'),
 ('10000000-0000-4000-8000-000000000031','00000000-0000-4000-8000-000000000033','accountant');
insert into public.companies(id,organization_id,legal_name) values
 ('20000000-0000-4000-8000-000000000031','10000000-0000-4000-8000-000000000031','Tax invoice company');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status) values
 ('25000000-0000-4000-8000-000000000031','10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031','FY 2026','2026-01-01','2026-12-31','open');
insert into public.accounts(id,organization_id,company_id,code,name,account_type) values
 ('30000000-0000-4000-8000-000000000031','10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031','1100','Accounts Receivable','asset'),
 ('30000000-0000-4000-8000-000000000032','10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031','2100','Accounts Payable','liability'),
 ('30000000-0000-4000-8000-000000000033','10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031','4100','Sales','revenue'),
 ('30000000-0000-4000-8000-000000000034','10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031','2200','Output VAT Payable','liability'),
 ('30000000-0000-4000-8000-000000000035','10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031','1300','Input VAT Recoverable','asset'),
 ('30000000-0000-4000-8000-000000000036','10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031','5100','Operating Expense','expense');
insert into public.business_partners(id,organization_id,company_id,partner_code,partner_type,legal_name,currency)
values
 ('40000000-0000-4000-8000-000000000031','10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031','C-1','customer','Tax test customer','EGP'),
 ('40000000-0000-4000-8000-000000000032','10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031','S-1','supplier','Tax test supplier','EGP');

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000031',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000031","role":"authenticated"}',true);
select * from public.set_company_tax_code(
 '10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031',null,
 'VAT14','Configured test VAT','both','standard',14,
 '30000000-0000-4000-8000-000000000034','30000000-0000-4000-8000-000000000035',
 '2026-01-01',null,true);
select * from public.create_commercial_invoice_draft(
 '10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031',
 '40000000-0000-4000-8000-000000000031','sales_invoice','INV-TAX-1','2026-06-01',null,'EGP',
 '[{"account_id":"30000000-0000-4000-8000-000000000033","description":"Services","quantity":"2","unit_price":"50","line_total":"100"}]'::jsonb);
select is((select subtotal_amount from public.commercial_invoices where document_number='INV-TAX-1'),100::numeric,'invoice starts with net subtotal');
select is((select tax_total_amount from public.commercial_invoices where document_number='INV-TAX-1'),0::numeric,'invoice starts without calculated tax');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000032',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000032","role":"authenticated"}',true);
select throws_ok(
 $$select * from public.approve_commercial_invoice('20000000-0000-4000-8000-000000000031',(select id from public.commercial_invoices where document_number='INV-TAX-1'))$$,
 '22023','Tax calculation must be completed before invoice approval','company tax setup blocks approval until tax is calculated');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000031',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000031","role":"authenticated"}',true);
select * from public.set_business_partner_control_accounts(
 '10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031',
 '40000000-0000-4000-8000-000000000031','30000000-0000-4000-8000-000000000031',null);
select * from public.apply_commercial_invoice_tax(
 '20000000-0000-4000-8000-000000000031',
 (select id from public.commercial_invoices where document_number='INV-TAX-1'),
 (select jsonb_agg(jsonb_build_object('line_id',l.id,'tax_code_id',tc.id))
  from public.commercial_invoice_lines l cross join public.company_tax_codes tc
  where l.invoice_id=(select id from public.commercial_invoices where document_number='INV-TAX-1')
   and tc.code='VAT14'));
select is((select subtotal_amount from public.commercial_invoices where document_number='INV-TAX-1'),100::numeric,'tax application preserves net subtotal');
select is((select tax_total_amount from public.commercial_invoices where document_number='INV-TAX-1'),14::numeric,'tax amount is calculated from effective tax rate');
select is((select total_amount from public.commercial_invoices where document_number='INV-TAX-1'),114::numeric,'invoice total includes tax');
select is((select tax_code_snapshot from public.commercial_invoice_lines where invoice_id=(select id from public.commercial_invoices where document_number='INV-TAX-1')),'VAT14','line stores tax code snapshot');
select is((select count(*)::integer from public.audit_events where event_type='commercial_invoice.tax_calculated'),1,'tax calculation is audit logged');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000032',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000032","role":"authenticated"}',true);
select is((select status from public.approve_commercial_invoice(
 '20000000-0000-4000-8000-000000000031',(select id from public.commercial_invoices where document_number='INV-TAX-1'))),
 'approved','independent approver can approve tax-calculated invoice');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000033',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000033","role":"authenticated"}',true);
select is((select status from public.create_commercial_invoice_journal_draft(
 '20000000-0000-4000-8000-000000000031',(select id from public.commercial_invoices where document_number='INV-TAX-1'))),
 'journal_draft_created','accountant can create journal draft after invoice approval');
select is((select sum(debit) from public.journal_entry_lines where journal_entry_id=(select journal_entry_id from public.commercial_invoices where document_number='INV-TAX-1')),114::numeric,'receivable debit includes output tax');
select is((select sum(credit) from public.journal_entry_lines where journal_entry_id=(select journal_entry_id from public.commercial_invoices where document_number='INV-TAX-1') and account_id='30000000-0000-4000-8000-000000000033'),100::numeric,'revenue credit excludes output tax');
select is((select sum(credit) from public.journal_entry_lines where journal_entry_id=(select journal_entry_id from public.commercial_invoices where document_number='INV-TAX-1') and account_id='30000000-0000-4000-8000-000000000034'),14::numeric,'output tax is credited to tax liability');
select is((select sum(debit) from public.journal_entry_lines where journal_entry_id=(select journal_entry_id from public.commercial_invoices where document_number='INV-TAX-1')),
 (select sum(credit) from public.journal_entry_lines where journal_entry_id=(select journal_entry_id from public.commercial_invoices where document_number='INV-TAX-1')),
 'tax-inclusive journal remains balanced');

-- Purchase-bill tax uses the input tax asset mapping and credits gross supplier payable.
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000033',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000033","role":"authenticated"}',true);
select * from public.set_business_partner_control_accounts(
 '10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031',
 '40000000-0000-4000-8000-000000000032',null,'30000000-0000-4000-8000-000000000032');
select * from public.create_commercial_invoice_draft(
 '10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031',
 '40000000-0000-4000-8000-000000000032','purchase_bill','BILL-TAX-1','2026-06-02',null,'EGP',
 '[{"account_id":"30000000-0000-4000-8000-000000000036","description":"Office services","quantity":"2","unit_price":"50","line_total":"100"}]'::jsonb);
select * from public.apply_commercial_invoice_tax(
 '20000000-0000-4000-8000-000000000031',
 (select id from public.commercial_invoices where document_number='BILL-TAX-1'),
 (select jsonb_agg(jsonb_build_object('line_id',l.id,'tax_code_id',tc.id))
  from public.commercial_invoice_lines l cross join public.company_tax_codes tc
  where l.invoice_id=(select id from public.commercial_invoices where document_number='BILL-TAX-1')
   and tc.code='VAT14'));
select is((select subtotal_amount from public.commercial_invoices where document_number='BILL-TAX-1'),100::numeric,'purchase bill preserves net expense subtotal');
select is((select tax_total_amount from public.commercial_invoices where document_number='BILL-TAX-1'),14::numeric,'purchase bill calculates input tax');
select is((select total_amount from public.commercial_invoices where document_number='BILL-TAX-1'),114::numeric,'purchase bill gross total includes input tax');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000032',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000032","role":"authenticated"}',true);
select is((select status from public.approve_commercial_invoice(
 '20000000-0000-4000-8000-000000000031',(select id from public.commercial_invoices where document_number='BILL-TAX-1'))),
 'approved','independent approver can approve tax-calculated purchase bill');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000033',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000033","role":"authenticated"}',true);
select is((select status from public.create_commercial_invoice_journal_draft(
 '20000000-0000-4000-8000-000000000031',(select id from public.commercial_invoices where document_number='BILL-TAX-1'))),
 'journal_draft_created','accountant can create purchase bill journal draft');
select is((select sum(debit) from public.journal_entry_lines where journal_entry_id=(select journal_entry_id from public.commercial_invoices where document_number='BILL-TAX-1') and account_id='30000000-0000-4000-8000-000000000036'),100::numeric,'purchase expense debit excludes recoverable input tax');
select is((select sum(debit) from public.journal_entry_lines where journal_entry_id=(select journal_entry_id from public.commercial_invoices where document_number='BILL-TAX-1') and account_id='30000000-0000-4000-8000-000000000035'),14::numeric,'input tax is debited to recoverable tax asset');
select is((select sum(credit) from public.journal_entry_lines where journal_entry_id=(select journal_entry_id from public.commercial_invoices where document_number='BILL-TAX-1') and account_id='30000000-0000-4000-8000-000000000032'),114::numeric,'supplier payable credit includes input tax');
select is((select sum(debit) from public.journal_entry_lines where journal_entry_id=(select journal_entry_id from public.commercial_invoices where document_number='BILL-TAX-1')),
 (select sum(credit) from public.journal_entry_lines where journal_entry_id=(select journal_entry_id from public.commercial_invoices where document_number='BILL-TAX-1')),
 'purchase tax journal remains balanced');


-- Deleting the final draft line must reset all persisted totals, not leave stale values.
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000031',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000031","role":"authenticated"}',true);
select * from public.create_commercial_invoice_draft(
 '10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031',
 '40000000-0000-4000-8000-000000000031','sales_invoice','INV-DELETE-LAST-LINE','2026-06-03',null,'EGP',
 '[{"account_id":"30000000-0000-4000-8000-000000000033","description":"Temporary service","quantity":"1","unit_price":"40","line_total":"40"}]'::jsonb);
select * from public.create_commercial_invoice_draft(
 '10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031',
 '40000000-0000-4000-8000-000000000031','sales_invoice','INV-MOVE-FROM','2026-06-04',null,'EGP',
 '[{"account_id":"30000000-0000-4000-8000-000000000033","description":"Moved service","quantity":"1","unit_price":"40","line_total":"40"}]'::jsonb);
select * from public.create_commercial_invoice_draft(
 '10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031',
 '40000000-0000-4000-8000-000000000031','sales_invoice','INV-MOVE-TO','2026-06-05',null,'EGP',
 '[{"account_id":"30000000-0000-4000-8000-000000000033","description":"Existing service","quantity":"1","unit_price":"20","line_total":"20"}]'::jsonb);
reset role;
delete from public.commercial_invoice_lines
 where invoice_id=(select id from public.commercial_invoices where document_number='INV-DELETE-LAST-LINE');
select is((select subtotal_amount from public.commercial_invoices where document_number='INV-DELETE-LAST-LINE'),0::numeric,'deleting final line resets subtotal');
select is((select tax_total_amount from public.commercial_invoices where document_number='INV-DELETE-LAST-LINE'),0::numeric,'deleting final line resets tax total');
select is((select total_amount from public.commercial_invoices where document_number='INV-DELETE-LAST-LINE'),0::numeric,'deleting final line resets invoice total');
select throws_ok(
 $$update public.commercial_invoices
   set status='approved',
       approved_by='00000000-0000-4000-8000-000000000032',
       approved_at=now()
   where document_number='INV-DELETE-LAST-LINE'$$,
 '23514','new row for relation "commercial_invoices" violates check constraint "commercial_invoices_total_amount_check"',
 'a non-draft invoice cannot retain a zero total'
);
update public.commercial_invoice_lines
set invoice_id=(select id from public.commercial_invoices where document_number='INV-MOVE-TO'),
    line_number=2
where invoice_id=(select id from public.commercial_invoices where document_number='INV-MOVE-FROM');
select is((select total_amount from public.commercial_invoices where document_number='INV-MOVE-FROM'),0::numeric,'moving the final line resets the old invoice total');
select is((select total_amount from public.commercial_invoices where document_number='INV-MOVE-TO'),60::numeric,'moving a line recalculates the destination invoice total');

select * from finish();
reset role;
rollback;
