begin;
select plan(79);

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
 ('30000000-0000-4000-8000-000000000062','10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061','4100','Sales','revenue'),
 ('30000000-0000-4000-8000-000000000063','10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061','2100','Accounts Payable','liability'),
 ('30000000-0000-4000-8000-000000000064','10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061','5100','Operating Expense','expense');
insert into public.business_partners(id,organization_id,company_id,partner_code,partner_type,legal_name,currency)
values
 ('40000000-0000-4000-8000-000000000061','10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061','C-NOTE','customer','Note test customer','EGP'),
 ('40000000-0000-4000-8000-000000000062','10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061','S-NOTE','supplier','Note test supplier','EGP');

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

-- An unposted credit-note reversal can be cancelled and retried safely.
select set_config('test.cancelled_credit_note_reversal_id',r.reversal_journal_entry_id::text,true)
from public.create_commercial_credit_debit_note_reversal(
 '20000000-0000-4000-8000-000000000061',
 (select id from public.commercial_credit_debit_notes where note_number='SCN-1'),
 '25000000-0000-4000-8000-000000000061','2026-06-08','Credit note reversal draft to cancel'
) r;
select is((select status from public.cancel_commercial_credit_debit_note_reversal(
 '20000000-0000-4000-8000-000000000061',
 (select id from public.commercial_credit_debit_notes where note_number='SCN-1')
)), 'cancelled','unposted credit note reversal draft can be cancelled');
select is((select count(*)::integer from public.journal_entries
 where id=current_setting('test.cancelled_credit_note_reversal_id')::uuid),
 0,'cancelled credit note reversal journal is deleted');
select is((select status from public.commercial_credit_debit_notes where note_number='SCN-1'),
 'journal_draft_created','cancelling credit note reversal leaves source note posted');
select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),80::numeric,
 'cancelling credit note reversal leaves invoice balance unchanged');
select is((select count(*)::integer from public.audit_events
 where entity_type='commercial_credit_debit_note'
  and entity_id=(select id from public.commercial_credit_debit_notes where note_number='SCN-1')
  and event_type='commercial_note.reversal_draft_cancelled'),
 1,'credit note reversal draft cancellation writes one audit event');

-- The approved-but-unposted state can also be cancelled, after which a new
-- reversal request for the same note is permitted.
select set_config('test.cancelled_approved_credit_note_reversal_id',r.reversal_journal_entry_id::text,true)
from public.create_commercial_credit_debit_note_reversal(
 '20000000-0000-4000-8000-000000000061',
 (select id from public.commercial_credit_debit_notes where note_number='SCN-1'),
 '25000000-0000-4000-8000-000000000061','2026-06-08','Approved credit note reversal draft to cancel'
) r;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000062',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000062","role":"authenticated"}',true);
select is((select status from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000061',
 current_setting('test.cancelled_approved_credit_note_reversal_id')::uuid
)), 'approved','credit note reversal journal can be approved before cancellation');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000063',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000063","role":"authenticated"}',true);
select is((select status from public.cancel_commercial_credit_debit_note_reversal(
 '20000000-0000-4000-8000-000000000061',
 (select id from public.commercial_credit_debit_notes where note_number='SCN-1')
)), 'cancelled','approved but unposted credit note reversal can be cancelled');
select is((select count(*)::integer from public.journal_entries
 where id=current_setting('test.cancelled_approved_credit_note_reversal_id')::uuid),
 0,'approved credit note reversal journal is deleted on cancellation');
select is((select count(*)::integer from public.audit_events
 where entity_type='commercial_credit_debit_note'
  and entity_id=(select id from public.commercial_credit_debit_notes where note_number='SCN-1')
  and event_type='commercial_note.reversal_draft_cancelled'),
 2,'each credit note reversal draft cancellation is audited');
select is((select status from public.commercial_credit_debit_notes where note_number='SCN-1'),
 'journal_draft_created','cancelling approved reversal leaves credit note active');

-- Reverse the posted sales credit note through a module-specific, balanced journal.
select set_config('test.sales_credit_note_reversal_id',r.reversal_journal_entry_id::text,true)
from public.create_commercial_credit_debit_note_reversal(
 '20000000-0000-4000-8000-000000000061',
 (select id from public.commercial_credit_debit_notes where note_number='SCN-1'),
 '25000000-0000-4000-8000-000000000061','2026-06-08','Reverse posted sales credit note'
) r;
select is((select status from public.journal_entries where id=current_setting('test.sales_credit_note_reversal_id')::uuid),
 'draft','sales credit note reversal starts as a journal draft');
