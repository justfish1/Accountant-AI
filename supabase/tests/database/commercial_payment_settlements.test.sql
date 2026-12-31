begin;
select plan(73);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000041','authenticated','authenticated','payment-admin@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000042','authenticated','authenticated','payment-approver@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000043','authenticated','authenticated','payment-accountant@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000044','authenticated','authenticated','payment-outsider@example.invalid','',now(),now(),now());
insert into public.organizations(id,name) values ('10000000-0000-4000-8000-000000000041','Payment settlement tenant');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-000000000041','00000000-0000-4000-8000-000000000041','admin'),
 ('10000000-0000-4000-8000-000000000041','00000000-0000-4000-8000-000000000042','approver'),
 ('10000000-0000-4000-8000-000000000041','00000000-0000-4000-8000-000000000043','accountant');
insert into public.companies(id,organization_id,legal_name) values
 ('20000000-0000-4000-8000-000000000041','10000000-0000-4000-8000-000000000041','Payment settlement company');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status) values
 ('25000000-0000-4000-8000-000000000041','10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041','FY 2026','2026-01-01','2026-12-31','open');
insert into public.accounts(id,organization_id,company_id,code,name,account_type) values
 ('30000000-0000-4000-8000-000000000041','10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041','1100','Accounts Receivable','asset'),
 ('30000000-0000-4000-8000-000000000042','10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041','2100','Accounts Payable','liability'),
 ('30000000-0000-4000-8000-000000000043','10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041','4100','Sales','revenue'),
 ('30000000-0000-4000-8000-000000000044','10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041','1000','Bank','asset'),
 ('30000000-0000-4000-8000-000000000045','10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041','1001','Unclassified asset','asset');
insert into public.business_partners(id,organization_id,company_id,partner_code,partner_type,legal_name,currency)
values ('40000000-0000-4000-8000-000000000041','10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041','C-1','customer','Test customer','EGP');

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000043',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000043","role":"authenticated"}',true);

select is((select is_cash_bank from public.set_cash_bank_account(
 '10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 '30000000-0000-4000-8000-000000000044',true)),true,'cash/bank classification is explicitly enabled and audited');

select set_config('test.invoice_id', (select invoice_id::text from public.create_commercial_invoice_draft(
 '10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 '40000000-0000-4000-8000-000000000041','sales_invoice','INV-PAY-1','2026-06-01','2026-06-30','EGP',
 '[{"account_id":"30000000-0000-4000-8000-000000000043","description":"Services","quantity":"2","unit_price":"50","line_total":"100"}]'::jsonb
)), true);

select throws_ok(
 $$select * from public.create_commercial_payment(
 '10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 '40000000-0000-4000-8000-000000000041','customer_receipt','RCT-0','2026-06-02','EGP',40,
 '30000000-0000-4000-8000-000000000045',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('invoice_id',current_setting('test.invoice_id')::uuid,'amount','40'))
 )$$,
 '22023','Select an active account explicitly configured as cash or bank','unclassified asset account cannot be used as cash');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000042',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000042","role":"authenticated"}',true);
select is((select status from public.approve_commercial_invoice(
 '20000000-0000-4000-8000-000000000041',(select id from public.commercial_invoices where document_number='INV-PAY-1'))),
 'approved','independent invoice approver approves source invoice');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000043',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000043","role":"authenticated"}',true);
select is((select count(*)::integer from public.set_business_partner_control_accounts(
 '10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 '40000000-0000-4000-8000-000000000041','30000000-0000-4000-8000-000000000041',null)),1,
 'customer receivable account configured');

select is((select status from public.create_commercial_invoice_journal_draft(
 '20000000-0000-4000-8000-000000000041',(select id from public.commercial_invoices where document_number='INV-PAY-1'))),
 'journal_draft_created','invoice journal draft generated');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000042',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000042","role":"authenticated"}',true);
select is((select status from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000041',(select journal_entry_id from public.commercial_invoices where document_number='INV-PAY-1'))),
 'approved','invoice journal independently approved');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000043',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000043","role":"authenticated"}',true);
select is((select status from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000041',(select journal_entry_id from public.commercial_invoices where document_number='INV-PAY-1'))),
 'posted','invoice journal posted before settlement');

select is((select status from public.create_commercial_payment(
 '10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 '40000000-0000-4000-8000-000000000041','customer_receipt','RCT-1','2026-06-02','EGP',40,
 '30000000-0000-4000-8000-000000000044',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('invoice_id',current_setting('test.invoice_id')::uuid,'amount','40'))
 )), 'draft','customer receipt created as draft with allocation');
select is((select reserved_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),
 40::numeric,'draft receipt reserves allocation without reducing settled balance');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000043',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000043","role":"authenticated"}',true);
