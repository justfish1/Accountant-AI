begin;
select plan(58);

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
 ('30000000-0000-4000-8000-000000000045','10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041','1001','Unclassified asset','asset'),
 ('30000000-0000-4000-8000-000000000046','10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041','5100','Office Supplies Expense','expense');
insert into public.business_partners(id,organization_id,company_id,partner_code,partner_type,legal_name,currency)
values
 ('40000000-0000-4000-8000-000000000041','10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041','C-1','customer','Test customer','EGP'),
 ('40000000-0000-4000-8000-000000000042','10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041','S-1','supplier','Test supplier','EGP');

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

select set_config('test.payment_reversal_id', (select entry_id::text from public.create_journal_reversal(
 '20000000-0000-4000-8000-000000000041',
 (select journal_entry_id from public.commercial_payments where payment_number='RCT-1'),
 '25000000-0000-4000-8000-000000000041','2026-06-05','Reverse synthetic customer receipt')), true);

select ok((select not journal_reversed from public.commercial_payments where payment_number='RCT-1'),
 'customer payment remains active while reversal is only a draft');

select throws_ok(
 $q$select * from public.create_journal_reversal(
 '20000000-0000-4000-8000-000000000041',
 (select journal_entry_id from public.commercial_payments where payment_number='RCT-1'),
 '25000000-0000-4000-8000-000000000041','2026-06-05','Duplicate customer receipt reversal')$q$,
 '23505','Journal entry has already been reversed',
 'duplicate customer payment reversal is rejected');
select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),
 60::numeric,'reversal draft does not release the settlement before posting');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000042',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000042","role":"authenticated"}',true);
select is((select status from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000041',current_setting('test.payment_reversal_id')::uuid)),
 'approved','payment journal reversal requires independent approval');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000043',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000043","role":"authenticated"}',true);

select is((select status from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000041',
 current_setting('test.payment_reversal_id')::uuid)),
 'posted','posted payment journal reversal releases the settlement');

select ok((select journal_reversed from public.commercial_payments where payment_number='RCT-1'),
 'payment is marked reversed only after its reversal journal posts');
select is((select count(*)::integer from public.audit_events
 where event_type='commercial_payment.journal_reversed'
   and entity_id=(select id from public.commercial_payments where payment_number='RCT-1')
   and details->>'reversal_journal_entry_id'=current_setting('test.payment_reversal_id')),1,
 'customer payment journal reversal is recorded in the audit trail');

select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),
 100::numeric,'reversing a posted receipt restores the invoice outstanding balance');

select is((select reserved_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),
 0::numeric,'reversing a posted receipt releases its reserved allocation');

select is((select status from public.create_commercial_payment(
 '10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 '40000000-0000-4000-8000-000000000041','customer_receipt','RCT-REPLACEMENT','2026-06-06','EGP',40,
 '30000000-0000-4000-8000-000000000044',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('invoice_id',current_setting('test.invoice_id')::uuid,'amount','40'))
)), 'draft','reversed receipt allocation can be reallocated to a replacement payment');

select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=(select id from public.commercial_invoices where document_number='INV-PAY-1')),
 100::numeric,'invoice balance reflects posted receipt reversal');
select is((select available_to_allocate from public.commercial_invoice_balances
 where invoice_id=current_setting('test.invoice_id')::uuid),
 60::numeric,'posted receipt updates available allocation balance');
select is((select overdue_over_90 from public.commercial_invoice_aging
 where partner_id='40000000-0000-4000-8000-000000000041' and document_type='sales_invoice' and currency='EGP'),
 100::numeric,'aging report reflects the restored overdue balance after receipt reversal');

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


-- Exercise the supplier-payment path end to end against a posted purchase bill.
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000043',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000043","role":"authenticated"}',true);
select is((select count(*)::integer from public.set_business_partner_control_accounts(
 '10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 '40000000-0000-4000-8000-000000000042',null,'30000000-0000-4000-8000-000000000042')),1,
 'supplier payable account configured');

select set_config('test.purchase_invoice_id', (select invoice_id::text from public.create_commercial_invoice_draft(
 '10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 '40000000-0000-4000-8000-000000000042','purchase_bill','BILL-PAY-1','2026-06-01','2026-06-30','EGP',
 '[{"account_id":"30000000-0000-4000-8000-000000000046","description":"Office supplies","quantity":"2","unit_price":"50","line_total":"100"}]'::jsonb
)), true);

select throws_ok(
 $q$select * from public.create_commercial_payment(
 '10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 '40000000-0000-4000-8000-000000000041','supplier_payment','SPY-WRONG-PARTNER','2026-06-02','EGP',1,
 '30000000-0000-4000-8000-000000000044',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('invoice_id',current_setting('test.purchase_invoice_id')::uuid,'amount','1'))
 )$q$,
 '22023','Active partner type does not match payment',
 'customer partner cannot be used for a supplier payment');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000042',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000042","role":"authenticated"}',true);
select is((select status from public.approve_commercial_invoice(
 '20000000-0000-4000-8000-000000000041',current_setting('test.purchase_invoice_id')::uuid)),
 'approved','independent approver approves purchase bill');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000043',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000043","role":"authenticated"}',true);