select is((select status from public.commercial_credit_debit_notes where note_number='SCN-1'),
 'journal_draft_created','credit note remains active until its reversal journal posts');
select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),80::numeric,
 'credit note reversal draft does not change invoice balance');
select throws_ok(
 $pendingnoterev$select * from public.create_commercial_credit_debit_note(
 '10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061',
 current_setting('test.invoice_id')::uuid,'sales_debit_note','SDN-PENDING','2026-06-08',
 'Attempt a note while another note reversal is pending',
 '[{"account_id":"30000000-0000-4000-8000-000000000062","description":"Pending block","quantity":"1","unit_price":"5","line_total":"5"}]'::jsonb
 )$pendingnoterev$,
 '55000','Credit/debit note reversal is pending; new payment allocations and notes are blocked',
 'new credit/debit notes are blocked while note reversal is pending');
select is((select sum(debit) from public.journal_entry_lines
 where journal_entry_id=current_setting('test.sales_credit_note_reversal_id')::uuid),30::numeric,
 'sales credit note reversal debits receivables by the original credit amount');
select is((select sum(credit) from public.journal_entry_lines
 where journal_entry_id=current_setting('test.sales_credit_note_reversal_id')::uuid),30::numeric,
 'sales credit note reversal credits revenue by the original credit amount');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000062',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000062","role":"authenticated"}',true);
select is((select status from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000061',current_setting('test.sales_credit_note_reversal_id')::uuid)),
 'approved','sales credit note reversal requires independent journal approval');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000063',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000063","role":"authenticated"}',true);
select is((select status from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000061',current_setting('test.sales_credit_note_reversal_id')::uuid)),
 'posted','sales credit note reversal journal posts');
select is((select status from public.commercial_credit_debit_notes where note_number='SCN-1'),
 'reversed','sales credit note subledger is reversed only after GL posting');
select throws_ok(
 $postednotecancel$select * from public.cancel_commercial_credit_debit_note_reversal(
 '20000000-0000-4000-8000-000000000061',
 (select id from public.commercial_credit_debit_notes where note_number='SCN-1')
 )$postednotecancel$,
 'P0002','Pending credit/debit note reversal draft not found',
 'posted credit note reversal cannot be cancelled'
);
select ok((select reversed_at is not null and reversed_by='00000000-0000-4000-8000-000000000063'::uuid
 and reversal_journal_entry_id=current_setting('test.sales_credit_note_reversal_id')::uuid
 from public.commercial_credit_debit_notes where note_number='SCN-1'),
 'sales credit note stores reversal timestamp, actor and journal');
select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),110::numeric,
 'reversing the sales credit note restores the invoice balance');
select throws_ok(
 $creditrevrev$select * from public.create_journal_reversal(
 '20000000-0000-4000-8000-000000000061',current_setting('test.sales_credit_note_reversal_id')::uuid,
 '25000000-0000-4000-8000-000000000061','2026-06-09','Attempt generic reversal of note reversal'
 )$creditrevrev$,
 '22023','Only original posted entries can be reversed',
 'generic reversal of a credit note reversal journal is rejected');

-- Reversing a debit note reduces the invoice balance; no payment allocations
-- are present, so the balance cannot fall below already-settled amounts.
select set_config('test.sales_debit_note_reversal_id',r.reversal_journal_entry_id::text,true)
from public.create_commercial_credit_debit_note_reversal(
 '20000000-0000-4000-8000-000000000061',
 (select id from public.commercial_credit_debit_notes where note_number='SDN-1'),
 '25000000-0000-4000-8000-000000000061','2026-06-09','Reverse posted sales debit note'
) r;
select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),110::numeric,
 'debit note reversal draft does not change invoice balance');
select is((select sum(debit) from public.journal_entry_lines
 where journal_entry_id=current_setting('test.sales_debit_note_reversal_id')::uuid),10::numeric,
 'sales debit note reversal debits revenue by the original debit amount');
select is((select sum(credit) from public.journal_entry_lines
 where journal_entry_id=current_setting('test.sales_debit_note_reversal_id')::uuid),10::numeric,
 'sales debit note reversal credits receivables by the original debit amount');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000062',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000062","role":"authenticated"}',true);