select throws_ok(
 $$select * from public.approve_commercial_payment('20000000-0000-4000-8000-000000000041',
 (select id from public.commercial_payments where payment_number='RCT-1'))$$,
 '42501','Payment creator cannot approve their own payment','payment creator cannot self-approve');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000041',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000041","role":"authenticated"}',true);
select is((select status from public.approve_commercial_payment(
 '20000000-0000-4000-8000-000000000041',(select id from public.commercial_payments where payment_number='RCT-1'))),
 'approved','independent approver approves receipt');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000043',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000043","role":"authenticated"}',true);
select is((select status from public.create_commercial_payment_journal_draft(
 '20000000-0000-4000-8000-000000000041',(select id from public.commercial_payments where payment_number='RCT-1'))),
 'journal_draft_created','receipt generates linked journal draft only');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000041',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000041","role":"authenticated"}',true);
select is((select status from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000041',(select journal_entry_id from public.commercial_payments where payment_number='RCT-1'))),
 'approved','receipt journal independently approved');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000043',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000043","role":"authenticated"}',true);
select is((select status from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000041',(select journal_entry_id from public.commercial_payments where payment_number='RCT-1'))),
 'posted','receipt journal posted through existing journal workflow');
select throws_ok(
 $$select * from public.create_journal_reversal(
 '20000000-0000-4000-8000-000000000041',
 (select journal_entry_id from public.commercial_payments where payment_number='RCT-1'),
 '25000000-0000-4000-8000-000000000041','2026-06-03','Attempt generic receipt reversal'
 )$$,
 '55000',
 'Journal entry is linked to an operational subledger; use a module-specific reversal workflow',
 'generic reversal is blocked for a commercial payment journal'
);


select is((select status from public.create_commercial_credit_debit_note(
 '10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 current_setting('test.invoice_id')::uuid,'sales_credit_note','SCN-PAY-DRAFT','2026-06-03',
 'Customer allowance reserved before receipt',
 '[{"account_id":"30000000-0000-4000-8000-000000000043","description":"Customer allowance","quantity":"1","unit_price":"20","line_total":"20"}]'::jsonb
)), 'draft','draft credit note is recorded before a later payment allocation');
select ok(
 (select reserved_credit_note_amount from public.commercial_invoice_balances where invoice_id=current_setting('test.invoice_id')::uuid)=20::numeric
 and (select available_to_allocate from public.commercial_invoice_balances where invoice_id=current_setting('test.invoice_id')::uuid)=40::numeric,
 'draft credit note reserves invoice allocation headroom in the balance view'
);
select throws_ok(
 $sql$select * from public.create_commercial_payment(
 '10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 '40000000-0000-4000-8000-000000000041','customer_receipt','RCT-AFTER-CREDIT-DRAFT','2026-06-03','EGP',41,
 '30000000-0000-4000-8000-000000000044',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('invoice_id',current_setting('test.invoice_id')::uuid,'amount','41'))
 )$sql$,
 '22023','Allocation exceeds the remaining invoice balance',
 'payment after a draft credit note cannot allocate more than the net balance'
);
select is((select status from public.void_commercial_credit_debit_note_draft(
 '20000000-0000-4000-8000-000000000041',
 (select id from public.commercial_credit_debit_notes where note_number='SCN-PAY-DRAFT'),
 'Release draft note reservation'
)), 'voided','voiding a draft credit note releases its reserved allocation headroom');
select is((select available_to_allocate from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),60::numeric,
 'voided draft credit note no longer reserves invoice allocation headroom');

