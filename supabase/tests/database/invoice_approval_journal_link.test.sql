begin;
select plan(52);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000031','authenticated','authenticated','invoice-creator@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000032','authenticated','authenticated','invoice-approver@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000033','authenticated','authenticated','invoice-accountant-2@example.invalid','',now(),now(),now());
insert into public.organizations(id,name) values ('10000000-0000-4000-8000-000000000031','Invoice approval tenant');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-000000000031','00000000-0000-4000-8000-000000000031','admin'),
 ('10000000-0000-4000-8000-000000000031','00000000-0000-4000-8000-000000000032','approver'),
 ('10000000-0000-4000-8000-000000000031','00000000-0000-4000-8000-000000000033','accountant');
insert into public.companies(id,organization_id,legal_name) values
 ('20000000-0000-4000-8000-000000000031','10000000-0000-4000-8000-000000000031','Invoice approval company');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status) values
 ('25000000-0000-4000-8000-000000000031','10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031','FY 2026','2026-01-01','2026-12-31','open');
insert into public.accounts(id,organization_id,company_id,code,name,account_type) values
 ('30000000-0000-4000-8000-000000000031','10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031','1100','Accounts Receivable','asset'),
 ('30000000-0000-4000-8000-000000000032','10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031','2100','Accounts Payable','liability'),
 ('30000000-0000-4000-8000-000000000033','10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031','4100','Sales','revenue'),
 ('30000000-0000-4000-8000-000000000034','10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031','1000','Cash at bank','asset');
insert into public.business_partners(id,organization_id,company_id,partner_code,partner_type,legal_name,currency)
values ('40000000-0000-4000-8000-000000000031','10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031','C-1','customer','Test customer','EGP');

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000031',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000031","role":"authenticated"}',true);
select * from public.create_commercial_invoice_draft(
 '10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031',
 '40000000-0000-4000-8000-000000000031','sales_invoice','INV-APPROVE-1','2026-06-01',null,'EGP',
 '[{"account_id":"30000000-0000-4000-8000-000000000033","description":"Services","quantity":"2","unit_price":"50","line_total":"100"}]'::jsonb
);
select * from public.create_commercial_invoice_draft(
 '10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031',
 '40000000-0000-4000-8000-000000000031','sales_invoice','INV-VOID-1','2026-06-02',null,'EGP',
 '[{"account_id":"30000000-0000-4000-8000-000000000033","description":"Duplicate service","quantity":"1","unit_price":"25","line_total":"25"}]'::jsonb
);

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000031',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000031","role":"authenticated"}',true);
select throws_ok(
 $$select * from public.approve_commercial_invoice('20000000-0000-4000-8000-000000000031',(select id from public.commercial_invoices where document_number='INV-APPROVE-1'))$$,
 '42501','Invoice creator cannot approve their own invoice','invoice creator cannot self-approve'
);

select is((select status from public.update_commercial_invoice_draft(
 '10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031',
 (select id from public.commercial_invoices where document_number='INV-APPROVE-1'),
 '40000000-0000-4000-8000-000000000031','INV-APPROVE-1','2026-06-01',null,'EGP',
 '[{"account_id":"30000000-0000-4000-8000-000000000033","description":"Updated services","quantity":"2","unit_price":"50","line_total":"100"}]'::jsonb
)), 'draft','unapproved invoice draft can be edited');
select is((select description from public.commercial_invoice_lines
 where invoice_id=(select id from public.commercial_invoices where document_number='INV-APPROVE-1')
 and line_number=1),'Updated services','editing atomically replaces invoice lines');
select is((select count(*)::integer from public.audit_events where event_type='commercial_invoice.draft_updated'
 and entity_id=(select id from public.commercial_invoices where document_number='INV-APPROVE-1')),
 1,'draft edit appends one audit event');