select is((select status from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000061',current_setting('test.sales_debit_note_reversal_id')::uuid)),
 'approved','sales debit note reversal requires independent journal approval');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000063',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000063","role":"authenticated"}',true);
select is((select status from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000061',current_setting('test.sales_debit_note_reversal_id')::uuid)),
 'posted','sales debit note reversal journal posts');
select is((select status from public.commercial_credit_debit_notes where note_number='SDN-1'),
 'reversed','sales debit note subledger is reversed only after GL posting');
select ok((select reversed_at is not null and reversed_by='00000000-0000-4000-8000-000000000063'::uuid
 and reversal_journal_entry_id=current_setting('test.sales_debit_note_reversal_id')::uuid
 from public.commercial_credit_debit_notes where note_number='SDN-1'),
 'sales debit note stores reversal timestamp, actor and journal');
select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),100::numeric,
 'reversing the sales debit note restores the invoice balance');

select throws_ok(
 $debitrevrev$select * from public.create_journal_reversal(
 '20000000-0000-4000-8000-000000000061',current_setting('test.sales_debit_note_reversal_id')::uuid,
 '25000000-0000-4000-8000-000000000061','2026-06-10','Attempt generic reversal of debit note reversal'
 )$debitrevrev$,
 '22023','Only original posted entries can be reversed',
 'generic reversal of a debit note reversal journal is rejected');

-- Once every note is reversed, invoice reversal is permitted; its draft can
-- itself be cancelled without changing the posted invoice.
select is((select status from public.create_commercial_invoice_reversal(
 '20000000-0000-4000-8000-000000000061',current_setting('test.invoice_id')::uuid,
 '25000000-0000-4000-8000-000000000061','2026-06-10','Verify invoice reversal after note reversals')),
 'reversal_draft_created','invoice reversal is allowed after all linked notes are reversed');
select is((select status from public.cancel_commercial_invoice_reversal(
 '20000000-0000-4000-8000-000000000061',current_setting('test.invoice_id')::uuid)),
 'cancelled','invoice reversal draft can be cancelled after note reversals');
select is((select status from public.commercial_invoices where id=current_setting('test.invoice_id')::uuid),
 'journal_draft_created','cancelling invoice reversal leaves source invoice posted');

select is((select status from public.create_commercial_credit_debit_note(
 '10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061',
 current_setting('test.invoice_id')::uuid,'sales_credit_note','SCN-AFTER-REVERSAL','2026-06-11',
 'New credit note after previous credit note was reversed',
 '[{"account_id":"30000000-0000-4000-8000-000000000062","description":"New service credit","quantity":"1","unit_price":"100","line_total":"100"}]'::jsonb)),
 'draft','reversed credit notes no longer consume the source invoice credit limit');




-- Exercise the supplier/purchase path as well as the customer/sales path.
select is((select count(*)::integer from public.set_business_partner_control_accounts(
 '10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061',
 '40000000-0000-4000-8000-000000000062',null,'30000000-0000-4000-8000-000000000063')),1,
 'supplier payable control account configured');

select set_config('test.purchase_invoice_id',(select invoice_id::text from public.create_commercial_invoice_draft(
 '10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061',
 '40000000-0000-4000-8000-000000000062','purchase_bill','BILL-NOTE-1','2026-06-01','2026-06-30','EGP',
 '[{"account_id":"30000000-0000-4000-8000-000000000064","description":"Office supplies","quantity":"2","unit_price":"50","line_total":"100"}]'::jsonb
)),true);

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000062',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000062","role":"authenticated"}',true);
select is((select status from public.approve_commercial_invoice(
 '20000000-0000-4000-8000-000000000061',current_setting('test.purchase_invoice_id')::uuid)),'approved',
 'source purchase bill independently approved');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000063',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000063","role":"authenticated"}',true);
select is((select status from public.create_commercial_invoice_journal_draft(
 '20000000-0000-4000-8000-000000000061',current_setting('test.purchase_invoice_id')::uuid)),
 'journal_draft_created','source purchase bill journal draft generated');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000062',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000062","role":"authenticated"}',true);
select is((select status from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000061',(select journal_entry_id from public.commercial_invoices where id=current_setting('test.purchase_invoice_id')::uuid))),
 'approved','purchase bill journal independently approved');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000063',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000063","role":"authenticated"}',true);