select is((select status from public.create_commercial_credit_debit_note(
 '10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 current_setting('test.invoice_id')::uuid,'sales_credit_note','SCN-PAY-APPROVED','2026-06-04',
 'Approved customer allowance reserved before later payment',
 '[{"account_id":"30000000-0000-4000-8000-000000000043","description":"Approved allowance","quantity":"1","unit_price":"20","line_total":"20"}]'::jsonb
)), 'draft','second credit note starts as draft');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000042',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000042","role":"authenticated"}',true);
select is((select status from public.approve_commercial_credit_debit_note(
 '20000000-0000-4000-8000-000000000041',
 (select id from public.commercial_credit_debit_notes where note_number='SCN-PAY-APPROVED')
)), 'approved','independent approver approves credit note');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000043',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000043","role":"authenticated"}',true);
select ok(
 (select reserved_credit_note_amount from public.commercial_invoice_balances where invoice_id=current_setting('test.invoice_id')::uuid)=20::numeric
 and (select available_to_allocate from public.commercial_invoice_balances where invoice_id=current_setting('test.invoice_id')::uuid)=40::numeric,
 'approved credit note continues to reserve invoice allocation headroom'
);
select throws_ok(
 $sql$select * from public.create_commercial_payment(
 '10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 '40000000-0000-4000-8000-000000000041','customer_receipt','RCT-AFTER-CREDIT-APPROVED','2026-06-04','EGP',41,
 '30000000-0000-4000-8000-000000000044',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('invoice_id',current_setting('test.invoice_id')::uuid,'amount','41'))
 )$sql$,
 '22023','Allocation exceeds the remaining invoice balance',
 'payment after an approved credit note cannot allocate more than the net balance'
);

select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=(select id from public.commercial_invoices where document_number='INV-PAY-1')),
 60::numeric,'invoice balance reflects posted receipt only');
select is((select available_to_allocate from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),
 40::numeric,'posted receipt plus approved credit note reduces available allocation balance');
select is((select overdue_over_90 from public.commercial_invoice_aging
 where partner_id='40000000-0000-4000-8000-000000000041' and document_type='sales_invoice' and currency='EGP'),
 60::numeric,'aging report places overdue invoice in over-90-day bucket');

select throws_ok(
 $$select * from public.create_commercial_payment(
 '10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 '40000000-0000-4000-8000-000000000041','customer_receipt','RCT-OVER','2026-06-03','EGP',61,
 '30000000-0000-4000-8000-000000000044',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('invoice_id',current_setting('test.invoice_id')::uuid,'amount','61'))
 )$$,
 '22023','Allocation exceeds the remaining invoice balance','over-allocation is rejected');

select is((select status from public.create_commercial_payment(
 '10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 '40000000-0000-4000-8000-000000000041','customer_receipt','RCT-UNALLOC','2026-06-04','EGP',50,
 '30000000-0000-4000-8000-000000000044',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('invoice_id',current_setting('test.invoice_id')::uuid,'amount','10'))
 )), 'draft','under-allocated payment can remain a draft');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000041',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000041","role":"authenticated"}',true);
select throws_ok(
 $$select * from public.approve_commercial_payment('20000000-0000-4000-8000-000000000041',
 (select id from public.commercial_payments where payment_number='RCT-UNALLOC'))$$,
 '22023','Payment must be fully allocated before approval','unapplied payment cannot be approved');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000043',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000043","role":"authenticated"}',true);
select is((select status from public.void_commercial_payment_draft(
 '20000000-0000-4000-8000-000000000041',
 (select id from public.commercial_payments where payment_number='RCT-UNALLOC'),
 'Unallocated test receipt')),
 'voided','unapproved payment draft can be voided with audit reason');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000044',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000044","role":"authenticated"}',true);
select is((select count(*)::integer from public.commercial_payments),0,
 'non-member cannot read tenant payment records');
select ok(not has_table_privilege('authenticated','public.commercial_payments','INSERT')
  and not has_table_privilege('authenticated','public.commercial_payment_allocations','INSERT'),
 'authenticated clients cannot directly insert payment or allocation rows');