select throws_ok(
 $$select * from public.void_commercial_invoice_draft('20000000-0000-4000-8000-000000000031',(select id from public.commercial_invoices where document_number='INV-VOID-1') ,'bad')$$,
 '22023','Void reason must contain between 5 and 500 characters','voiding requires a meaningful reason'
);
select is((select status from public.void_commercial_invoice_draft(
 '20000000-0000-4000-8000-000000000031',(select id from public.commercial_invoices where document_number='INV-VOID-1'),'Duplicate source document')),
 'voided','draft invoice can be voided with an audit reason');
select is((select void_reason from public.commercial_invoices where document_number='INV-VOID-1'),
 'Duplicate source document','void reason is retained on the invoice record');
select throws_ok(
 $$select * from public.void_commercial_invoice_draft('20000000-0000-4000-8000-000000000031',(select id from public.commercial_invoices where document_number='INV-VOID-1') ,'Duplicate source document')$$,
 '22023','Only unapproved draft invoices can be voided','voiding is one-way and cannot repeat');
select is((select count(*)::integer from public.audit_events where event_type='commercial_invoice.voided'
 and entity_id=(select id from public.commercial_invoices where document_number='INV-VOID-1')),
 1,'void action creates one audit event');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000032',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000032","role":"authenticated"}',true);
select is((select status from public.approve_commercial_invoice(
 '20000000-0000-4000-8000-000000000031',(select id from public.commercial_invoices where document_number='INV-APPROVE-1'))),
 'approved','independent approver can approve invoice');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000033',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000033","role":"authenticated"}',true);

select throws_ok(
 $$select * from public.update_commercial_invoice_draft(
 '10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031',
 (select id from public.commercial_invoices where document_number='INV-APPROVE-1'),
 '40000000-0000-4000-8000-000000000031','INV-APPROVE-1','2026-06-01',null,'EGP',
 '[{"account_id":"30000000-0000-4000-8000-000000000033","description":"No edit after approval","quantity":"2","unit_price":"50","line_total":"100"}]'::jsonb
 )$$,
 '22023','Only unapproved, unlinked draft invoices can be edited','approved invoices cannot be edited'
);
select is((select count(*)::integer from public.journal_entries),0,'invoice approval does not create a journal entry');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000031',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000031","role":"authenticated"}',true);
select throws_ok(
 $$select * from public.create_commercial_invoice_journal_draft('20000000-0000-4000-8000-000000000031',(select id from public.commercial_invoices where document_number='INV-APPROVE-1'))$$,
 '22023','Customer receivable control account is missing or inactive','journal draft generation requires receivable mapping'
);
select is((select count(*)::integer from public.set_business_partner_control_accounts(
 '10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031',
 '40000000-0000-4000-8000-000000000031','30000000-0000-4000-8000-000000000031',null
)),1,'customer receivable control account can be configured');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000033',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000033","role":"authenticated"}',true);
select is((select status from public.create_commercial_invoice_journal_draft(
 '20000000-0000-4000-8000-000000000031',(select id from public.commercial_invoices where document_number='INV-APPROVE-1'))),
 'journal_draft_created','accountant can create linked journal draft after invoice approval');
select is((select count(*)::integer from public.journal_entries where status='draft'),1,'generated journal remains a draft');
select is((select count(*)::integer from public.journal_entry_lines where journal_entry_id=(select journal_entry_id from public.commercial_invoices where document_number='INV-APPROVE-1')),2,'sales journal has receivable debit and revenue credit');
select is((select sum(debit) from public.journal_entry_lines where journal_entry_id=(select journal_entry_id from public.commercial_invoices where document_number='INV-APPROVE-1')),100::numeric,'sales journal debits receivables for invoice total');
select is((select sum(credit) from public.journal_entry_lines where journal_entry_id=(select journal_entry_id from public.commercial_invoices where document_number='INV-APPROVE-1')),100::numeric,'sales journal credits revenue for invoice total');
select throws_ok(
 $$select * from public.create_commercial_invoice_journal_draft('20000000-0000-4000-8000-000000000031',(select id from public.commercial_invoices where document_number='INV-APPROVE-1'))$$,
 '22023','Approved invoice without a journal draft was not found','duplicate journal generation is prevented'
);