select is((select status from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000061',(select journal_entry_id from public.commercial_invoices where id=current_setting('test.purchase_invoice_id')::uuid))),
 'posted','purchase bill journal posted');

select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.purchase_invoice_id')::uuid),100::numeric,
 'posted purchase bill starts with full outstanding balance');

select is((select status from public.create_commercial_credit_debit_note(
 '10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061',
 current_setting('test.purchase_invoice_id')::uuid,'purchase_credit_note','PCN-1','2026-06-05',
 'Returned a portion of purchased office supplies',
 '[{"account_id":"30000000-0000-4000-8000-000000000064","description":"Returned supplies","quantity":"1","unit_price":"30","line_total":"30"}]'::jsonb)),
 'draft','purchase credit note created as draft');

select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.purchase_invoice_id')::uuid),100::numeric,
 'purchase credit note draft does not change payable balance');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000062',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000062","role":"authenticated"}',true);
select is((select status from public.approve_commercial_credit_debit_note(
 '20000000-0000-4000-8000-000000000061',(select id from public.commercial_credit_debit_notes where note_number='PCN-1'))),
 'approved','purchase credit note independently approved');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000063',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000063","role":"authenticated"}',true);
select is((select status from public.create_commercial_credit_debit_note_journal_draft(
 '20000000-0000-4000-8000-000000000061',(select id from public.commercial_credit_debit_notes where note_number='PCN-1'))),
 'journal_draft_created','purchase credit note journal draft generated');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000062',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000062","role":"authenticated"}',true);
select is((select status from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000061',(select journal_entry_id from public.commercial_credit_debit_notes where note_number='PCN-1'))),
 'approved','purchase credit note journal independently approved');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000063',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000063","role":"authenticated"}',true);
select is((select status from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000061',(select journal_entry_id from public.commercial_credit_debit_notes where note_number='PCN-1'))),
 'posted','purchase credit note journal posted');

select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.purchase_invoice_id')::uuid),70::numeric,
 'posted purchase credit note reduces payable balance');

select is((select status from public.create_commercial_credit_debit_note(
 '10000000-0000-4000-8000-000000000061','20000000-0000-4000-8000-000000000061',
 current_setting('test.purchase_invoice_id')::uuid,'purchase_debit_note','PDN-1','2026-06-06',
 'Additional supplier charge',
 '[{"account_id":"30000000-0000-4000-8000-000000000064","description":"Additional supplies","quantity":"1","unit_price":"10","line_total":"10"}]'::jsonb)),
 'draft','purchase debit note created as draft');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000062',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000062","role":"authenticated"}',true);
select is((select status from public.approve_commercial_credit_debit_note(
 '20000000-0000-4000-8000-000000000061',(select id from public.commercial_credit_debit_notes where note_number='PDN-1'))),
 'approved','purchase debit note independently approved');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000063',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000063","role":"authenticated"}',true);
select is((select status from public.create_commercial_credit_debit_note_journal_draft(
 '20000000-0000-4000-8000-000000000061',(select id from public.commercial_credit_debit_notes where note_number='PDN-1'))),
 'journal_draft_created','purchase debit note journal draft generated');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000062',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000062","role":"authenticated"}',true);
select is((select status from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000061',(select journal_entry_id from public.commercial_credit_debit_notes where note_number='PDN-1'))),
 'approved','purchase debit note journal independently approved');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000063',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000063","role":"authenticated"}',true);
select is((select status from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000061',(select journal_entry_id from public.commercial_credit_debit_notes where note_number='PDN-1'))),
 'posted','purchase debit note journal posted');

select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.purchase_invoice_id')::uuid),80::numeric,
 'posted purchase debit note increases payable balance');


select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000063',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000063","role":"authenticated"}',true);
select throws_ok(
 $sql$select * from public.create_journal_reversal(
 '20000000-0000-4000-8000-000000000061',
 (select journal_entry_id from public.commercial_credit_debit_notes where note_number='PCN-1'),
 '25000000-0000-4000-8000-000000000061','2026-06-07','Attempt generic credit note reversal'
 )$sql$,
 '55000',
 'Journal entry is linked to an operational subledger; use a module-specific reversal workflow',
 'generic reversal is blocked for a commercial credit note journal'
);

select * from finish();
reset role;
rollback;
