-- Indirect cash flow statement reconciles to cash.
begin;
select plan(11);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000e81','authenticated','authenticated','cashflow-admin@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000e82','authenticated','authenticated','cashflow-approver@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000e83','authenticated','authenticated','cashflow-other@example.invalid','',now(),now(),now());
insert into public.organizations(id,name) values
 ('10000000-0000-4000-8000-000000000e81','Cash flow tenant A'),
 ('10000000-0000-4000-8000-000000000e82','Cash flow tenant B');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-000000000e81','00000000-0000-4000-8000-000000000e81','admin'),
 ('10000000-0000-4000-8000-000000000e81','00000000-0000-4000-8000-000000000e82','approver'),
 ('10000000-0000-4000-8000-000000000e82','00000000-0000-4000-8000-000000000e83','owner');
insert into public.companies(id,organization_id,legal_name)
values ('20000000-0000-4000-8000-000000000e81','10000000-0000-4000-8000-000000000e81','Cash flow company A'),
       ('20000000-0000-4000-8000-000000000e82','10000000-0000-4000-8000-000000000e82','Cash flow company B');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status)
values ('25000000-0000-4000-8000-000000000e81','10000000-0000-4000-8000-000000000e82','20000000-0000-4000-8000-000000000e82','FY 2026','2026-01-01','2026-12-31','open'),
       ('25000000-0000-4000-8000-000000000e82','10000000-0000-4000-8000-000000000e81','20000000-0000-4000-8000-000000000e81','FY 2027','2027-01-01','2027-12-31','closed'),
       ('25000000-0000-4000-8000-000000000e83','10000000-0000-4000-8000-000000000e81','20000000-0000-4000-8000-000000000e81','December 2026','2026-12-01','2026-12-31','open'),
       ('25000000-0000-4000-8000-000000000e84','10000000-0000-4000-8000-000000000e81','20000000-0000-4000-8000-000000000e81','January 2027','2027-01-01','2027-01-31','open');
insert into public.accounts(id,organization_id,company_id,code,name,account_type)
values
 ('30000000-0000-4000-8000-000000000e91','10000000-0000-4000-8000-000000000e81','20000000-0000-4000-8000-000000000e81','6100','Depreciation expense','expense'),
 ('30000000-0000-4000-8000-000000000e92','10000000-0000-4000-8000-000000000e81','20000000-0000-4000-8000-000000000e81','1590','Accumulated depreciation','asset');

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000e81',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000e81","role":"authenticated"}',true);

reset role;
insert into public.accounts(id,organization_id,company_id,code,name,account_type)
select ('30000000-0000-4000-8000-000000000ea'||n)::uuid,'10000000-0000-4000-8000-000000000e81','20000000-0000-4000-8000-000000000e81',c,nm,ty
from (values (1,'1500','Equipment','asset'),(2,'1000','Bank','asset'),(3,'4900','Gain','revenue'),(4,'6900','Loss','expense')) v(n,c,nm,ty);
set local role authenticated;
create function pg_temp.act_as(n text) returns void language sql as $$
 select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000e'||n,true);
 select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000e'||n||'","role":"authenticated"}',true);
 select null::void;
$$;
create function pg_temp.dispose(price numeric, result_account text) returns uuid language sql as $$
 select public.create_fixed_asset_disposal('20000000-0000-4000-8000-000000000e81',current_setting('test.asset')::uuid,'2026-12-31',price,
  '30000000-0000-4000-8000-000000000ea1','30000000-0000-4000-8000-000000000ea2',('30000000-0000-4000-8000-000000000ea'||result_account)::uuid);
$$;
create function pg_temp.resolve(action text) returns text language sql as $$
 select public.resolve_fixed_asset_disposal('20000000-0000-4000-8000-000000000e81',current_setting('test.disposal')::uuid,action);
$$;
select pg_temp.act_as('81');
select set_config('test.asset',(select asset_id::text from public.create_fixed_asset('10000000-0000-4000-8000-000000000e81','20000000-0000-4000-8000-000000000e81',
 'FA-1','Machine','2026-01-01','2026-01-01',12000,0,12,'30000000-0000-4000-8000-000000000e91','30000000-0000-4000-8000-000000000e92')),true);
reset role;
insert into public.accounts(id,organization_id,company_id,code,name,account_type)
select ('30000000-0000-4000-8000-000000000ea'||n)::uuid,'10000000-0000-4000-8000-000000000e81','20000000-0000-4000-8000-000000000e81',c,nm,ty
from (values (5,'1200','Receivables','asset'),(6,'3000','Capital','equity'),(7,'4000','Sales','revenue'),(8,'6200','Rent','expense')) v(n,c,nm,ty);
set local role authenticated;
select pg_temp.act_as('81');
create function pg_temp.post(entry uuid) returns void language plpgsql as $$
begin
 perform pg_temp.act_as('82');
 perform public.approve_journal_entry('20000000-0000-4000-8000-000000000e81',entry);
 perform pg_temp.act_as('81');
 perform public.post_journal_entry('20000000-0000-4000-8000-000000000e81',entry);
