begin;
select plan(23);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000061','authenticated','authenticated','note-admin@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000062','authenticated','authenticated','note-approver@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000063','authenticated','authenticated','note-accountant@example.invalid','',now(),now(),now());
insert into public.organizations(id,name) values ('10000000-0000-4000-8000-000000000061','Commercial note tenant');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-000000000061','00000000-0000-4000-8000-000000000061','admin'),
 ('10000000-0000-4000-8000-000000000061','00000000-0000-4000-8000-000000000062','approver'),
 ('10000000-0000-4000-8000-000000000061','00000000-0000-4000-8000-000000000063','accountant');
insert into public.companies(id,organization_id,legal_name) values
 ('20000000-0000-4000-8000-000000000061','10000000-0000-4000-8000-000000000061','Commercial note company');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status) values
 ('25000000-0000-4000-8000-000000000061','10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061','FY 2026','2026-01-01','2026-12-31','open');
insert into public.accounts(id,organization_id,company_id,code,name,account_type) values
 ('30000000-0000-4000-8000-000000000061','10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061','1100','Accounts Receivable','asset'),
 ('30000000-0000-4000-8000-000000000062','10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061','4100','Sales','revenue');
insert into public.business_partners(id,organization_id,company_id,partner_code,partner_type,legal_name,currency)
values ('40000000-0000-4000-8000-000000000061','10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061','C-NOTE','customer','Note test customer','EGP');

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000063',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000063","role":"authenticated"}',true);

select is((select count(*)::integer from public.set_business_partner_control_accounts(
 '10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061',
 '40000000-0000-4000-8000-000000000061','30000000-0000-4000-8000-000000000061',null)),1,
 'customer receivable control account configured');

select set_config('test.invoice_id',(select invoice_id::text from public.create_commercial_invoice_draft(
 '10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061',
 '40000000-0000-4000-8000-000000000061','sales_invoice','INV-NOTE-1','2026-06-01','2026-06-30','EGP',
 '[{"account_id":"30000000-0000-4000-8000-000000000062","description":"Consulting","quantity":"2","unit_price":"50","line_total":"100"}]'::jsonb
)),true);

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000062',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000062","role":"authenticated"}',true);
select is((select status from public.approve_commercial_invoice(
 '20000000-0000-4000-8000-000000000061',current_setting('test.invoice_id')::uuid)),'approved',
 'source invoice independently approved');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000063',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000063","role":"authenticated"}',true);
select is((select status from public.create_commercial_invoice_journal_draft(
 '20000000-0000-4000-8000-000000000061',current_setting('test.invoice_id')::uuid)),
 'journal_draft_created','source invoice journal draft generated');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000062',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000062","role":"authenticated"}',true);
select is((select status from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000061',(select journal_entry_id from public.commercial_invoices where id=current_setting('test.invoice_id')::uuid))),
 'approved','source invoice journal independently approved');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000063',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000063","role":"authenticated"}',true);
select is((select status from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000061',(select journal_entry_id from public.commercial_invoices where id=current_setting('test.invoice_id')::uuid))),
 'posted','source invoice journal posted');

select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),100::numeric,
 'posted source invoice starts with full outstanding balance');

select is((select status from public.create_commercial_credit_debit_note(
 '10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061',
 current_setting('test.invoice_id')::uuid,'sales_credit_note','SCN-1','2026-06-05',
 'Returned portion of consulting service',
 '[{"account_id":"30000000-0000-4000-8000-000000000062","description":"Service return","quantity":"1","unit_price":"30","line_total":"30"}]'::jsonb)),
 'draft','sales credit note created as draft');

select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),100::numeric,
 'credit note draft does not change invoice balance');

select throws_ok(
 $$select * from public.approve_commercial_credit_debit_note('20000000-0000-4000-8000-000000000061',
 (select id from public.commercial_credit_debit_notes where note_number='SCN-1'))$$,
 '42501','Note creator cannot approve their own note','credit note creator cannot self-approve');

