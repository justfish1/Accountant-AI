-- Fixed-asset register and controlled straight-line monthly depreciation.
create table public.fixed_assets (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  asset_number text not null check (length(btrim(asset_number)) between 1 and 80),
  name text not null check (length(btrim(name)) between 1 and 200),
  acquisition_date date not null,
  placed_in_service_date date not null,
  acquisition_cost numeric(20,4) not null check (acquisition_cost>0),
  residual_value numeric(20,4) not null default 0 check (residual_value>=0),
  useful_life_months integer not null check (useful_life_months between 1 and 600),
  depreciation_method text not null default 'straight_line' check (depreciation_method='straight_line'),
  asset_account_id uuid not null,
  accumulated_depreciation_account_id uuid not null,
  depreciation_expense_account_id uuid not null,
  acquisition_journal_entry_id uuid not null,
  status text not null default 'active' check (status in ('active','fully_depreciated')),
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique (company_id,id),
  unique (company_id,asset_number),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,asset_account_id) references public.accounts(company_id,id) on delete restrict,
  foreign key (company_id,accumulated_depreciation_account_id) references public.accounts(company_id,id) on delete restrict,
  foreign key (company_id,depreciation_expense_account_id) references public.accounts(company_id,id) on delete restrict,
  foreign key (company_id,acquisition_journal_entry_id) references public.journal_entries(company_id,id) on delete restrict,
  check (placed_in_service_date>=acquisition_date),
  check (residual_value<acquisition_cost),
  check (asset_account_id<>accumulated_depreciation_account_id)
);
create index fixed_assets_company_status_idx on public.fixed_assets(company_id,status,placed_in_service_date);

create table public.fixed_asset_depreciation_runs (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  month_start date not null,
  status text not null default 'draft' check (status in ('draft','posted')),
  journal_entry_id uuid,
  created_by uuid not null references auth.users(id) on delete restrict,
  posted_by uuid references auth.users(id) on delete restrict,
  posted_at timestamptz,
  created_at timestamptz not null default now(),
  unique (company_id,id),
  unique (company_id,month_start),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,journal_entry_id) references public.journal_entries(company_id,id) on delete restrict,
  check (date_trunc('month',month_start::timestamp)::date=month_start),
  check ((status='draft' and posted_by is null and posted_at is null)
    or (status='posted' and journal_entry_id is not null and posted_by is not null and posted_at is not null))
);
create table public.fixed_asset_depreciation_lines (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  run_id uuid not null,
  asset_id uuid not null,
  month_start date not null,
  depreciation_amount numeric(20,4) not null check (depreciation_amount>0),
  accumulated_before numeric(20,4) not null check (accumulated_before>=0),
  accumulated_after numeric(20,4) not null check (accumulated_after>=accumulated_before),
  created_at timestamptz not null default now(),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,run_id) references public.fixed_asset_depreciation_runs(company_id,id) on delete restrict,
  foreign key (company_id,asset_id) references public.fixed_assets(company_id,id) on delete restrict,
  check (date_trunc('month',month_start::timestamp)::date=month_start),
  check (accumulated_after=accumulated_before+depreciation_amount),
  unique (company_id,asset_id,month_start)
);
create index fixed_asset_depreciation_lines_run_idx on public.fixed_asset_depreciation_lines(company_id,run_id,asset_id);

alter table public.fixed_assets enable row level security;
alter table public.fixed_asset_depreciation_runs enable row level security;
alter table public.fixed_asset_depreciation_lines enable row level security;
create policy fixed_assets_member_read on public.fixed_assets for select to authenticated
using (exists(select 1 from public.organization_members m where m.organization_id=fixed_assets.organization_id and m.user_id=(select auth.uid())));
create policy fixed_asset_depreciation_runs_member_read on public.fixed_asset_depreciation_runs for select to authenticated
using (exists(select 1 from public.organization_members m where m.organization_id=fixed_asset_depreciation_runs.organization_id and m.user_id=(select auth.uid())));
create policy fixed_asset_depreciation_lines_member_read on public.fixed_asset_depreciation_lines for select to authenticated
using (exists(select 1 from public.organization_members m where m.organization_id=fixed_asset_depreciation_lines.organization_id and m.user_id=(select auth.uid())));
revoke all on public.fixed_assets,public.fixed_asset_depreciation_runs,public.fixed_asset_depreciation_lines from anon,authenticated;
grant select on public.fixed_assets,public.fixed_asset_depreciation_runs,public.fixed_asset_depreciation_lines to authenticated;

