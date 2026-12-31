begin;
select plan(23);
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000071','authenticated','authenticated','bank-admin@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000072','authenticated','authenticated','bank-accountant@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000073','authenticated','authenticated','bank-outsider@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000074','authenticated','authenticated','bank-approver@example.invalid','',now(),now(),now());
insert into public.organizations(id,name) values ('10000000-0000-4000-8000-000000000071','Bank reconciliation tenant');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-000000000071','00000000-0000-4000-8000-000000000071','admin'),
 ('10000000-0000-4000-8000-000000000071','00000000-0000-4000-8000-000000000072','accountant'),
 ('10000000-0000-4000-8000-000000000071','00000000-0000-4000-8000-000000000074','approver');
insert into public.companies(id,organization_id,legal_name) values
 ('20000000-0000-4000-8000-000000000071','10000000-0000-4000-8000-000000000071','Bank reconciliation company');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status) values
 ('25000000-0000-4000-8000-000000000071','10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','FY 2026','2026-01-01','2026-12-31','open');
insert into public.accounts(id,organization_id,company_id,code,name,account_type,is_cash_bank) values
 ('30000000-0000-4000-8000-000000000071','10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','1000','Main bank','asset',true),
 ('30000000-0000-4000-8000-000000000072','10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','4100','Sales','revenue',false);

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000072',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000072","role":"authenticated"}',true);

-- Build posted bank movements through the real journal workflow; posted journal lines are immutable.
select set_config('test.entry_one',created.entry_id::text,true)
from public.create_journal_draft(
 '10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071',
 '25000000-0000-4000-8000-000000000071','2026-06-02','Bank receipt 25',
 pg_catalog.jsonb_build_array(
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000071','debit',25,'credit',0),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000072','debit',0,'credit',25)
 )) as created;
select set_config('test.entry_two',created.entry_id::text,true)
from public.create_journal_draft(
 '10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071',
 '25000000-0000-4000-8000-000000000071','2026-06-03','Bank receipt 10',
 pg_catalog.jsonb_build_array(
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000071','debit',10,'credit',0),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000072','debit',0,'credit',10)
 )) as created;
select set_config('test.entry_three',created.entry_id::text,true)
from public.create_journal_draft(
 '10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071',
 '25000000-0000-4000-8000-000000000071','2026-06-04','Bank receipt 5',
 pg_catalog.jsonb_build_array(
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000071','debit',5,'credit',0),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000072','debit',0,'credit',5)
 )) as created;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000074',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000074","role":"authenticated"}',true);
select public.approve_journal_entry('20000000-0000-4000-8000-000000000071',current_setting('test.entry_one')::uuid);
select public.approve_journal_entry('20000000-0000-4000-8000-000000000071',current_setting('test.entry_two')::uuid);
select public.approve_journal_entry('20000000-0000-4000-8000-000000000071',current_setting('test.entry_three')::uuid);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000071',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000071","role":"authenticated"}',true);
select public.post_journal_entry('20000000-0000-4000-8000-000000000071',current_setting('test.entry_one')::uuid);
select public.post_journal_entry('20000000-0000-4000-8000-000000000071',current_setting('test.entry_two')::uuid);
select public.post_journal_entry('20000000-0000-4000-8000-000000000071',current_setting('test.entry_three')::uuid);
select set_config('test.ledger_one',(select id::text from public.journal_entry_lines where journal_entry_id=current_setting('test.entry_one')::uuid and account_id='30000000-0000-4000-8000-000000000071'),true);
select set_config('test.ledger_two',(select id::text from public.journal_entry_lines where journal_entry_id=current_setting('test.entry_two')::uuid and account_id='30000000-0000-4000-8000-000000000071'),true);
select set_config('test.ledger_three',(select id::text from public.journal_entry_lines where journal_entry_id=current_setting('test.entry_three')::uuid and account_id='30000000-0000-4000-8000-000000000071'),true);
select is((select status from public.create_bank_reconciliation_statement(
 '10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071',
 '30000000-0000-4000-8000-000000000071','BANK-JUN-01','2026-06-01','2026-06-30',100,130)),
 'draft','bank statement created as draft');
select set_config('test.statement_one',(select id::text from public.bank_reconciliation_statements where statement_number='BANK-JUN-01'),true);
select is((select currency from public.bank_reconciliation_statements where id=current_setting('test.statement_one')::uuid),'EGP',
 'bank statement currency inherits the company base currency');
select set_config('test.line_one',(select line_id::text from public.add_bank_reconciliation_line(
 '20000000-0000-4000-8000-000000000071',current_setting('test.statement_one')::uuid,
 '2026-06-02','Customer receipt','BR-001',25)),true);
select is((select status from public.match_bank_reconciliation_line(
 '20000000-0000-4000-8000-000000000071',current_setting('test.line_one')::uuid,
 current_setting('test.ledger_one')::uuid)),'matched','posted bank ledger line matched exactly');

