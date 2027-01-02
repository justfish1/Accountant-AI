-- Recurring journals create drafts only, once per due date, inside one tenant.
begin;
select plan(13);
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
select ('00000000-0000-4000-8000-00000000e00'||n)::uuid,'authenticated','authenticated','rec-'||n||'@example.invalid','',now(),now(),now()
from generate_series(1,3) n;
insert into public.organizations(id,name) values
 ('10000000-0000-4000-8000-00000000e001','Recurring tenant'),('10000000-0000-4000-8000-00000000e002','Recurring other');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-00000000e001','00000000-0000-4000-8000-00000000e001','accountant'),
 ('10000000-0000-4000-8000-00000000e001','00000000-0000-4000-8000-00000000e002','auditor'),
 ('10000000-0000-4000-8000-00000000e002','00000000-0000-4000-8000-00000000e003','owner');
insert into public.companies(id,organization_id,legal_name) values
 ('20000000-0000-4000-8000-00000000e001','10000000-0000-4000-8000-00000000e001','Recurring company');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status) values
 ('25000000-0000-4000-8000-00000000e001','10000000-0000-4000-8000-00000000e001','20000000-0000-4000-8000-00000000e001','FY 2025','2025-01-01','2025-12-31','open');
insert into public.accounts(id,organization_id,company_id,code,name,account_type) values
 ('30000000-0000-4000-8000-00000000e001','10000000-0000-4000-8000-00000000e001','20000000-0000-4000-8000-00000000e001','5100','Rent','expense'),
 ('30000000-0000-4000-8000-00000000e002','10000000-0000-4000-8000-00000000e001','20000000-0000-4000-8000-00000000e001','2300','Accrued rent','liability');
create function pg_temp.act_as(n int) returns text language sql as $$
 select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-00000000e00'||n,true);
 select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-00000000e00'||n||'","role":"authenticated"}',true);
$$;
create function pg_temp.make(nm text, start_on date, credit text default '100') returns uuid language sql as $$
 select public.create_recurring_journal('10000000-0000-4000-8000-00000000e001','20000000-0000-4000-8000-00000000e001',
  nm,'Monthly rent','monthly',start_on,null,jsonb_build_array(
  jsonb_build_object('account_id','30000000-0000-4000-8000-00000000e001','debit','100'),
  jsonb_build_object('account_id','30000000-0000-4000-8000-00000000e002','credit',credit)));
$$;
create function pg_temp.gen(nm text) returns date language sql as $$
 select next_run_date from public.generate_recurring_journal('20000000-0000-4000-8000-00000000e001',
  (select id from public.recurring_journal_templates where name=nm));
$$;
set local role authenticated;
select set_config('request.jwt.claim.role','authenticated',true);

select pg_temp.act_as(2);
select throws_ok($$select pg_temp.make('Auditor','2025-01-31')$$,'42501',null,'a read-only role cannot create a template');
select pg_temp.act_as(1);
select throws_ok($$select pg_temp.make('Unbalanced','2025-01-31','99')$$,'22023','Journal entry must be balanced and non-zero','an unbalanced template is rejected');
select lives_ok($$select pg_temp.make('Rent','2025-01-31')$$,'an accountant creates a balanced template');
select is(pg_temp.gen('Rent'),'2025-02-28'::date,'month-end schedule moves to the end of February');
select is(pg_temp.gen('Rent'),'2025-03-31'::date,'and returns to the 31st without drifting');
select is((select count(*)::int from public.journal_entries where status='draft'),2,'generation creates drafts only');
select is((select count(*)::int from public.recurring_journal_runs),2,'each due date is recorded once');
select throws_ok($$update public.recurring_journal_templates set next_run_date='2025-01-31'$$,'42501',null,'members cannot rewrite the schedule directly');
select pg_temp.make('Future','2999-01-01');
select throws_ok($$select pg_temp.gen('Future')$$,'22023','Recurring journal is not due yet','future entries cannot be generated early');
select pg_temp.make('Outside','2024-01-01');
select throws_ok($$select pg_temp.gen('Outside')$$,'22023','Entry date must be inside an open accounting period','no draft outside an open period');
select public.set_recurring_journal_active('20000000-0000-4000-8000-00000000e001',(select id from public.recurring_journal_templates where name='Rent'),false);
select throws_ok($$select pg_temp.gen('Rent')$$,'22023','Recurring journal is paused','a paused template does not generate');
select set_config('test.template',(select id::text from public.recurring_journal_templates where name='Rent'),true);
select pg_temp.act_as(3);
select is((select count(*)::int from public.recurring_journal_templates),0,'another tenant sees no templates');
select throws_ok($$select * from public.generate_recurring_journal('20000000-0000-4000-8000-00000000e001',current_setting('test.template')::uuid)$$,'42501',null,'another tenant cannot generate from a known id');
select * from finish();
rollback;