select throws_ok(
 $$select * from public.create_commercial_credit_debit_note(
 '10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061',
 current_setting('test.invoice_id')::uuid,'sales_credit_note','SCN-OVER','2026-06-06',
 'Attempt to credit beyond remaining invoice balance',
 '[{"account_id":"30000000-0000-4000-8000-000000000062","description":"Excess return","quantity":"1","unit_price":"80","line_total":"80"}]'::jsonb)$$,
 '22023','Credit note plus payment allocations cannot exceed the source invoice amount',
 'credit notes cannot exceed remaining source invoice value');

select is((select status from public.create_commercial_credit_debit_note(
 '10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061',
 current_setting('test.invoice_id')::uuid,'sales_credit_note','SCN-VOID','2026-06-07',
 'Duplicate note draft for void test',
 '[{"account_id":"30000000-0000-4000-8000-000000000062","description":"Void test line","quantity":"1","unit_price":"5","line_total":"5"}]'::jsonb)),
 'draft','additional credit note draft created for void test');

select is((select status from public.void_commercial_credit_debit_note_draft(
 '20000000-0000-4000-8000-000000000061',
 (select id from public.commercial_credit_debit_notes where note_number='SCN-VOID'),
 'Duplicate draft created for automated test')),
 'voided','unapproved note draft can be voided with a reason');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000062',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000062","role":"authenticated"}',true);
select is((select status from public.approve_commercial_credit_debit_note(
 '20000000-0000-4000-8000-000000000061',(select id from public.commercial_credit_debit_notes where note_number='SCN-1'))),
 'approved','credit note independently approved');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000063',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000063","role":"authenticated"}',true);
select is((select status from public.create_commercial_credit_debit_note_journal_draft(
 '20000000-0000-4000-8000-000000000061',(select id from public.commercial_credit_debit_notes where note_number='SCN-1'))),
 'journal_draft_created','credit note journal draft generated');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000062',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000062","role":"authenticated"}',true);
select is((select status from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000061',(select journal_entry_id from public.commercial_credit_debit_notes where note_number='SCN-1'))),
 'approved','credit note journal independently approved');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000063',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000063","role":"authenticated"}',true);
select is((select status from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000061',(select journal_entry_id from public.commercial_credit_debit_notes where note_number='SCN-1'))),
 'posted','credit note journal posted');

select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),70::numeric,
 'posted credit note reduces invoice outstanding balance');

select is((select status from public.create_commercial_credit_debit_note(
 '10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061',
 current_setting('test.invoice_id')::uuid,'sales_debit_note','SDN-1','2026-06-06',
 'Additional approved service charge',
 '[{"account_id":"30000000-0000-4000-8000-000000000062","description":"Additional service","quantity":"1","unit_price":"10","line_total":"10"}]'::jsonb)),
 'draft','sales debit note created as draft');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000062',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000062","role":"authenticated"}',true);
select is((select status from public.approve_commercial_credit_debit_note(
 '20000000-0000-4000-8000-000000000061',(select id from public.commercial_credit_debit_notes where note_number='SDN-1'))),
 'approved','debit note independently approved');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000063',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000063","role":"authenticated"}',true);
select is((select status from public.create_commercial_credit_debit_note_journal_draft(
 '20000000-0000-4000-8000-000000000061',(select id from public.commercial_credit_debit_notes where note_number='SDN-1'))),
 'journal_draft_created','debit note journal draft generated');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000062',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000062","role":"authenticated"}',true);
select is((select status from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000061',(select journal_entry_id from public.commercial_credit_debit_notes where note_number='SDN-1'))),
 'approved','debit note journal independently approved');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000063',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000063","role":"authenticated"}',true);
select is((select status from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000061',(select journal_entry_id from public.commercial_credit_debit_notes where note_number='SDN-1'))),
 'posted','debit note journal posted');

select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),80::numeric,
 'posted debit note increases invoice outstanding balance');

select * from finish();
reset role;
rollback;