select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000032',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000032","role":"authenticated"}',true);
select * from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000031',
 (select journal_entry_id from public.commercial_invoices where document_number='INV-APPROVE-1')
);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000033',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000033","role":"authenticated"}',true);
select * from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000031',
 (select journal_entry_id from public.commercial_invoices where document_number='INV-APPROVE-1')
);
select throws_ok(
 $sql$select * from public.create_journal_reversal(
 '20000000-0000-4000-8000-000000000031',
 (select journal_entry_id from public.commercial_invoices where document_number='INV-APPROVE-1'),
 '25000000-0000-4000-8000-000000000031','2026-06-02','Attempt generic invoice reversal'
 )$sql$,
 '55000',
 'Journal entry is linked to an operational subledger; use a module-specific reversal workflow',
 'generic reversal is blocked for an invoice-linked journal'
);


-- Reversal is fail-closed on linked dependencies; pending requests block new activity.
-- Reversed payment allocations remain historical rows but no longer count as active invoice dependencies.
-- An active credit/debit note prevents invoice reversal until resolved.
select is((select status from public.create_commercial_credit_debit_note(
 '10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031',
 (select id from public.commercial_invoices where document_number='INV-APPROVE-1'),
 'sales_credit_note','SCN-BLOCK-REVERSAL','2026-06-02','Credit note must be resolved first',
 '[{"account_id":"30000000-0000-4000-8000-000000000033","description":"Allowance","quantity":"1","unit_price":"10","line_total":"10"}]'::jsonb
)), 'draft','credit note draft is created for the posted invoice');
select throws_ok(
 $noterev$select * from public.create_commercial_invoice_reversal(
 '20000000-0000-4000-8000-000000000031',
 (select id from public.commercial_invoices where document_number='INV-APPROVE-1'),
 '25000000-0000-4000-8000-000000000031','2026-06-03','Attempt with active credit note'
 )$noterev$,
 '55000','Void or reverse credit/debit notes before reversing the invoice',
 'invoice reversal is blocked while an active credit/debit note exists'
);
select is((select status from public.void_commercial_credit_debit_note_draft(
 '20000000-0000-4000-8000-000000000031',
 (select id from public.commercial_credit_debit_notes where note_number='SCN-BLOCK-REVERSAL'),
 'Resolve credit note before invoice reversal'
)), 'voided','draft credit note can be voided before invoice reversal');

select is((select is_cash_bank from public.set_cash_bank_account(
 '10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031',
 '30000000-0000-4000-8000-000000000034',true)),true,
 'cash account is explicitly classified for customer receipts');
select is((select status from public.create_commercial_payment(
 '10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031',
 '40000000-0000-4000-8000-000000000031','customer_receipt','RCT-INVOICE-REVERSAL','2026-06-03','EGP',10,
 '30000000-0000-4000-8000-000000000034',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('invoice_id',
  (select id from public.commercial_invoices where document_number='INV-APPROVE-1'),'amount','10'))
)), 'draft','customer receipt allocation is created against the posted invoice');
select throws_ok(
 $paymentrev$select * from public.create_commercial_invoice_reversal(
 '20000000-0000-4000-8000-000000000031',
 (select id from public.commercial_invoices where document_number='INV-APPROVE-1'),
 '25000000-0000-4000-8000-000000000031','2026-06-03','Attempt with active payment allocation'
 )$paymentrev$,
 '55000','Reverse or void payment allocations before reversing the invoice',
 'invoice reversal is blocked while a payment allocation remains active'
);
select is((select status from public.void_commercial_payment_draft(
 '20000000-0000-4000-8000-000000000031',
 (select id from public.commercial_payments where payment_number='RCT-INVOICE-REVERSAL'),
 'Release payment allocation before invoice reversal'
)), 'voided','unapproved payment draft can be voided before invoice reversal');