select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000043',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000043","role":"authenticated"}',true);
select is((select status from public.create_commercial_credit_debit_note(
 '10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 current_setting('test.invoice_id')::uuid,'sales_debit_note','SDN-PAY-POSTED','2026-06-05',
 'Additional customer charge increases receivable',
 '[{"account_id":"30000000-0000-4000-8000-000000000043","description":"Additional charge","quantity":"1","unit_price":"10","line_total":"10"}]'::jsonb
)), 'draft','sales debit note starts as a draft');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000042',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000042","role":"authenticated"}',true);
select is((select status from public.approve_commercial_credit_debit_note(
 '20000000-0000-4000-8000-000000000041',
 (select id from public.commercial_credit_debit_notes where note_number='SDN-PAY-POSTED')
)), 'approved','independent approver approves sales debit note');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000043',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000043","role":"authenticated"}',true);
select is((select status from public.create_commercial_credit_debit_note_journal_draft(
 '20000000-0000-4000-8000-000000000041',
 (select id from public.commercial_credit_debit_notes where note_number='SDN-PAY-POSTED')
)), 'journal_draft_created','sales debit note generates a journal draft');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000042',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000042","role":"authenticated"}',true);
select is((select status from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000041',
 (select journal_entry_id from public.commercial_credit_debit_notes where note_number='SDN-PAY-POSTED')
)), 'approved','sales debit note journal is independently approved');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000043',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000043","role":"authenticated"}',true);
select is((select status from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000041',
 (select journal_entry_id from public.commercial_credit_debit_notes where note_number='SDN-PAY-POSTED')
)), 'posted','sales debit note journal is posted before settlement');
select is((select available_to_allocate from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),50::numeric,
 'posted debit note increases available invoice allocation headroom');
select is((select status from public.create_commercial_payment(
 '10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 '40000000-0000-4000-8000-000000000041','customer_receipt','RCT-DEBIT-NOTE','2026-06-05','EGP',45,
 '30000000-0000-4000-8000-000000000044',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('invoice_id',current_setting('test.invoice_id')::uuid,'amount','45'))
)), 'draft','payment can allocate against the increased balance from a posted debit note');
select is((select status from public.void_commercial_payment_draft(
 '20000000-0000-4000-8000-000000000041',
 (select id from public.commercial_payments where payment_number='RCT-DEBIT-NOTE'),
 'Release debit note allocation test'
)), 'voided','test payment draft is voided and releases its allocation');


select set_config('test.payment_settled_before_reversal',
 (select settled_amount::text from public.commercial_invoice_balances
  where invoice_id=current_setting('test.invoice_id')::uuid),true);
select set_config('test.payment_available_before_reversal',
 (select available_to_allocate::text from public.commercial_invoice_balances
  where invoice_id=current_setting('test.invoice_id')::uuid),true);

-- An actively reconciled bank movement must be unreconciled before its
-- commercial payment can enter the reversal workflow.
select is((select status from public.create_bank_reconciliation_statement(
 '10000000-0000-4000-8000-000000000041',
 '20000000-0000-4000-8000-000000000041',
 (select cash_account_id from public.commercial_payments where payment_number='RCT-1'),
 'BANK-PAYMENT-REVERSAL-GUARD','2026-06-01','2026-06-30',0,40
)), 'draft','bank statement for the posted customer receipt is created');
select set_config('test.payment_bank_statement',
 (select id::text from public.bank_reconciliation_statements
  where statement_number='BANK-PAYMENT-REVERSAL-GUARD'),true);
select set_config('test.payment_bank_line',
 (select line_id::text from public.add_bank_reconciliation_line(
  '20000000-0000-4000-8000-000000000041',
  current_setting('test.payment_bank_statement')::uuid,
  '2026-06-03','Customer receipt RCT-1','BANK-PAYMENT-REVERSAL-GUARD-LINE',40
 )),true);
select is((select status from public.match_bank_reconciliation_line(
 '20000000-0000-4000-8000-000000000041',
 current_setting('test.payment_bank_line')::uuid,
 (select jl.id from public.journal_entry_lines jl
  join public.commercial_payments p
    on p.journal_entry_id=jl.journal_entry_id and p.company_id=jl.company_id
  where p.payment_number='RCT-1' and jl.account_id=p.cash_account_id
    and jl.debit-jl.credit=40
  limit 1)
)), 'matched','posted customer receipt bank line is reconciled');
select throws_ok(
 $payment_bank_reversal$select * from public.create_commercial_payment_reversal(
 '20000000-0000-4000-8000-000000000041',
 (select id from public.commercial_payments where payment_number='RCT-1'),
 '25000000-0000-4000-8000-000000000041','2026-06-03',
 'Cannot reverse an actively reconciled payment'
 )$payment_bank_reversal$,
 '55000','Void active bank reconciliation matches before reversing the payment',
 'actively reconciled payment cannot enter the reversal workflow'
);
select is((select status from public.void_bank_reconciliation_statement(
 '20000000-0000-4000-8000-000000000041',
 current_setting('test.payment_bank_statement')::uuid,
 'Unreconcile customer receipt before controlled reversal'
)), 'voided','bank statement can be voided before payment reversal');
 