create or replace view public.fixed_asset_balances with (security_invoker=true) as
select f.organization_id,f.company_id,f.id as asset_id,f.asset_number,f.name,
 f.acquisition_date,f.placed_in_service_date,f.acquisition_cost,f.residual_value,
 f.useful_life_months,f.depreciation_method,f.status as asset_status,
 coalesce(sum(case when r.status='posted' then l.depreciation_amount else 0 end),0)::numeric(20,4) as accumulated_depreciation,
 (f.acquisition_cost-coalesce(sum(case when r.status='posted' then l.depreciation_amount else 0 end),0))::numeric(20,4) as net_book_value,
 greatest(f.acquisition_cost-f.residual_value-coalesce(sum(case when r.status='posted' then l.depreciation_amount else 0 end),0),0)::numeric(20,4) as remaining_depreciable_base,
 f.asset_account_id,f.accumulated_depreciation_account_id,f.depreciation_expense_account_id
from public.fixed_assets f
left join public.fixed_asset_depreciation_lines l on l.asset_id=f.id and l.company_id=f.company_id
left join public.fixed_asset_depreciation_runs r on r.id=l.run_id and r.company_id=l.company_id
group by f.organization_id,f.company_id,f.id,f.asset_number,f.name,f.acquisition_date,
 f.placed_in_service_date,f.acquisition_cost,f.residual_value,f.useful_life_months,
 f.depreciation_method,f.status,f.asset_account_id,f.accumulated_depreciation_account_id,
 f.depreciation_expense_account_id;
grant select on public.fixed_asset_balances to authenticated;