-- A draft reversal can be cancelled, audited, and safely retried.
select set_config('test.cancelled_invoice_reversal_id',(select reversal_journal_entry_id::text
 from public.create_commercial_invoice_reversal(
 '20000000-0000-4000-8000-000000000031',
 (select id from public.commercial_invoices where document_number='INV-APPROVE-1'),
 '25000000-0000-4000-8000-000000000031','2026-06-03','Invoice reversal draft to cancel'
 )),true);
select is((select status from public.cancel_commercial_invoice_reversal(
 '20000000-0000-4000-8000-000000000031',
 (select id from public.commercial_invoices where document_number='INV-APPROVE-1')
)), 'cancelled','unposted invoice reversal draft can be cancelled');
select is((select count(*)::integer from public.journal_entries
 where id=current_setting('test.cancelled_invoice_reversal_id')::uuid),
 0,'cancelled invoice reversal journal is deleted');
select is((select status from public.commercial_invoices where document_number='INV-APPROVE-1'),
 'journal_draft_created','cancelling invoice reversal leaves the source invoice posted');
select is((select count(*)::integer from public.audit_events
 where entity_type='commercial_invoice'
  and entity_id=(select id from public.commercial_invoices where document_number='INV-APPROVE-1')
  and event_type='commercial_invoice.reversal_draft_cancelled'),
 1,'invoice reversal draft cancellation writes one audit event');

-- An approved but unposted reversal is also cancellable; the source invoice
-- remains posted and the same invoice can start a fresh reversal request.
select set_config('test.cancelled_approved_invoice_reversal_id',(select reversal_journal_entry_id::text
 from public.create_commercial_invoice_reversal(
 '20000000-0000-4000-8000-000000000031',
 (select id from public.commercial_invoices where document_number='INV-APPROVE-1'),
 '25000000-0000-4000-8000-000000000031','2026-06-03','Approved invoice reversal draft to cancel'
 )),true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000032',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000032","role":"authenticated"}',true);
select is((select status from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000031',
 current_setting('test.cancelled_approved_invoice_reversal_id')::uuid
)), 'approved','invoice reversal draft can reach approved but unposted state');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000033',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000033","role":"authenticated"}',true);
select is((select status from public.cancel_commercial_invoice_reversal(
 '20000000-0000-4000-8000-000000000031',
 (select id from public.commercial_invoices where document_number='INV-APPROVE-1')
)), 'cancelled','approved but unposted invoice reversal can be cancelled');
select is((select count(*)::integer from public.journal_entries
 where id=current_setting('test.cancelled_approved_invoice_reversal_id')::uuid),
 0,'approved invoice reversal journal is deleted on cancellation');
select is((select count(*)::integer from public.audit_events
 where entity_type='commercial_invoice'
  and entity_id=(select id from public.commercial_invoices where document_number='INV-APPROVE-1')
  and event_type='commercial_invoice.reversal_draft_cancelled'),
 2,'each invoice reversal draft cancellation is audited');
select is((select status from public.commercial_invoices where document_number='INV-APPROVE-1'),
 'journal_draft_created','cancelling approved reversal still leaves source invoice posted');

select set_config('test.invoice_reversal_id',(select reversal_journal_entry_id::text
 from public.create_commercial_invoice_reversal(
 '20000000-0000-4000-8000-000000000031',
 (select id from public.commercial_invoices where document_number='INV-APPROVE-1'),
 '25000000-0000-4000-8000-000000000031','2026-06-03','Controlled invoice reversal'
 )),true);
select is((select status from public.journal_entries where id=current_setting('test.invoice_reversal_id')::uuid),
 'draft','invoice reversal creates a journal draft');
select is((select status from public.commercial_invoices where document_number='INV-APPROVE-1'),
 'journal_draft_created','invoice remains posted while reversal journal awaits approval');
select is((select sum(debit) from public.journal_entry_lines where journal_entry_id=current_setting('test.invoice_reversal_id')::uuid),
 100::numeric,'invoice reversal journal debits the revenue account');
select is((select sum(credit) from public.journal_entry_lines where journal_entry_id=current_setting('test.invoice_reversal_id')::uuid),
 100::numeric,'invoice reversal journal credits receivables');