select set_config('test.cancelled_payment_reversal_id',r.reversal_journal_entry_id::text,true)
from public.create_commercial_payment_reversal(
 '20000000-0000-4000-8000-000000000041',
 (select id from public.commercial_payments where payment_number='RCT-1'),
 '25000000-0000-4000-8000-000000000041',
 '2026-06-03',
 'Draft payment reversal to cancel before retry'
) r;
select is((select status from public.cancel_commercial_payment_reversal(
 '20000000-0000-4000-8000-000000000041',
 (select id from public.commercial_payments where payment_number='RCT-1')
)), 'cancelled','unposted commercial payment reversal draft can be cancelled');
select is((select count(*)::integer from public.journal_entries
 where id=current_setting('test.cancelled_payment_reversal_id')::uuid),
 0,'cancelled payment reversal journal is deleted');
select is((select status from public.commercial_payments where payment_number='RCT-1'),
 'journal_draft_created','cancelling a draft leaves the original payment posted');
select is((select settled_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),
 current_setting('test.payment_settled_before_reversal')::numeric,
 'cancelling a payment reversal draft leaves invoice settlement unchanged');
select is((select count(*)::integer from public.audit_events
 where entity_type='commercial_payment'
  and entity_id=(select id from public.commercial_payments where payment_number='RCT-1')
  and event_type='commercial_payment.reversal_draft_cancelled'),
 1,'payment reversal draft cancellation writes one audit event');
select is((select count(*)::integer from public.list_commercial_payment_reversal_requests(
 '20000000-0000-4000-8000-000000000041'
) where payment_id=(select id from public.commercial_payments where payment_number='RCT-1')),
 0,'cancelled payment reversal draft is absent from pending status list');

select
 set_config('test.payment_reversal_journal',r.reversal_journal_entry_id::text,true),
 set_config('test.payment_reversal_status',r.status,true)
from public.create_commercial_payment_reversal(
 '20000000-0000-4000-8000-000000000041',
 (select id from public.commercial_payments where payment_number='RCT-1'),
 '25000000-0000-4000-8000-000000000041',
 '2026-06-03',
 'Reverse customer receipt after settlement review'
) r;
select is(current_setting('test.payment_reversal_status'),'reversal_draft_created',
 'module-specific payment reversal creates a controlled draft request');

-- Once a reversal draft exists, the original bank movement cannot be newly
-- reconciled while the reversal remains pending.
select is((select status from public.create_bank_reconciliation_statement(
 '10000000-0000-4000-8000-000000000041',
 '20000000-0000-4000-8000-000000000041',
 (select cash_account_id from public.commercial_payments where payment_number='RCT-1'),
 'BANK-PENDING-PAYMENT-REVERSAL','2026-06-01','2026-06-30',0,40
)), 'draft','bank statement for pending payment reversal is created');
select set_config('test.pending_payment_bank_statement',
 (select id::text from public.bank_reconciliation_statements
  where statement_number='BANK-PENDING-PAYMENT-REVERSAL'),true);
select set_config('test.pending_payment_bank_line',
 (select line_id::text from public.add_bank_reconciliation_line(
  '20000000-0000-4000-8000-000000000041',
  current_setting('test.pending_payment_bank_statement')::uuid,
  '2026-06-03','Customer receipt pending reversal','BANK-PENDING-REVERSAL-LINE',40
 )),true);
select throws_ok(
 $pending_payment_bank_match$select * from public.match_bank_reconciliation_line(
 '20000000-0000-4000-8000-000000000041',
 current_setting('test.pending_payment_bank_line')::uuid,
 (select jl.id from public.journal_entry_lines jl
  join public.commercial_payments p
    on p.journal_entry_id=jl.journal_entry_id and p.company_id=jl.company_id
  where p.payment_number='RCT-1' and jl.account_id=p.cash_account_id
    and jl.debit-jl.credit=40
  limit 1)
 )$pending_payment_bank_match$,
 '55000','Payment journal is pending reversal or already reversed and cannot be reconciled',
 'pending payment reversal blocks new bank reconciliation matches'
);
select is((select status from public.void_bank_reconciliation_statement(
 '20000000-0000-4000-8000-000000000041',
 current_setting('test.pending_payment_bank_statement')::uuid,
 'Close test statement after pending reversal guard'
)), 'voided','pending-reversal bank statement can be voided after guard test');