select throws_ok(
 $bankrev$select * from public.create_journal_reversal(
 '20000000-0000-4000-8000-000000000071',
 current_setting('test.entry_one')::uuid,
 '25000000-0000-4000-8000-000000000071','2026-06-30',
 'Attempt generic reversal of an actively reconciled bank movement'
 )$bankrev$,
 '55000',
 'Journal entry is linked to an operational subledger; use a module-specific reversal workflow',
 'generic reversal is blocked for a bank-reconciled journal entry'
);
select throws_ok(
 $$select * from public.match_bank_reconciliation_line('20000000-0000-4000-8000-000000000071',
 current_setting('test.line_one')::uuid,current_setting('test.ledger_two')::uuid)$$,
 '22023','Bank statement amount must exactly equal the signed posted ledger amount',
 'amount or sign mismatch is rejected');
select throws_ok(
 $$select * from public.match_bank_reconciliation_line('20000000-0000-4000-8000-000000000071',
 current_setting('test.line_one')::uuid,current_setting('test.ledger_one')::uuid)$$,
 '23505','Statement line or journal line is already matched','a statement line cannot be matched twice');
select throws_ok(
 $$select * from public.finalize_bank_reconciliation_statement('20000000-0000-4000-8000-000000000071',
 current_setting('test.statement_one')::uuid)$$,
 '22023','Opening balance plus statement movements does not equal closing balance','balance check blocks incorrect closing balance');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000071',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000071","role":"authenticated"}',true);
reset role;
update public.bank_reconciliation_statements set closing_balance=125 where id=current_setting('test.statement_one')::uuid;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000072',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000072","role":"authenticated"}',true);
select is((select status from public.finalize_bank_reconciliation_statement(
 '20000000-0000-4000-8000-000000000071',current_setting('test.statement_one')::uuid)),
 'reconciled','fully matched and balanced statement is finalized');
select is((select count(*)::integer from public.bank_reconciliation_matches
 where statement_id=current_setting('test.statement_one')::uuid and voided_at is null),
 1,'active match retained as reconciliation evidence');

select is((select status from public.create_bank_reconciliation_statement(
 '10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071',
 '30000000-0000-4000-8000-000000000071','BANK-JUL-VOID','2026-07-01','2026-07-31',125,135)),
 'draft','second statement created');
select set_config('test.statement_two',(select id::text from public.bank_reconciliation_statements where statement_number='BANK-JUL-VOID'),true);
select set_config('test.line_two',(select line_id::text from public.add_bank_reconciliation_line(
 '20000000-0000-4000-8000-000000000071',current_setting('test.statement_two')::uuid,
 '2026-07-02','Bank deposit','BR-002',10)),true);
select is((select status from public.match_bank_reconciliation_line(
 '20000000-0000-4000-8000-000000000071',current_setting('test.line_two')::uuid,
 current_setting('test.ledger_two')::uuid)),'matched','second posted movement matched');
select is((select status from public.void_bank_reconciliation_statement(
 '20000000-0000-4000-8000-000000000071',current_setting('test.statement_two')::uuid,
 'Statement was uploaded for the wrong bank period')),
 'voided','draft statement can be voided with reason');
select is((select count(*)::integer from public.bank_reconciliation_matches
 where statement_id=current_setting('test.statement_two')::uuid and voided_at is not null),
 1,'voiding preserves historical match with void metadata');

select is((select status from public.create_bank_reconciliation_statement(
 '10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071',
 '30000000-0000-4000-8000-000000000071','BANK-JUL-02','2026-07-01','2026-07-31',125,135)),
 'draft','replacement statement created');
select set_config('test.statement_three',(select id::text from public.bank_reconciliation_statements where statement_number='BANK-JUL-02'),true);
select set_config('test.line_three',(select line_id::text from public.add_bank_reconciliation_line(
 '20000000-0000-4000-8000-000000000071',current_setting('test.statement_three')::uuid,
 '2026-07-02','Bank deposit','BR-002',10)),true);
select is((select status from public.match_bank_reconciliation_line(
 '20000000-0000-4000-8000-000000000071',current_setting('test.line_three')::uuid,
 current_setting('test.ledger_two')::uuid)),'matched','voided match releases journal line for a replacement statement');
select is((select status from public.finalize_bank_reconciliation_statement(
 '20000000-0000-4000-8000-000000000071',current_setting('test.statement_three')::uuid)),
 'reconciled','replacement statement reconciles successfully');

select is((select status from public.create_bank_reconciliation_statement(
 '10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071',
 '30000000-0000-4000-8000-000000000071','BANK-AUG-UNMATCHED','2026-08-01','2026-08-31',135,140)),
 'draft','unmatched statement draft created');
select set_config('test.statement_four',(select id::text from public.bank_reconciliation_statements where statement_number='BANK-AUG-UNMATCHED'),true);
select set_config('test.line_four',(select line_id::text from public.add_bank_reconciliation_line(
 '20000000-0000-4000-8000-000000000071',current_setting('test.statement_four')::uuid,
 '2026-08-02','Unmatched deposit','BR-003',5)),true);
