-- Cost center tagging, reversal and isolation.
begin;
select plan(9);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000c81','authenticated','authenticated','costcenter-admin@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000c82','authenticated','authenticated','costcenter-approver@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000c83','authenticated','authenticated','costcenter-other@example.invalid','',now(),now(),now());
insert into public.organizations(id,name) values
 ('10000000-0000-4000-8000-000000000c81','Cost center tenant A'),
 ('10000000-0000-4000-8000-000000000c82','Cost center tenant B');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-000000000c81','00000000-0000-4000-8000-000000000c81','admin'),
 ('10000000-0000-4000-8000-000000000c81','00000000-0000-4000-8000-000000000c82','approver'),
 ('10000000-0000-4000-8000-000000000c82','00000000-0000-4000-8000-000000000c83','owner');
insert into public.companies(id,organization_id,legal_name)
values ('20000000-0000-4000-8000-000000000c81','10000000-0000-4000-8000-000000000c81','Cost center company A'),
       ('20000000-0000-4000-8000-000000000c82','10000000-0000-4000-8000-000000000c82','Cost center company B');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status)
values ('25000000-0000-4000-8000-000000000c81','10000000-0000-4000-8000-000000000c82','20000000-0000-4000-8000-000000000c82','FY 2026','2026-01-01','2026-12-31','open'),
       ('25000000-0000-4000-8000-000000000c82','10000000-0000-4000-8000-000000000c81','20000000-0000-4000-8000-000000000c81','FY 2027','2027-01-01','2027-12-31','closed'),
       ('25000000-0000-4000-8000-000000000c83','10000000-0000-4000-8000-000000000c81','20000000-0000-4000-8000-000000000c81','December 2026','2026-12-01','2026-12-31','open'),
       ('25000000-0000-4000-8000-000000000c84','10000000-0000-4000-8000-000000000c81','20000000-0000-4000-8000-000000000c81','January 2027','2027-01-01','2027-01-31','open');
insert into public.accounts(id,organization_id,company_id,code,name,account_type)
values
 ('30000000-0000-4000-8000-000000000c91','10000000-0000-4000-8000-000000000c81','20000000-0000-4000-8000-000000000c81','6100','Depreciation expense','expense'),
 ('30000000-0000-4000-8000-000000000c92','10000000-0000-4000-8000-000000000c81','20000000-0000-4000-8000-000000000c81','1590','Accumulated depreciation','asset');

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000c81',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000c81","role":"authenticated"}',true);

reset role;
insert into public.accounts(id,organization_id,company_id,code,name,account_type)
values ('30000000-0000-4000-8000-000000000ca1','10000000-0000-4000-8000-000000000c81','20000000-0000-4000-8000-000000000c81','1000','Bank','asset');
set local role authenticated;
create function pg_temp.act_as(n text) returns void language sql as $$
 select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000c'||n,true);
 select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000c'||n||'","role":"authenticated"}',true);
 select null::void;
$$;
create function pg_temp.assign(account text) returns uuid language sql as $$
 select public.set_journal_line_cost_center('20000000-0000-4000-8000-000000000c81',(select id from public.journal_entry_lines
  where journal_entry_id=current_setting('test.entry')::uuid and account_id=account::uuid),current_setting('test.center')::uuid);
$$;
select pg_temp.act_as('81');
select set_config('test.center',public.create_cost_center('20000000-0000-4000-8000-000000000c81','CC1','Cairo branch')::text,true);
select set_config('test.entry',(select entry_id::text from public.create_journal_draft('10000000-0000-4000-8000-000000000c81','20000000-0000-4000-8000-000000000c81',
 '25000000-0000-4000-8000-000000000c83','2026-12-10','Rent',jsonb_build_array(
 jsonb_build_object('account_id','30000000-0000-4000-8000-000000000c91','debit',900,'credit',0),
 jsonb_build_object('account_id','30000000-0000-4000-8000-000000000ca1','debit',0,'credit',900)))),true);
select throws_ok($$select pg_temp.assign('30000000-0000-4000-8000-000000000ca1')$$,'22023','Cost centers apply to revenue and expense lines only','balance sheet lines are refused');
select lives_ok($$select pg_temp.assign('30000000-0000-4000-8000-000000000c91')$$,'a draft expense line is tagged');
select is((select count(*)::int from public.get_draft_cost_center_lines('20000000-0000-4000-8000-000000000c81')),1,'only revenue and expense draft lines are listed');
select pg_temp.act_as('82');
select * from public.approve_journal_entry('20000000-0000-4000-8000-000000000c81',current_setting('test.entry')::uuid);
select pg_temp.act_as('81');
select throws_ok($$select pg_temp.assign('30000000-0000-4000-8000-000000000c91')$$,'22023','Cost centers can only change on original draft entries','approval freezes the tag');
select * from public.post_journal_entry('20000000-0000-4000-8000-000000000c81',current_setting('test.entry')::uuid);
select is((select expense from public.get_cost_center_report('20000000-0000-4000-8000-000000000c81','2026-12-01','2026-12-31') where code='CC1'),900::numeric,'posted expense is reported under the center');
select set_config('test.reversal',(select entry_id::text from public.create_journal_reversal('20000000-0000-4000-8000-000000000c81',current_setting('test.entry')::uuid,'25000000-0000-4000-8000-000000000c83','2026-12-11')),true);
select is((select count(*)::int from public.journal_entry_lines where journal_entry_id=current_setting('test.reversal')::uuid and cost_center_id=current_setting('test.center')::uuid),1,'the reversal keeps the cost center');
select pg_temp.act_as('82');
select * from public.approve_journal_entry('20000000-0000-4000-8000-000000000c81',current_setting('test.reversal')::uuid);
select pg_temp.act_as('81');
select * from public.post_journal_entry('20000000-0000-4000-8000-000000000c81',current_setting('test.reversal')::uuid);
select is((select net from public.get_cost_center_report('20000000-0000-4000-8000-000000000c81','2026-12-01','2026-12-31') where code='CC1'),0::numeric,'the reversal nets the center to zero');
select pg_temp.act_as('83');
select is((select count(*)::int from public.cost_centers),0,'another tenant sees no cost centers');
select throws_ok($$select public.create_cost_center('20000000-0000-4000-8000-000000000c81','X','X')$$,'42501',null,'another tenant cannot add one');
select * from finish();
rollback;
