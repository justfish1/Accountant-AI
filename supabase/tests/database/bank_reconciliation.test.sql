begin;
select plan(20);
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000071','authenticated','authenticated','bank-admin@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000072','authenticated','authenticated','bank-accountant@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000073','authenticated','authenticated','bank-outsider@example.invalid','',now(),now(),now());
insert into public.organizations(id,name) values ('10000000-0000-4000-8000-000000000071','Bank reconciliation tenant');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-000000000071','00000000-0000-4000-8000-000000000071','admin'),
 ('10000000-0000-4000-8000-000000000071','00000000-0000-4000-8000-000000000072','accountant');
insert into public.companies(id,organization_id,legal_name) values
 ('20000000-0000-4000-8000-000000000071','10000000-0000-4000-8000-000000000071','Bank reconciliation company');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status) values
 ('25000000-0000-4000-8000-000000000071','10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','FY 2026','2026-01-01','2026-12-31','open');
insert into public.accounts(id,organization_id,company_id,code,name,account_type,is_cash_bank) values
 ('30000000-0000-4000-8000-000000000071','10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','1000','Main bank','asset',true),
 ('30000000-0000-4000-8000-000000000072','10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','4100','Sales','revenue',false);
insert into public.journal_entries(id,organization_id,company_id,period_id,entry_number,entry_date,description,status,created_by,approved_by,posted_by,approved_at,posted_at)
values
 ('50000000-0000-4000-8000-000000000071','10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','25000000-0000-4000-8000-000000000071',701,'2026-06-02','Bank receipt 25','posted','00000000-0000-4000-8000-000000000071','00000000-0000-4000-8000-000000000071','00000000-0000-4000-8000-000000000071',now(),now()),
 ('50000000-0000-4000-8000-000000000072','10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','25000000-0000-4000-8000-000000000071',702,'2026-06-03','Bank receipt 10','posted','00000000-0000-4000-8000-000000000071','00000000-0000-4000-8000-000000000071','00000000-0000-4000-8000-000000000071',now(),now()),
 ('50000000-0000-4000-8000-000000000073','10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','25000000-0000-4000-8000-000000000071',703,'2026-06-04','Bank receipt 5','posted','00000000-0000-4000-8000-000000000071','00000000-0000-4000-8000-000000000071','00000000-0000-4000-8000-000000000071',now(),now());
insert into public.journal_entry_lines(id,organization_id,company_id,journal_entry_id,line_number,account_id,debit,credit)
values
 ('60000000-0000-4000-8000-000000000071','10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','50000000-0000-4000-8000-000000000071',1,'30000000-0000-4000-8000-000000000071',25,0),
 ('60000000-0000-4000-8000-000000000072','10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','50000000-0000-4000-8000-000000000071',2,'30000000-0000-4000-8000-000000000072',0,25),
 ('60000000-0000-4000-8000-000000000073','10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','50000000-0000-4000-8000-000000000072',1,'30000000-0000-4000-8000-000000000071',10,0),
 ('60000000-0000-4000-8000-000000000074','10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','50000000-0000-4000-8000-000000000072',2,'30000000-0000-4000-8000-000000000072',0,10),
 ('60000000-0000-4000-8000-000000000075','10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','50000000-0000-4000-8000-000000000073',1,'30000000-0000-4000-8000-000000000071',5,0),
 ('60000000-0000-4000-8000-000000000076','10000000-0000-4000-8000-000000000071','20000000-0000-4000-8000-000000000071','50000000-0000-4000-8000-000000000073',2,'30000000-0000-4000-8000-000000000072',0,5);

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000072',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000072","role":"authenticated"}',true);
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
 '60000000-0000-4000-8000-000000000071')),'matched','posted bank ledger line matched exactly');
select throws_ok(
 $$select * from public.match_bank_reconciliation_line('20000000-0000-4000-8000-000000000071',
 current_setting('test.line_one')::uuid,'60000000-0000-4000-8000-000000000073')$$,
 '22023','Bank statement amount must exactly equal the signed posted ledger amount',
 'amount or sign mismatch is rejected');
select throws_ok(
 $$select * from public.match_bank_reconciliation_line('20000000-0000-4000-8000-000000000071',
 current_setting('test.line_one')::uuid,'60000000-0000-4000-8000-000000000071')$$,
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
 '60000000-0000-4000-8000-000000000073')),'matched','second posted movement matched');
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
 '60000000-0000-4000-8000-000000000073')),'matched','voided match releases journal line for a replacement statement');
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

select * from finish();
reset role;
rollback;
