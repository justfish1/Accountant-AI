begin;
select plan(15);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000081','authenticated','authenticated','budget-admin@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000082','authenticated','authenticated','budget-approver@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000083','authenticated','authenticated','budget-outsider@example.invalid','',now(),now(),now());
insert into public.organizations(id,name) values
 ('10000000-0000-4000-8000-000000000081','Budget tenant A'),
 ('10000000-0000-4000-8000-000000000082','Budget tenant B');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-000000000081','00000000-0000-4000-8000-000000000081','admin'),
 ('10000000-0000-4000-8000-000000000081','00000000-0000-4000-8000-000000000082','approver'),
 ('10000000-0000-4000-8000-000000000082','00000000-0000-4000-8000-000000000083','owner');
insert into public.companies(id,organization_id,legal_name)
values ('20000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081','Budget company A'),
       ('20000000-0000-4000-8000-000000000082','10000000-0000-4000-8000-000000000082','Budget company B');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status)
values ('25000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081','FY 2026','2026-01-01','2026-12-31','open');
insert into public.accounts(id,organization_id,company_id,code,name,account_type)
values
 ('30000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081','4000','Sales revenue','revenue'),
 ('30000000-0000-4000-8000-000000000082','10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081','5000','Office expense','expense'),
 ('30000000-0000-4000-8000-000000000083','10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081','1000','Cash','asset');

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);

select set_config('test.budget_id',(select budget_id::text from public.create_financial_budget(
 '10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081',
 'FY 2026 operating budget','2026-01-01','2026-12-31',
 pg_catalog.jsonb_build_array(
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000081','month_start','2026-01-01','budget_amount','1800'),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000082','month_start','2026-01-01','budget_amount','700')))),true);
select is((select status from public.financial_budgets where id=current_setting('test.budget_id')::uuid),'draft',
 'budget creation starts in draft status');
select is((select count(*)::integer from public.financial_budget_lines where budget_id=current_setting('test.budget_id')::uuid),2,
 'budget stores separate monthly revenue and expense lines');

select throws_ok(
 $$select * from public.approve_financial_budget('20000000-0000-4000-8000-000000000081',current_setting('test.budget_id')::uuid)$$,
 '42501','Budget creator cannot approve their own budget',
 'budget creator cannot self-approve');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
select is((select status from public.approve_financial_budget(
 '20000000-0000-4000-8000-000000000081',current_setting('test.budget_id')::uuid)),'approved',
 'separate approver can approve the budget');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);
select set_config('test.actual_journal_id',(select entry_id::text from public.create_journal_draft(
 '10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081',
 '25000000-0000-4000-8000-000000000081','2026-01-15','January actuals',
 pg_catalog.jsonb_build_array(
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000083','debit','2000','credit','0','description','Cash received'),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000081','debit','0','credit','2000','description','Sales'),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000082','debit','500','credit','0','description','Office expense'),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000083','debit','0','credit','500','description','Cash expense')))),true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
select * from public.approve_journal_entry('20000000-0000-4000-8000-000000000081',current_setting('test.actual_journal_id')::uuid);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);
select * from public.post_journal_entry('20000000-0000-4000-8000-000000000081',current_setting('test.actual_journal_id')::uuid);

select set_config('test.unposted_journal_id',(select entry_id::text from public.create_journal_draft(
 '10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081',
 '25000000-0000-4000-8000-000000000081','2026-01-20','Approved but unposted revenue',
 pg_catalog.jsonb_build_array(
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000083','debit','1000','credit','0','description','Unposted cash'),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000081','debit','0','credit','1000','description','Unposted revenue')))),true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
select * from public.approve_journal_entry('20000000-0000-4000-8000-000000000081',current_setting('test.unposted_journal_id')::uuid);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);

select is((select count(*)::integer from public.budget_vs_actual where budget_id=current_setting('test.budget_id')::uuid),2,
 'approved budget report includes both budget lines');
select is((select actual_amount from public.budget_vs_actual where budget_id=current_setting('test.budget_id')::uuid
 and account_id='30000000-0000-4000-8000-000000000081' and month_start='2026-01-01'),2000::numeric,
 'revenue actual includes posted credits net of debits');
select is((select actual_amount from public.budget_vs_actual where budget_id=current_setting('test.budget_id')::uuid
 and account_id='30000000-0000-4000-8000-000000000082' and month_start='2026-01-01'),500::numeric,
 'expense actual includes posted debits net of credits');
select is((select variance_amount from public.budget_vs_actual where budget_id=current_setting('test.budget_id')::uuid
 and account_id='30000000-0000-4000-8000-000000000081' and month_start='2026-01-01'),200::numeric,
 'revenue variance is actual less budget');
select is((select variance_amount from public.budget_vs_actual where budget_id=current_setting('test.budget_id')::uuid
 and account_id='30000000-0000-4000-8000-000000000082' and month_start='2026-01-01'),-200::numeric,
 'expense variance is actual less budget');

select throws_ok(
 $$select * from public.create_financial_budget(
 '10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081',
 'Balance sheet budget rejected','2026-01-01','2026-12-31',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
 'account_id','30000000-0000-4000-8000-000000000083','month_start','2026-01-01','budget_amount','100')))$$,
 '22023','Budget lines require active same-company revenue or expense accounts and valid monthly amounts',
 'budget lines reject balance sheet accounts');

select throws_ok(
 $$select * from public.create_financial_budget(
 '10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081',
 'Duplicate budget lines','2026-01-01','2026-12-31',
 pg_catalog.jsonb_build_array(
 pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000081','month_start','2026-01-01','budget_amount','100'),
 pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000081','month_start','2026-01-01','budget_amount','200')))$$,
 '22023','A budget may contain each account only once per month',
 'duplicate account/month budget lines are rejected');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000083',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000083","role":"authenticated"}',true);
select is((select count(*)::integer from public.financial_budgets),0,
 'a member of another tenant cannot read budgets');
select is((select count(*)::integer from public.financial_budget_lines),0,
 'a member of another tenant cannot read budget lines');
select is((select count(*)::integer from public.budget_vs_actual),0,
 'a member of another tenant cannot read budget actuals');
select throws_ok(
 $$select * from public.create_financial_budget(
 '10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081',
 'Cross tenant budget','2026-01-01','2026-12-31',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
 'account_id','30000000-0000-4000-8000-000000000081','month_start','2026-01-01','budget_amount','100')))$$,
 '42501','Budget management permission required',
 'a member of another tenant cannot create budgets');

select * from finish();
reset role;
rollback;
