-- Two companies of one organization combined, with an intercompany elimination.
begin;
select plan(5);
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
select ('00000000-0000-4000-8000-00000000a10'||n)::uuid,'authenticated','authenticated','group-'||n||'@example.invalid','',now(),now(),now()
from generate_series(1,2) n;
insert into public.organizations(id,name) values
 ('10000000-0000-4000-8000-00000000a101','Group'),('10000000-0000-4000-8000-00000000a102','Other');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-00000000a101','00000000-0000-4000-8000-00000000a101','auditor'),
 ('10000000-0000-4000-8000-00000000a102','00000000-0000-4000-8000-00000000a102','owner');
insert into public.companies(id,organization_id,legal_name) values
 ('20000000-0000-4000-8000-00000000a101','10000000-0000-4000-8000-00000000a101','Parent'),
 ('20000000-0000-4000-8000-00000000a102','10000000-0000-4000-8000-00000000a101','Child');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status)
select ('25000000-0000-4000-8000-00000000a10'||n)::uuid,'10000000-0000-4000-8000-00000000a101',('20000000-0000-4000-8000-00000000a10'||n)::uuid,'FY 2026','2026-01-01','2026-12-31','open'
from generate_series(1,2) n;
insert into public.accounts(id,organization_id,company_id,code,name,account_type)
select ('30000000-0000-4000-8000-0000000a1'||c||'0'||n)::uuid,'10000000-0000-4000-8000-00000000a101',('20000000-0000-4000-8000-00000000a10'||c)::uuid,code,name,type
from generate_series(1,2) c, (values (1,'1000','Cash','asset'),(2,'1900','Intercompany','asset'),(3,'3000','Capital','equity')) v(n,code,name,type);
insert into public.journal_entries(id,organization_id,company_id,period_id,entry_date,description,status,created_by)
select ('60000000-0000-4000-8000-00000000a10'||c)::uuid,'10000000-0000-4000-8000-00000000a101',('20000000-0000-4000-8000-00000000a10'||c)::uuid,
 ('25000000-0000-4000-8000-00000000a10'||c)::uuid,'2026-03-01','Opening','draft','00000000-0000-4000-8000-00000000a101'
from generate_series(1,2) c;
insert into public.journal_entry_lines(organization_id,company_id,journal_entry_id,line_number,account_id,debit,credit)
select '10000000-0000-4000-8000-00000000a101',('20000000-0000-4000-8000-00000000a10'||c)::uuid,('60000000-0000-4000-8000-00000000a10'||c)::uuid,n,
 ('30000000-0000-4000-8000-0000000a1'||c||'0'||a)::uuid,d,cr
from (values (1,1,1,100,0),(1,2,2,40,0),(1,3,3,0,140),(2,1,1,60,0),(2,2,3,0,20),(2,3,2,0,40)) v(c,n,a,d,cr);
update public.journal_entries set status='posted',posted_by='00000000-0000-4000-8000-00000000a101',posted_at=now(),entry_number=1
 where organization_id='10000000-0000-4000-8000-00000000a101';
create function pg_temp.report() returns jsonb language sql as $$
 select public.get_group_trial_balance('10000000-0000-4000-8000-00000000a101','2026-12-31','EGP',array['1900']) $$;
set local role authenticated;
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-00000000a101',true);
select is((pg_temp.report()->'rows'->0->>'balance')::numeric,160::numeric,'cash is summed across companies');
select is((pg_temp.report()->>'elimination_difference')::numeric,0::numeric,'matching intercompany balances cancel');
select is((select sum((r->>'balance')::numeric) from jsonb_array_elements(pg_temp.report()->'rows') r),0::numeric,'the combined balance is balanced');
select is(jsonb_array_length(public.get_group_trial_balance('10000000-0000-4000-8000-00000000a101','2026-02-01','EGP')->'rows'),0,'later entries are excluded');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-00000000a102',true);
select is(jsonb_array_length(pg_temp.report()->'rows'),0,'another tenant sees nothing');
select * from finish();
rollback;
