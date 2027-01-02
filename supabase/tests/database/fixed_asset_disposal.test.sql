-- Fixed asset sale with gain or loss, cancellation and isolation.
begin;
select plan(13);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000d81','authenticated','authenticated','disposal-admin@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000d82','authenticated','authenticated','disposal-approver@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000d83','authenticated','authenticated','disposal-other@example.invalid','',now(),now(),now());
insert into public.organizations(id,name) values
 ('10000000-0000-4000-8000-000000000d81','Disposal tenant A'),
 ('10000000-0000-4000-8000-000000000d82','Disposal tenant B');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-000000000d81','00000000-0000-4000-8000-000000000d81','admin'),
 ('10000000-0000-4000-8000-000000000d81','00000000-0000-4000-8000-000000000d82','approver'),
 ('10000000-0000-4000-8000-000000000d82','00000000-0000-4000-8000-000000000d83','owner');
insert into public.companies(id,organization_id,legal_name)
values ('20000000-0000-4000-8000-000000000d81','10000000-0000-4000-8000-000000000d81','Disposal company A'),
       ('20000000-0000-4000-8000-000000000d82','10000000-0000-4000-8000-000000000d82','Disposal company B');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status)
values ('25000000-0000-4000-8000-000000000d81','10000000-0000-4000-8000-000000000d82','20000000-0000-4000-8000-000000000d82','FY 2026','2026-01-01','2026-12-31','open'),
       ('25000000-0000-4000-8000-000000000d82','10000000-0000-4000-8000-000000000d81','20000000-0000-4000-8000-000000000d81','FY 2027','2027-01-01','2027-12-31','closed'),
       ('25000000-0000-4000-8000-000000000d83','10000000-0000-4000-8000-000000000d81','20000000-0000-4000-8000-000000000d81','December 2026','2026-12-01','2026-12-31','open'),
       ('25000000-0000-4000-8000-000000000d84','10000000-0000-4000-8000-000000000d81','20000000-0000-4000-8000-000000000d81','January 2027','2027-01-01','2027-01-31','open');
insert into public.accounts(id,organization_id,company_id,code,name,account_type)
values
 ('30000000-0000-4000-8000-000000000d91','10000000-0000-4000-8000-000000000d81','20000000-0000-4000-8000-000000000d81','6100','Depreciation expense','expense'),
 ('30000000-0000-4000-8000-000000000d92','10000000-0000-4000-8000-000000000d81','20000000-0000-4000-8000-000000000d81','1590','Accumulated depreciation','asset');

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000d81',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000d81","role":"authenticated"}',true);

reset role;
insert into public.accounts(id,organization_id,company_id,code,name,account_type)
select ('30000000-0000-4000-8000-000000000da'||n)::uuid,'10000000-0000-4000-8000-000000000d81','20000000-0000-4000-8000-000000000d81',c,nm,ty
from (values (1,'1500','Equipment','asset'),(2,'1000','Bank','asset'),(3,'4900','Gain','revenue'),(4,'6900','Loss','expense')) v(n,c,nm,ty);
set local role authenticated;
create function pg_temp.act_as(n text) returns void language sql as $$
 select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000d'||n,true);
 select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000d'||n||'","role":"authenticated"}',true);
 select null::void;
$$;
create function pg_temp.dispose(price numeric, result_account text) returns uuid language sql as $$
 select public.create_fixed_asset_disposal('20000000-0000-4000-8000-000000000d81',current_setting('test.asset')::uuid,'2026-12-31',price,
  '30000000-0000-4000-8000-000000000da1','30000000-0000-4000-8000-000000000da2',('30000000-0000-4000-8000-000000000da'||result_account)::uuid);
$$;
create function pg_temp.resolve(action text) returns text language sql as $$
 select public.resolve_fixed_asset_disposal('20000000-0000-4000-8000-000000000d81',current_setting('test.disposal')::uuid,action);
$$;
select pg_temp.act_as('81');
select set_config('test.asset',(select asset_id::text from public.create_fixed_asset('10000000-0000-4000-8000-000000000d81','20000000-0000-4000-8000-000000000d81',
 'FA-1','Machine','2026-01-01','2026-01-01',12000,0,12,'30000000-0000-4000-8000-000000000d91','30000000-0000-4000-8000-000000000d92')),true);
select throws_ok($$select pg_temp.dispose(500,'4')$$,'22023','Only an active asset can be disposed','a draft asset cannot be disposed');
select pg_temp.act_as('82');
select * from public.approve_fixed_asset('20000000-0000-4000-8000-000000000d81',current_setting('test.asset')::uuid);
select pg_temp.act_as('81');
select throws_ok($$select pg_temp.dispose(500,'3')$$,'22023','Disposal accounts do not match the disposal','a loss cannot be booked to a revenue account');
select set_config('test.disposal',pg_temp.dispose(500,'4')::text,true);
select is((select gain_loss from public.fixed_asset_disposals),-11500::numeric,'loss is proceeds less net book value');
select throws_ok($$select pg_temp.dispose(500,'4')$$,'22023','Asset already has a disposal','one live disposal per asset');
select throws_ok($$select pg_temp.resolve('complete')$$,'22023','Post the disposal journal first','completion needs a posted journal');
select is(pg_temp.resolve('cancel'),'cancelled','an unposted disposal can be cancelled');
select set_config('test.disposal',pg_temp.dispose(13000,'3')::text,true);
select set_config('test.entry',(select journal_entry_id::text from public.fixed_asset_disposals where status='pending'),true);
select pg_temp.act_as('82');
select * from public.approve_journal_entry('20000000-0000-4000-8000-000000000d81',current_setting('test.entry')::uuid);
select pg_temp.act_as('81');
select * from public.post_journal_entry('20000000-0000-4000-8000-000000000d81',current_setting('test.entry')::uuid);
select is(pg_temp.resolve('complete'),'completed','a posted disposal completes');
select is((select status from public.fixed_assets where id=current_setting('test.asset')::uuid),'disposed','the asset is disposed');
select throws_ok($$select pg_temp.resolve('cancel')$$,'22023','Pending disposal not found','a completed disposal is final');
select throws_ok($$select * from public.create_journal_reversal('20000000-0000-4000-8000-000000000d81',current_setting('test.entry')::uuid,(select period_id from public.journal_entries where id=current_setting('test.entry')::uuid),'2026-12-31')$$,'55000',null,'generic reversal cannot desynchronise the register');
reset role;
select is((select count(*)::int from public.journal_entries where company_id='20000000-0000-4000-8000-000000000d81'),1,'the cancelled draft journal was removed');
set local role authenticated;
select pg_temp.act_as('83');
select is((select count(*)::int from public.fixed_asset_disposals),0,'another tenant sees no disposals');
select throws_ok($$select pg_temp.resolve('cancel')$$,'42501',null,'another tenant cannot act on a known id');
select * from finish();
rollback;