create or replace function private.create_fixed_asset(
 p_organization_id uuid,p_company_id uuid,p_asset_number text,p_name text,
 p_acquisition_date date,p_placed_in_service_date date,p_acquisition_cost numeric,
 p_residual_value numeric,p_useful_life_months integer,p_asset_account_id uuid,
 p_accumulated_depreciation_account_id uuid,p_depreciation_expense_account_id uuid,
 p_acquisition_journal_entry_id uuid
) returns table(asset_id uuid,status text)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_id uuid; v_journal_status text; v_registered numeric; v_supported numeric;
begin
 if v_actor is null or not exists(select 1 from public.organization_members m where m.organization_id=p_organization_id
   and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
  raise exception using errcode='42501',message='Fixed asset management permission required';
 end if;
 if not exists(select 1 from public.companies c where c.id=p_company_id and c.organization_id=p_organization_id) then
  raise exception using errcode='22023',message='Company does not belong to organization';
 end if;
 if p_asset_number is null or length(btrim(p_asset_number)) not between 1 and 80
   or p_name is null or length(btrim(p_name)) not between 1 and 200
   or p_acquisition_date is null or p_placed_in_service_date is null
   or p_placed_in_service_date<p_acquisition_date
   or p_acquisition_cost is null or p_acquisition_cost<=0 or p_acquisition_cost<>round(p_acquisition_cost,4)
   or p_residual_value is null or p_residual_value<0 or p_residual_value>=p_acquisition_cost
   or p_residual_value<>round(p_residual_value,4)
   or p_useful_life_months is null or p_useful_life_months not between 1 and 600
   or p_asset_account_id=p_accumulated_depreciation_account_id then
  raise exception using errcode='22023',message='Invalid fixed asset details';
 end if;
 if not exists(select 1 from public.accounts a where a.id=p_asset_account_id and a.company_id=p_company_id
   and a.organization_id=p_organization_id and a.is_active and a.account_type='asset')
 or not exists(select 1 from public.accounts a where a.id=p_accumulated_depreciation_account_id and a.company_id=p_company_id
   and a.organization_id=p_organization_id and a.is_active and a.account_type='asset')
 or not exists(select 1 from public.accounts a where a.id=p_depreciation_expense_account_id and a.company_id=p_company_id
   and a.organization_id=p_organization_id and a.is_active and a.account_type='expense') then
  raise exception using errcode='22023',message='Fixed asset mappings require active same-company asset and expense accounts';
 end if;
 perform 1 from public.companies c where c.id=p_company_id and c.organization_id=p_organization_id for update;
 select je.status into v_journal_status from public.journal_entries je
 where je.id=p_acquisition_journal_entry_id and je.company_id=p_company_id and je.organization_id=p_organization_id;
 if v_journal_status is distinct from 'posted' then
  raise exception using errcode='22023',message='Fixed asset requires an existing posted acquisition journal';
 end if;
 if exists(select 1 from public.journal_entries je where je.id=p_acquisition_journal_entry_id
   and je.company_id=p_company_id and je.reversal_of_entry_id is not null) then
  raise exception using errcode='22023',message='A reversal journal cannot be used as an asset acquisition source';
 end if;
 if exists(select 1 from public.journal_entries r where r.company_id=p_company_id
   and r.reversal_of_entry_id=p_acquisition_journal_entry_id) then
  raise exception using errcode='55000',message='A reversed journal cannot support a fixed asset registration';
 end if;
 select coalesce(sum(jl.debit-jl.credit),0) into v_supported
 from public.journal_entry_lines jl
 where jl.company_id=p_company_id and jl.journal_entry_id=p_acquisition_journal_entry_id
   and jl.account_id=p_asset_account_id;
 select coalesce(sum(f.acquisition_cost),0) into v_registered
 from public.fixed_assets f where f.company_id=p_company_id
   and f.acquisition_journal_entry_id=p_acquisition_journal_entry_id and f.asset_account_id=p_asset_account_id;
 if v_registered+p_acquisition_cost>v_supported then
  raise exception using errcode='22023',message='Registered asset cost cannot exceed the posted acquisition journal debit';
 end if;
 insert into public.fixed_assets(organization_id,company_id,asset_number,name,acquisition_date,
  placed_in_service_date,acquisition_cost,residual_value,useful_life_months,asset_account_id,
  accumulated_depreciation_account_id,depreciation_expense_account_id,acquisition_journal_entry_id,created_by)
 values(p_organization_id,p_company_id,btrim(p_asset_number),btrim(p_name),p_acquisition_date,
  p_placed_in_service_date,p_acquisition_cost,p_residual_value,p_useful_life_months,p_asset_account_id,
  p_accumulated_depreciation_account_id,p_depreciation_expense_account_id,p_acquisition_journal_entry_id,v_actor)
 returning id into v_id;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(p_organization_id,p_company_id,v_actor,'fixed_asset.registered','fixed_asset',v_id,
  pg_catalog.jsonb_build_object('asset_number',btrim(p_asset_number),'acquisition_cost',p_acquisition_cost,
   'source_journal_entry_id',p_acquisition_journal_entry_id,'depreciation_method','straight_line'));
 return query select v_id,'active'::text;
end;
$function$;
revoke all on function private.create_fixed_asset(uuid,uuid,text,text,date,date,numeric,numeric,integer,uuid,uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function private.create_fixed_asset(uuid,uuid,text,text,date,date,numeric,numeric,integer,uuid,uuid,uuid,uuid) to authenticated;
create or replace function public.create_fixed_asset(
 p_organization_id uuid,p_company_id uuid,p_asset_number text,p_name text,
 p_acquisition_date date,p_placed_in_service_date date,p_acquisition_cost numeric,
 p_residual_value numeric,p_useful_life_months integer,p_asset_account_id uuid,
 p_accumulated_depreciation_account_id uuid,p_depreciation_expense_account_id uuid,
 p_acquisition_journal_entry_id uuid
) returns table(asset_id uuid,status text)
language sql security invoker set search_path=''
as $function$ select * from private.create_fixed_asset($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13); $function$;
revoke all on function public.create_fixed_asset(uuid,uuid,text,text,date,date,numeric,numeric,integer,uuid,uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.create_fixed_asset(uuid,uuid,text,text,date,date,numeric,numeric,integer,uuid,uuid,uuid,uuid) to authenticated;

create or replace function private.create_fixed_asset_depreciation_run(p_company_id uuid,p_month_start date)
returns table(run_id uuid,journal_entry_id uuid,status text,line_count integer,total_depreciation numeric)
language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid:=auth.uid(); v_org uuid; v_period uuid; v_run uuid; v_month_end date;
 v_asset record; v_accum numeric; v_remaining numeric; v_monthly numeric; v_amount numeric;
 v_lines jsonb:='[]'::jsonb; v_journal uuid; v_count integer:=0; v_total numeric:=0;
begin
 if p_month_start is null or date_trunc('month',p_month_start::timestamp)::date<>p_month_start then
  raise exception using errcode='22023',message='Depreciation run date must be the first day of a month';
 end if;
 select c.organization_id into v_org from public.companies c where c.id=p_company_id;
 if v_org is null then raise exception using errcode='22023',message='Company not found'; end if;
 if v_actor is null or not exists(select 1 from public.organization_members m where m.organization_id=v_org
   and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
  raise exception using errcode='42501',message='Fixed asset depreciation permission required';
 end if;
 perform 1 from public.companies c where c.id=p_company_id and c.organization_id=v_org for update;
 if exists(select 1 from public.fixed_asset_depreciation_runs r where r.company_id=p_company_id and r.status='draft') then
  raise exception using errcode='55000',message='Post the existing depreciation run before creating another run';
 end if;
 v_month_end:=(p_month_start+interval '1 month - 1 day')::date;
 select ap.id into v_period from public.accounting_periods ap
 where ap.company_id=p_company_id and ap.organization_id=v_org and ap.status='open'
  and p_month_start>=ap.starts_on and v_month_end<=ap.ends_on
 order by ap.starts_on desc limit 1;
 if v_period is null then raise exception using errcode='22023',message='Depreciation month must be inside an open accounting period'; end if;
 insert into public.fixed_asset_depreciation_runs(organization_id,company_id,month_start,created_by)
 values(v_org,p_company_id,p_month_start,v_actor) returning id into v_run;

 for v_asset in
  select f.* from public.fixed_assets f
  where f.company_id=p_company_id and f.status='active' and f.placed_in_service_date<p_month_start
  order by f.asset_number for update
 loop
  select coalesce(sum(l.depreciation_amount),0) into v_accum
  from public.fixed_asset_depreciation_lines l
  join public.fixed_asset_depreciation_runs r on r.id=l.run_id and r.company_id=l.company_id
  where l.company_id=p_company_id and l.asset_id=v_asset.id and r.status='posted';
  v_remaining:=v_asset.acquisition_cost-v_asset.residual_value-v_accum;
  if v_remaining>0 then
   v_monthly:=greatest(round((v_asset.acquisition_cost-v_asset.residual_value)/v_asset.useful_life_months,4),0.0001);
   v_amount:=least(v_monthly,v_remaining);
   if v_amount>0 then
    insert into public.fixed_asset_depreciation_lines(organization_id,company_id,run_id,asset_id,month_start,
      depreciation_amount,accumulated_before,accumulated_after)
    values(v_org,p_company_id,v_run,v_asset.id,p_month_start,v_amount,v_accum,v_accum+v_amount);
    v_lines:=v_lines || pg_catalog.jsonb_build_array(
      pg_catalog.jsonb_build_object('account_id',v_asset.depreciation_expense_account_id,'debit',v_amount,'credit',0,'description','Depreciation - '||v_asset.asset_number),
      pg_catalog.jsonb_build_object('account_id',v_asset.accumulated_depreciation_account_id,'debit',0,'credit',v_amount,'description','Accumulated depreciation - '||v_asset.asset_number));
    v_total:=v_total+v_amount; v_count:=v_count+1;
   end if;
  end if;
 end loop;
 if v_count=0 then raise exception using errcode='22023',message='No fixed assets are eligible for depreciation in this month'; end if;
 if v_count>250 then raise exception using errcode='22023',message='Depreciation run exceeds the 250-asset journal limit'; end if;
 select j.entry_id into v_journal from private.create_journal_draft(
  v_org,p_company_id,v_period,v_month_end,'Fixed asset depreciation '||to_char(p_month_start,'YYYY-MM'),v_lines) j;
 update public.fixed_asset_depreciation_runs set journal_entry_id=v_journal where id=v_run and company_id=p_company_id;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(v_org,p_company_id,v_actor,'fixed_asset.depreciation_draft_created','fixed_asset_depreciation_run',v_run,
  pg_catalog.jsonb_build_object('month_start',p_month_start,'journal_entry_id',v_journal,'asset_count',v_count,'total_depreciation',v_total));
 return query select v_run,v_journal,'draft'::text,v_count,v_total;
end;
$function$;
revoke all on function private.create_fixed_asset_depreciation_run(uuid,date) from public,anon,authenticated;
grant execute on function private.create_fixed_asset_depreciation_run(uuid,date) to authenticated;
create or replace function public.create_fixed_asset_depreciation_run(p_company_id uuid,p_month_start date)
returns table(run_id uuid,journal_entry_id uuid,status text,line_count integer,total_depreciation numeric)
language sql security invoker set search_path=''
as $function$ select * from private.create_fixed_asset_depreciation_run($1,$2); $function$;
revoke all on function public.create_fixed_asset_depreciation_run(uuid,date) from public,anon,authenticated;
grant execute on function public.create_fixed_asset_depreciation_run(uuid,date) to authenticated;

create or replace function private.post_fixed_asset_depreciation_run(p_company_id uuid,p_run_id uuid)
returns table(run_id uuid,status text,posted_line_count integer,journal_entry_id uuid)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_journal uuid; v_journal_status text; v_count integer;
begin
 select r.organization_id,r.journal_entry_id into v_org,v_journal
 from public.fixed_asset_depreciation_runs r
 where r.id=p_run_id and r.company_id=p_company_id and r.status='draft' for update;
 if v_org is null then raise exception using errcode='22023',message='Draft depreciation run not found'; end if;
 if not exists(select 1 from public.organization_members m where m.organization_id=v_org
   and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
  raise exception using errcode='42501',message='Fixed asset posting permission required';
 end if;
 if v_journal is null then raise exception using errcode='22023',message='Create and post the linked depreciation journal before updating asset balances'; end if;
 perform 1 from public.companies c where c.id=p_company_id and c.organization_id=v_org for update;
 select je.status into v_journal_status from public.journal_entries je
 where je.id=v_journal and je.company_id=p_company_id;
 if v_journal_status is distinct from 'posted' then
  raise exception using errcode='22023',message='Linked depreciation journal must be posted before asset balances update';
 end if;
 select count(*) into v_count from public.fixed_asset_depreciation_lines l
 where l.run_id=p_run_id and l.company_id=p_company_id;
 update public.fixed_asset_depreciation_runs r
 set status='posted',posted_by=v_actor,posted_at=pg_catalog.now()
 where r.id=p_run_id and r.company_id=p_company_id and r.status='draft';
 if not found then raise exception using errcode='40001',message='Depreciation run state changed before posting'; end if;
 update public.fixed_assets f set status='fully_depreciated'
 where f.company_id=p_company_id and f.status='active'
 and f.acquisition_cost-f.residual_value<=(
   select coalesce(sum(l.depreciation_amount),0)
   from public.fixed_asset_depreciation_lines l
   join public.fixed_asset_depreciation_runs r on r.id=l.run_id and r.company_id=l.company_id
   where l.company_id=f.company_id and l.asset_id=f.id and r.status='posted'
 );
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(v_org,p_company_id,v_actor,'fixed_asset.depreciation_run_posted','fixed_asset_depreciation_run',p_run_id,
  pg_catalog.jsonb_build_object('journal_entry_id',v_journal,'line_count',v_count));
 return query select p_run_id,'posted'::text,v_count,v_journal;
end;
$function$;
revoke all on function private.post_fixed_asset_depreciation_run(uuid,uuid) from public,anon,authenticated;
grant execute on function private.post_fixed_asset_depreciation_run(uuid,uuid) to authenticated;
create or replace function public.post_fixed_asset_depreciation_run(p_company_id uuid,p_run_id uuid)
returns table(run_id uuid,status text,posted_line_count integer,journal_entry_id uuid)
language sql security invoker set search_path=''
as $function$ select * from private.post_fixed_asset_depreciation_run($1,$2); $function$;
revoke all on function public.post_fixed_asset_depreciation_run(uuid,uuid) from public,anon,authenticated;
grant execute on function public.post_fixed_asset_depreciation_run(uuid,uuid) to authenticated;


-- A posted acquisition or depreciation journal cannot be reversed without a matching
-- fixed-asset disposal/correction workflow; block reversal creation at the table boundary.
create or replace function private.prevent_fixed_asset_linked_journal_reversal()
returns trigger language plpgsql security definer set search_path=''
as $function$
begin
 if new.reversal_of_entry_id is not null and (
   exists(select 1 from public.fixed_assets f
     where f.company_id=new.company_id and f.acquisition_journal_entry_id=new.reversal_of_entry_id)
   or exists(select 1 from public.fixed_asset_depreciation_runs r
     where r.company_id=new.company_id and r.journal_entry_id=new.reversal_of_entry_id)
 ) then
  raise exception using errcode='55000',message='Journal is linked to the fixed-asset subledger; use a controlled disposal or correction workflow';
 end if;
 return new;
end;
$function$;
revoke all on function private.prevent_fixed_asset_linked_journal_reversal() from public,anon,authenticated;
drop trigger if exists prevent_fixed_asset_linked_journal_reversal on public.journal_entries;
create trigger prevent_fixed_asset_linked_journal_reversal
before insert or update on public.journal_entries
for each row execute function private.prevent_fixed_asset_linked_journal_reversal();