select throws_ok(
 $pendingpayment$select * from public.create_commercial_payment(
 '10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031',
 '40000000-0000-4000-8000-000000000031','customer_receipt','RCT-DURING-REVERSAL','2026-06-03','EGP',5,
 '30000000-0000-4000-8000-000000000034',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('invoice_id',
  (select id from public.commercial_invoices where document_number='INV-APPROVE-1'),'amount','5'))
 )$pendingpayment$,
 '55000','Invoice reversal is pending; new payment allocations and credit/debit notes are blocked',
 'new payment allocations are blocked while invoice reversal is pending'
);
select throws_ok(
 $pendingnote$select * from public.create_commercial_credit_debit_note(
 '10000000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000031',
 (select id from public.commercial_invoices where document_number='INV-APPROVE-1'),
 'sales_credit_note','SCN-DURING-REVERSAL','2026-06-03','Must be blocked during pending reversal',
 '[{"account_id":"30000000-0000-4000-8000-000000000033","description":"Late allowance","quantity":"1","unit_price":"5","line_total":"5"}]'::jsonb
 )$pendingnote$,
 '55000','Invoice reversal is pending; new payment allocations and credit/debit notes are blocked',
 'new credit/debit notes are blocked while invoice reversal is pending'
);
select throws_ok(
 $duperev$select * from public.create_commercial_invoice_reversal(
 '20000000-0000-4000-8000-000000000031',
 (select id from public.commercial_invoices where document_number='INV-APPROVE-1'),
 '25000000-0000-4000-8000-000000000031','2026-06-03','Duplicate invoice reversal'
 )$duperev$,
 '23505','Invoice already has a reversal request',
 'duplicate invoice reversal requests are rejected'
);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000032',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000032","role":"authenticated"}',true);
select is((select status from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000031',current_setting('test.invoice_reversal_id')::uuid)),
 'approved','invoice reversal journal requires independent approval');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000033',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000033","role":"authenticated"}',true);
select is((select status from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000031',current_setting('test.invoice_reversal_id')::uuid)),
 'posted','posting invoice reversal journal completes GL reversal');
select is((select status from public.commercial_invoices where document_number='INV-APPROVE-1'),
 'reversed','invoice subledger is marked reversed only after GL reversal posts');
select throws_ok(
 $postedcancel$select * from public.cancel_commercial_invoice_reversal(
 '20000000-0000-4000-8000-000000000031',
 (select id from public.commercial_invoices where document_number='INV-APPROVE-1')
 )$postedcancel$,
 'P0002','Pending invoice reversal draft not found',
 'posted invoice reversal cannot be cancelled'
);
select ok((select reversed_at is not null and reversed_by='00000000-0000-4000-8000-000000000033'::uuid
 and reversal_journal_entry_id=current_setting('test.invoice_reversal_id')::uuid
 from public.commercial_invoices where document_number='INV-APPROVE-1'),
 'invoice stores reversal timestamp, posting actor and reversal journal');
select is((select count(*)::integer from public.commercial_invoice_balances
 where invoice_id=(select id from public.commercial_invoices where document_number='INV-APPROVE-1')),
 0,'reversed invoice is excluded from open receivable balances');
select is((select count(*)::integer from public.audit_events
 where entity_type='commercial_invoice'
  and entity_id=(select id from public.commercial_invoices where document_number='INV-APPROVE-1')
  and event_type='commercial_invoice.reversed'),
 1,'completed invoice reversal writes one audit event');
select throws_ok(
 $revrev$select * from public.create_journal_reversal(
 '20000000-0000-4000-8000-000000000031',current_setting('test.invoice_reversal_id')::uuid,
 '25000000-0000-4000-8000-000000000031','2026-06-03','Attempt generic reversal of invoice reversal'
 )$revrev$,
 '22023','Only original posted entries can be reversed',
 'generic reversal of invoice reversal journal is rejected'
);


select * from finish();
reset role;
rollback;
