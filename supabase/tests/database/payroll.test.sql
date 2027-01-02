-- Payroll calculation, independent approval, journal and privacy.
begin;
select plan(21);
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
select ('00000000-0000-4000-8000-00000000b00'||n)::uuid,'authenticated','authenticated','pay-'||n||'@example.invalid','',now(),now(),now()
from generate_series(1,4) n;
insert into public.organizations(id,name) values
 ('10000000-0000-4000-8000-00000000b001','Payroll tenant'),('10000000-0000-4000-8000-00000000b002','Payroll other');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-00000000b001','00000000-0000-4000-8000-00000000b001','admin'),
 ('10000000-0000-4000-8000-00000000b001','00000000-0000-4000-8000-00000000b002','approver'),
 ('10000000-0000-4000-8000-00000000b001','00000000-0000-4000-8000-00000000b003','accountant'),
 ('10000000-0000-4000-8000-00000000b002','00000000-0000-4000-8000-00000000b004','owner');
insert into public.companies(id,organization_id,legal_name) values
 ('20000000-0000-4000-8000-00000000b001','10000000-0000-4000-8000-00000000b001','Payroll company');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status) values
 ('25000000-0000-4000-8000-00000000b001','10000000-0000-4000-8000-00000000b001','20000000-0000-4000-8000-00000000b001','FY 2026','2026-01-01','2026-12-31','open');
insert into public.accounts(id,organization_id,company_id,code,name,account_type)
select ('30000000-0000-4000-8000-00000000b00'||n)::uuid,'10000000-0000-4000-8000-00000000b001','20000000-0000-4000-8000-00000000b001',code,name,type
from (values (6,'1000','Bank','asset'),(1,'5100','Salaries','expense'),(2,'5200','Employer SI','expense'),(3,'2200','SI payable','liability'),
  (4,'2300','Tax payable','liability'),(5,'2400','Salaries payable','liability')) v(n,code,name,type);
create function pg_temp.act_as(n int) returns text language sql as $$
 select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-00000000b00'||n,true);
 select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-00000000b00'||n||'","role":"authenticated"}',true);
$$;
create function pg_temp.settings(brackets jsonb) returns uuid language sql as $$
 select public.save_payroll_settings('20000000-0000-4000-8000-00000000b001',10,20,0,8000,12000,brackets,
  '30000000-0000-4000-8000-00000000b001','30000000-0000-4000-8000-00000000b002','30000000-0000-4000-8000-00000000b003',
  '30000000-0000-4000-8000-00000000b004','30000000-0000-4000-8000-00000000b005');
$$;
create function pg_temp.advance(action text) returns text language sql as $$
 select public.advance_payroll_run('20000000-0000-4000-8000-00000000b001',current_setting('test.run')::uuid,action);
$$;
update public.accounts set is_cash_bank=true where id='30000000-0000-4000-8000-00000000b006';
set local role authenticated;
select set_config('request.jwt.claim.role','authenticated',true);

select pg_temp.act_as(3);
select throws_ok($$select pg_temp.settings('[{"rate":10}]')$$,'42501',null,'an accountant cannot change payroll settings');
select pg_temp.act_as(1);
select throws_ok($$select pg_temp.settings('[{"up_to":1000,"rate":10}]')$$,'22023','Invalid tax brackets','the last bracket must be open ended');
select pg_temp.settings('[{"up_to":40000,"rate":0},{"up_to":60000,"rate":10},{"rate":20}]');
select pg_temp.act_as(3);
select public.save_employee('20000000-0000-4000-8000-00000000b001','E1','First',10000,null,true);
select set_config('test.run',public.create_payroll_run('20000000-0000-4000-8000-00000000b001','2026-06-01')::text,true);
-- base capped at 8000; taxable (10000-800)*12-12000 = 98400; annual tax 0+2000+7680 = 9680
select is((select employee_si from public.payroll_run_lines),800.00::numeric,'employee insurance uses the capped base');
select is((select employer_si from public.payroll_run_lines),1600.00::numeric,'employer insurance');
select is((select income_tax from public.payroll_run_lines),806.67::numeric,'progressive tax');
select is((select net_pay from public.payroll_run_lines),8393.33::numeric,'net pay');
select throws_ok($$select public.create_payroll_run('20000000-0000-4000-8000-00000000b001','2026-06-01')$$,'22023','A payroll run already exists for this month','one run per month');
select throws_ok($$select pg_temp.advance('journal')$$,'22023',null,'no journal before approval');
select throws_ok($$select pg_temp.advance('approve')$$,'42501',null,'an accountant cannot approve');
select pg_temp.act_as(2);
select is(pg_temp.advance('approve'),'approved','independent approval');
select pg_temp.act_as(3);
select is(pg_temp.advance('journal'),'journal_draft_created','journal draft created');
select is((select sum(l.debit)-sum(l.credit) from public.journal_entry_lines l),0::numeric,'the journal balances');
select is((select sum(l.debit) from public.journal_entry_lines l),11600::numeric,'expense is gross plus employer insurance');
select throws_ok($$select pg_temp.advance('void')$$,'22023',null,'a run with a live journal cannot be voided');
select pg_temp.act_as(3);
select throws_ok($$select public.pay_payroll_run('20000000-0000-4000-8000-00000000b001',current_setting('test.run')::uuid,'30000000-0000-4000-8000-00000000b006','2026-06-30')$$,'22023','Post the payroll journal before paying salaries','no payment before posting');
select pg_temp.act_as(2);
select * from public.approve_journal_entry('20000000-0000-4000-8000-00000000b001',(select journal_entry_id from public.payroll_runs));
select pg_temp.act_as(3);
select * from public.post_journal_entry('20000000-0000-4000-8000-00000000b001',(select journal_entry_id from public.payroll_runs));
select lives_ok($$select public.pay_payroll_run('20000000-0000-4000-8000-00000000b001',current_setting('test.run')::uuid,'30000000-0000-4000-8000-00000000b006','2026-06-30')$$,'salaries can be paid after posting');
select is((select sum(l.debit) from public.journal_entry_lines l join public.payroll_runs r on r.payment_journal_entry_id=l.journal_entry_id),8393.33::numeric,'the payment is the net pay');
select throws_ok($$select public.pay_payroll_run('20000000-0000-4000-8000-00000000b001',current_setting('test.run')::uuid,'30000000-0000-4000-8000-00000000b006','2026-06-30')$$,'22023','Salaries for this run already have a payment entry','salaries are paid once');
select set_config('test.reversal',(select entry_id from public.create_journal_reversal('20000000-0000-4000-8000-00000000b001',(select journal_entry_id from public.payroll_runs),'25000000-0000-4000-8000-00000000b001','2026-06-30','Wrong run'))::text,true);
select pg_temp.act_as(2);
select * from public.approve_journal_entry('20000000-0000-4000-8000-00000000b001',current_setting('test.reversal')::uuid);
select pg_temp.act_as(3);
select * from public.post_journal_entry('20000000-0000-4000-8000-00000000b001',current_setting('test.reversal')::uuid);
select throws_ok($$select pg_temp.advance('void')$$,'22023','Reverse the salary payment before voiding the run','a paid run cannot be voided');
select pg_temp.act_as(4);
select is((select count(*)::int from public.employees)+(select count(*)::int from public.payroll_run_lines),0,'another tenant sees no salaries');
select throws_ok($$select pg_temp.advance('void')$$,'42501',null,'another tenant cannot act');
select * from finish();
rollback;