select is((select count(*)::integer from public.list_commercial_payment_reversal_requests(
 '20000000-0000-4000-8000-000000000041'
) where payment_id=(select id from public.commercial_payments where payment_number='RCT-1')),
 1,'authorized tenant can see its pending payment reversal draft');
select is((select journal_status from public.list_commercial_payment_reversal_requests(
 '20000000-0000-4000-8000-000000000041'
) where payment_id=(select id from public.commercial_payments where payment_number='RCT-1')),
 'draft','pending reversal status exposes journal lifecycle only');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000044',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000044","role":"authenticated"}',true);
select throws_ok(
 $denied$select * from public.list_commercial_payment_reversal_requests('20000000-0000-4000-8000-000000000041')$denied$,
 '42501','Accounting access required',
 'non-member cannot read pending payment reversal requests'
);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000041',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000041","role":"authenticated"}',true);
select is((select status from public.journal_entries
 where id=current_setting('test.payment_reversal_journal')::uuid),
 'draft','payment reversal creates a draft journal for independent approval');
select is((select settled_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),
 current_setting('test.payment_settled_before_reversal')::numeric,
 'invoice remains settled while payment reversal journal is only a draft');
select throws_ok(
 $paydup$select * from public.create_commercial_payment_reversal(
 '20000000-0000-4000-8000-000000000041',
 (select id from public.commercial_payments where payment_number='RCT-1'),
 '25000000-0000-4000-8000-000000000041','2026-06-03','Duplicate payment reversal'
 )$paydup$,
 '23505','Payment already has a reversal request',
 'duplicate payment reversal requests are rejected'
);

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000041',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000041","role":"authenticated"}',true);
select is((select status from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000041',
 current_setting('test.payment_reversal_journal')::uuid)),
 'approved','payment reversal journal requires independent approval');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000043',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000043","role":"authenticated"}',true);
select is((select status from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000041',
 current_setting('test.payment_reversal_journal')::uuid)),
 'posted','posting approved payment reversal completes the GL reversal');

select is((select status from public.commercial_payments
 where payment_number='RCT-1'),'reversed',
 'payment becomes reversed only after its linked reversal journal posts');
select is((select reversal_journal_entry_id from public.commercial_payments
 where payment_number='RCT-1'),current_setting('test.payment_reversal_journal')::uuid,
 'payment records the posted reversal journal');
select ok((select reversed_at is not null
 and reversed_by='00000000-0000-4000-8000-000000000043'::uuid
 from public.commercial_payments where payment_number='RCT-1'),
 'payment reversal records posting actor and timestamp');
select is((select settled_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),
 0::numeric,'posted payment reversal restores the invoice settled balance');
select is((select reserved_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),
 0::numeric,'reversed payment allocations no longer reserve invoice balance');
select is((select available_to_allocate from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),
 current_setting('test.payment_available_before_reversal')::numeric+40,
 'posted payment reversal restores exactly the payment allocation headroom');
select is((select count(*)::integer from public.commercial_payment_allocations a
 join public.commercial_payments p on p.id=a.payment_id and p.company_id=a.company_id
 where p.payment_number='RCT-1'),1,
 'original payment allocation remains stored as audit evidence');

select throws_ok(
 $payrevrev$select * from public.create_journal_reversal(
 '20000000-0000-4000-8000-000000000041',
 current_setting('test.payment_reversal_journal')::uuid,
 '25000000-0000-4000-8000-000000000041','2026-06-03','Reverse the payment reversal'
 )$payrevrev$,
 '22023','Only original posted entries can be reversed',
 'generic reversal of a module-specific payment reversal is rejected'
);
select is((select count(*)::integer from public.audit_events
 where entity_type='commercial_payment'
  and entity_id=(select id from public.commercial_payments where payment_number='RCT-1')
  and event_type='commercial_payment.reversed'),
 1,'completed payment reversal writes one audit event');

select is((select status from public.create_commercial_payment(
 '10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 '40000000-0000-4000-8000-000000000041','customer_receipt','RCT-AFTER-REVERSAL','2026-06-06','EGP',51,
 '30000000-0000-4000-8000-000000000044',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('invoice_id',current_setting('test.invoice_id')::uuid,'amount','51'))
)), 'draft','new payment allocation can reuse headroom released by reversed payment');

select * from finish();
reset role;
rollback;