select is((select status from public.create_commercial_invoice_journal_draft(
 '20000000-0000-4000-8000-000000000041',current_setting('test.purchase_invoice_id')::uuid)),
 'journal_draft_created','purchase bill journal draft generated');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000042',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000042","role":"authenticated"}',true);
select is((select status from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000041',(select journal_entry_id from public.commercial_invoices where id=current_setting('test.purchase_invoice_id')::uuid))),
 'approved','purchase bill journal independently approved');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000043',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000043","role":"authenticated"}',true);
select is((select status from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000041',(select journal_entry_id from public.commercial_invoices where id=current_setting('test.purchase_invoice_id')::uuid))),
 'posted','purchase bill journal posted');

select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.purchase_invoice_id')::uuid),100::numeric,
 'posted purchase bill starts with full payable balance');

select is((select status from public.create_commercial_payment(
 '10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 '40000000-0000-4000-8000-000000000042','supplier_payment','SPY-1','2026-06-02','EGP',40,
 '30000000-0000-4000-8000-000000000044',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('invoice_id',current_setting('test.purchase_invoice_id')::uuid,'amount','40'))
 )), 'draft','supplier payment created as draft with allocation');

select is((select reserved_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.purchase_invoice_id')::uuid),
 40::numeric,'draft supplier payment reserves allocation without reducing settled balance');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000041',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000041","role":"authenticated"}',true);
select is((select status from public.approve_commercial_payment(
 '20000000-0000-4000-8000-000000000041',(select id from public.commercial_payments where payment_number='SPY-1'))),
 'approved','independent approver approves supplier payment');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000043',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000043","role":"authenticated"}',true);
select is((select status from public.create_commercial_payment_journal_draft(
 '20000000-0000-4000-8000-000000000041',(select id from public.commercial_payments where payment_number='SPY-1'))),
 'journal_draft_created','supplier payment generates linked journal draft');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000041',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000041","role":"authenticated"}',true);
select is((select status from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000041',(select journal_entry_id from public.commercial_payments where payment_number='SPY-1'))),
 'approved','supplier payment journal independently approved');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000043',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000043","role":"authenticated"}',true);
select is((select status from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000041',(select journal_entry_id from public.commercial_payments where payment_number='SPY-1'))),
 'posted','supplier payment journal posted through existing journal workflow');

select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.purchase_invoice_id')::uuid),60::numeric,
 'posted supplier payment reduces payable balance');

select set_config('test.supplier_payment_reversal_id', (select entry_id::text from public.create_journal_reversal(
 '20000000-0000-4000-8000-000000000041',
 (select journal_entry_id from public.commercial_payments where payment_number='SPY-1'),
 '25000000-0000-4000-8000-000000000041','2026-06-05','Reverse synthetic supplier payment')), true);

select ok((select not journal_reversed from public.commercial_payments where payment_number='SPY-1'),
 'supplier payment remains active while reversal is only a draft');

select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.purchase_invoice_id')::uuid),60::numeric,
 'supplier reversal draft does not release payable before posting');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000041',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000041","role":"authenticated"}',true);
select is((select status from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000041',current_setting('test.supplier_payment_reversal_id')::uuid)),
 'approved','supplier payment reversal requires independent approval');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000043',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000043","role":"authenticated"}',true);
select is((select status from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000041',current_setting('test.supplier_payment_reversal_id')::uuid)),
 'posted','posted supplier payment reversal releases payable settlement');

select ok((select journal_reversed from public.commercial_payments where payment_number='SPY-1'),
 'supplier payment is marked reversed only after reversal journal posts');
select is((select count(*)::integer from public.audit_events
 where event_type='commercial_payment.journal_reversed'
   and entity_id=(select id from public.commercial_payments where payment_number='SPY-1')
   and details->>'reversal_journal_entry_id'=current_setting('test.supplier_payment_reversal_id')),1,
 'supplier payment journal reversal is recorded in the audit trail');

select is((select outstanding_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.purchase_invoice_id')::uuid),100::numeric,
 'reversing supplier payment restores payable balance');

select is((select reserved_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.purchase_invoice_id')::uuid),0::numeric,
 'reversing supplier payment releases reserved payable allocation');

select is((select status from public.create_commercial_payment(
 '10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 '40000000-0000-4000-8000-000000000042','supplier_payment','SPY-REPLACEMENT','2026-06-06','EGP',20,
 '30000000-0000-4000-8000-000000000044',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('invoice_id',current_setting('test.purchase_invoice_id')::uuid,'amount','20'))
)), 'draft','reversed supplier payment allocation can be reassigned');

select is((select reserved_amount from public.commercial_invoice_balances
 where invoice_id=current_setting('test.purchase_invoice_id')::uuid),20::numeric,
 'replacement supplier payment reserves the newly allocated amount');

select is((select overdue_over_90 from public.commercial_invoice_aging
 where partner_id='40000000-0000-4000-8000-000000000042' and document_type='purchase_bill' and currency='EGP'),
 100::numeric,'supplier aging report reflects restored payable after payment reversal');

select * from finish();
reset role;
rollback;