end $$;
create function pg_temp.entry(dr text, cr text, value numeric) returns void language plpgsql as $$
begin
 perform pg_temp.post((select j.entry_id from public.create_journal_draft('10000000-0000-4000-8000-000000000e81','20000000-0000-4000-8000-000000000e81',
  '25000000-0000-4000-8000-000000000e83','2026-12-10','Movement',jsonb_build_array(
  jsonb_build_object('account_id',dr,'debit',value,'credit',0),jsonb_build_object('account_id',cr,'debit',0,'credit',value))) j));
end $$;
create function pg_temp.line(k text) returns numeric language sql as $$
 select amount from public.get_cash_flow_statement_indirect('20000000-0000-4000-8000-000000000e81','2026-12-01','2026-12-31')
 where coalesce(account_code,line_key)=k;
$$;
select throws_ok($$select pg_temp.line('closing')$$,'22023','Classify at least one cash account first','cash accounts must be classified');
select public.set_cash_flow_account_mapping('10000000-0000-4000-8000-000000000e81','20000000-0000-4000-8000-000000000e81',('30000000-0000-4000-8000-000000000'||a)::uuid,k)
from (values ('ea2','cash'),('ea1','investing'),('e92','investing'),('ea5','operating'),('ea6','financing')) v(a,k);
select pg_temp.entry(d,c,v) from (values
 ('30000000-0000-4000-8000-000000000ea2','30000000-0000-4000-8000-000000000ea6',100000),
 ('30000000-0000-4000-8000-000000000ea5','30000000-0000-4000-8000-000000000ea7',5000),
 ('30000000-0000-4000-8000-000000000ea2','30000000-0000-4000-8000-000000000ea5',3000),
 ('30000000-0000-4000-8000-000000000ea8','30000000-0000-4000-8000-000000000ea2',1000),
 ('30000000-0000-4000-8000-000000000ea1','30000000-0000-4000-8000-000000000ea2',12000)) x(d,c,v);
select pg_temp.act_as('82');
select * from public.approve_fixed_asset('20000000-0000-4000-8000-000000000e81',current_setting('test.asset')::uuid);
select pg_temp.act_as('81');
select set_config('test.run',(select run_id::text from public.create_fixed_asset_depreciation_run('10000000-0000-4000-8000-000000000e81','20000000-0000-4000-8000-000000000e81',
 '25000000-0000-4000-8000-000000000e83','DEP-1','2026-12-31')),true);
select pg_temp.act_as('82');
select * from public.approve_fixed_asset_depreciation_run('20000000-0000-4000-8000-000000000e81',current_setting('test.run')::uuid);
select pg_temp.act_as('81');
select * from public.create_fixed_asset_depreciation_journal('20000000-0000-4000-8000-000000000e81',current_setting('test.run')::uuid);
select pg_temp.post((select journal_entry_id from public.fixed_asset_depreciation_runs where id=current_setting('test.run')::uuid));
select * from public.post_fixed_asset_depreciation_run('20000000-0000-4000-8000-000000000e81',current_setting('test.run')::uuid);
select set_config('test.disposal',public.create_fixed_asset_disposal('20000000-0000-4000-8000-000000000e81',current_setting('test.asset')::uuid,'2026-12-31',13000,
 '30000000-0000-4000-8000-000000000ea1','30000000-0000-4000-8000-000000000ea2','30000000-0000-4000-8000-000000000ea3')::text,true);
select pg_temp.post((select journal_entry_id from public.fixed_asset_disposals));
select is(pg_temp.line('net_profit'),5000::numeric,'profit includes depreciation and the sale gain');
select is(pg_temp.line('depreciation'),(1000)::numeric,'depreciation is added back');
select is(pg_temp.line('disposal_result'),(-2000)::numeric,'the sale gain is removed');
select is(pg_temp.line('1200'),(-2000)::numeric,'growth in receivables absorbs cash');
select is(pg_temp.line('1500'),(-12000)::numeric,'asset purchase is investing');
select is(pg_temp.line('disposal_proceeds'),(13000)::numeric,'full sale proceeds are investing');
select is(pg_temp.line('3000'),(100000)::numeric,'capital is financing');
select is(pg_temp.line('closing'),103000::numeric,'closing cash');
select is((select sum(amount) from public.get_cash_flow_statement_indirect('20000000-0000-4000-8000-000000000e81','2026-12-01','2026-12-31') where section<>'cash'),
 103000::numeric,'the sections reconcile to the change in cash');
select pg_temp.act_as('83');
select throws_ok($$select pg_temp.line('closing')$$,'22023',null,'another tenant gets no figures');
select * from finish();
rollback;