select throws_ok(
 $$select * from public.finalize_bank_reconciliation_statement('20000000-0000-4000-8000-000000000071',
 current_setting('test.statement_four')::uuid)$$,
 '22023','Every statement line must be matched before reconciliation',
 'unmatched lines block statement finalization');
select is((select status from public.void_bank_reconciliation_statement(
 '20000000-0000-4000-8000-000000000071',current_setting('test.statement_four')::uuid,
 'Unmatched statement used to test required matching')),
 'voided','unmatched draft statement can be voided with reason');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000073',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000073","role":"authenticated"}',true);
select is((select count(*)::integer from public.bank_reconciliation_statements),0,
 'non-member cannot read tenant bank statements');
select ok(not has_table_privilege('authenticated','public.bank_reconciliation_statements','INSERT')
 and not has_table_privilege('authenticated','public.bank_reconciliation_lines','UPDATE')
 and not has_table_privilege('authenticated','public.bank_reconciliation_matches','DELETE'),
 'authenticated clients cannot directly mutate reconciliation evidence');


select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000072',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000072","role":"authenticated"}',true);
select set_config('test.entry_prior',created.entry_id::text,true)
from public.create_journal_draft(
 '10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071',
 '25000000-0000-4000-8000-000000000071','2026-05-29','Prior-period bank receipt 7',
 pg_catalog.jsonb_build_array(
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000071','debit',7,'credit',0),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000072','debit',0,'credit',7)
 )) as created;
select set_config('test.entry_future',created.entry_id::text,true)
from public.create_journal_draft(
 '10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071',
 '25000000-0000-4000-8000-000000000071','2026-07-02','Future-dated bank receipt 5',
 pg_catalog.jsonb_build_array(
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000071','debit',5,'credit',0),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000072','debit',0,'credit',5)
 )) as created;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000074',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000074","role":"authenticated"}',true);
select public.approve_journal_entry('20000000-0000-4000-8000-000000000071',current_setting('test.entry_prior')::uuid);
select public.approve_journal_entry('20000000-0000-4000-8000-000000000071',current_setting('test.entry_future')::uuid);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000071',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000071","role":"authenticated"}',true);
select public.post_journal_entry('20000000-0000-4000-8000-000000000071',current_setting('test.entry_prior')::uuid);
select public.post_journal_entry('20000000-0000-4000-8000-000000000071',current_setting('test.entry_future')::uuid);
select set_config('test.ledger_prior',(select id::text from public.journal_entry_lines
 where journal_entry_id=current_setting('test.entry_prior')::uuid
 and account_id='30000000-0000-4000-8000-000000000071'),true);
select set_config('test.ledger_future',(select id::text from public.journal_entry_lines
 where journal_entry_id=current_setting('test.entry_future')::uuid
 and account_id='30000000-0000-4000-8000-000000000071'),true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000072',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000072","role":"authenticated"}',true);

select set_config('test.statement_prior',(select statement_id::text from public.create_bank_reconciliation_statement(
 '10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071',
 '30000000-0000-4000-8000-000000000071','BANK-JUN-PRIOR','2026-06-01','2026-06-30',100,107)),true);
select set_config('test.line_prior',(select line_id::text from public.add_bank_reconciliation_line(
 '20000000-0000-4000-8000-000000000071',current_setting('test.statement_prior')::uuid,
 '2026-06-02','Prior-period cheque cleared','BR-PRIOR',7)),true);
select is((select status from public.match_bank_reconciliation_line(
 '20000000-0000-4000-8000-000000000071',current_setting('test.line_prior')::uuid,
 current_setting('test.ledger_prior')::uuid)), 'matched',
 'legitimate prior-period ledger entry can clear in a later statement');

select set_config('test.statement_future',(select statement_id::text from public.create_bank_reconciliation_statement(
 '10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071',
 '30000000-0000-4000-8000-000000000071','BANK-JUN-FUTURE','2026-06-01','2026-06-30',100,105)),true);
select set_config('test.line_future',(select line_id::text from public.add_bank_reconciliation_line(
 '20000000-0000-4000-8000-000000000071',current_setting('test.statement_future')::uuid,
 '2026-06-15','Future-dated book entry','BR-FUTURE',5)),true);
select throws_ok(
 $sql$select * from public.match_bank_reconciliation_line(
 '20000000-0000-4000-8000-000000000071',
 current_setting('test.line_future')::uuid,
 current_setting('test.ledger_future')::uuid)$sql$,
 '22023','Journal entry date cannot be after the bank statement period end',
 'future-dated ledger entry cannot match an earlier statement'
);
select * from public.void_bank_reconciliation_statement(
 '20000000-0000-4000-8000-000000000071',current_setting('test.statement_prior')::uuid,
 'Release prior-period clearing test statement');
select * from public.void_bank_reconciliation_statement(
 '20000000-0000-4000-8000-000000000071',current_setting('test.statement_future')::uuid,
 'Release future-date rejection test statement');

select * from finish();
reset role;
rollback;
