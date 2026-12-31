-- Fixed asset register and straight-line depreciation subledger foundation.
-- This module records operational asset balances only; it does not generate GL journals or statutory tax depreciation.

create table public.fixed_assets (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null,
 company_id uuid not null,
 asset_number text not null check(length(btrim(asset_number)) between 1 and 80),
 name text not null check(length(btrim(name)) between 1 and 200),
 acquisition_date date not null,
 in_service_date date not null,
 acquisition_cost numeric(20,4) not null check(acquisition_cost>0),
 salvage_value numeric(20,4) not null default 0 check(salvage_value>=0),
 useful_life_months integer not null check(useful_life_months between 1 and 600),
 depreciation_method text not null default 'straight_line' check(depreciation_method='straight_line'),
 accumulated_depreciation numeric(20,4) not null default 0 check(accumulated_depreciation>=0),
 status text not null default 'draft' check(status in ('draft','active','disposed')),
 created_by uuid not null references auth.users(id) on delete restrict,
 created_at timestamptz not null default now(),
 approved_by uuid references auth.users(id) on delete restrict,
 approved_at timestamptz,
 unique(company_id,id),
 unique(company_id,asset_number),
 foreign key(organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
 check(salvage_value<=acquisition_cost),
 check(in_service_date>=acquisition_date),
 check(accumulated_depreciation<=acquisition_cost-salvage_value),
 check((status in ('active','disposed') and approved_by is not null and approved_at is not null) or (status='draft' and approved_by is null and approved_at is null))
);
create index fixed_assets_company_status_idx on public.fixed_assets(company_id,status,asset_number);

create table public.fixed_asset_depreciation_runs (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null,
 company_id uuid not null,
 period_id uuid not null,
 run_number text not null check(length(btrim(run_number)) between 1 and 80),
 depreciation_date date not null,
 status text not null default 'draft' check(status in ('draft','approved','posted')),
 created_by uuid not null references auth.users(id) on delete restrict,
 created_at timestamptz not null default now(),
 approved_by uuid references auth.users(id) on delete restrict,
 approved_at timestamptz,
 posted_by uuid references auth.users(id) on delete restrict,
 posted_at timestamptz,
 unique(company_id,id),
 unique(company_id,period_id),
 unique(company_id,run_number),
 foreign key(organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
 foreign key(company_id,period_id) references public.accounting_periods(company_id,id) on delete restrict,
 check((status in ('approved','posted') and approved_by is not null and approved_at is not null) or (status='draft' and approved_by is null and approved_at is null)),
 check((status='posted' and posted_by is not null and posted_at is not null) or (status<>'posted' and posted_by is null and posted_at is null))
);
create index fixed_asset_runs_company_date_idx on public.fixed_asset_depreciation_runs(company_id,depreciation_date desc);

create table public.fixed_asset_depreciation_run_lines (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null,
 company_id uuid not null,
 run_id uuid not null,
 asset_id uuid not null,
 line_number integer not null check(line_number>0),
 opening_accumulated_depreciation numeric(20,4) not null check(opening_accumulated_depreciation>=0),
 depreciation_amount numeric(20,4) not null check(depreciation_amount>0),
 closing_accumulated_depreciation numeric(20,4) not null check(closing_accumulated_depreciation>=opening_accumulated_depreciation),
 created_at timestamptz not null default now(),
 unique(run_id,line_number),
 unique(run_id,asset_id),
 foreign key(organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
 foreign key(company_id,run_id) references public.fixed_asset_depreciation_runs(company_id,id) on delete restrict,
 foreign key(company_id,asset_id) references public.fixed_assets(company_id,id) on delete restrict,
 check(closing_accumulated_depreciation=opening_accumulated_depreciation+depreciation_amount)
);
create index fixed_asset_run_lines_asset_idx on public.fixed_asset_depreciation_run_lines(company_id,asset_id,run_id);

alter table public.fixed_assets enable row level security;
alter table public.fixed_asset_depreciation_runs enable row level security;
alter table public.fixed_asset_depreciation_run_lines enable row level security;
create policy fixed_assets_member_read on public.fixed_assets for select to authenticated
using(exists(select 1 from public.organization_members m where m.organization_id=fixed_assets.organization_id and m.user_id=(select auth.uid())));
create policy fixed_asset_runs_member_read on public.fixed_asset_depreciation_runs for select to authenticated
using(exists(select 1 from public.organization_members m where m.organization_id=fixed_asset_depreciation_runs.organization_id and m.user_id=(select auth.uid())));
create policy fixed_asset_run_lines_member_read on public.fixed_asset_depreciation_run_lines for select to authenticated
using(exists(select 1 from public.organization_members m where m.organization_id=fixed_asset_depreciation_run_lines.organization_id and m.user_id=(select auth.uid())));
revoke insert,update,delete on public.fixed_assets,public.fixed_asset_depreciation_runs,public.fixed_asset_depreciation_run_lines from anon,authenticated;
grant select on public.fixed_assets,public.fixed_asset_depreciation_runs,public.fixed_asset_depreciation_run_lines to authenticated;

create or replace function private.create_fixed_asset(
 p_organization_id uuid,p_company_id uuid,p_asset_number text,p_name text,p_acquisition_date date,p_in_service_date date,
 p_acquisition_cost numeric,p_salvage_value numeric,p_useful_life_months integer
) returns table(asset_id uuid,status text)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_id uuid;
begin
 if v_actor is null or not exists(select 1 from public.organization_members m where m.organization_id=p_organization_id
  and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
  raise exception using errcode='42501',message='Fixed asset permission required'; end if;
 if not exists(select 1 from public.companies c where c.id=p_company_id and c.organization_id=p_organization_id) then
  raise exception using errcode='22023',message='Company does not belong to organization'; end if;
 if p_asset_number is null or length(btrim(p_asset_number)) not between 1 and 80 or p_name is null
  or length(btrim(p_name)) not between 1 and 200 or p_acquisition_date is null or p_in_service_date is null
  or p_in_service_date<p_acquisition_date or p_acquisition_cost is null or p_acquisition_cost<=0
  or p_salvage_value is null or p_salvage_value<0 or p_salvage_value>p_acquisition_cost
  or p_useful_life_months is null or p_useful_life_months not between 1 and 600 then
  raise exception using errcode='22023',message='Invalid fixed asset details'; end if;
 insert into public.fixed_assets(organization_id,company_id,asset_number,name,acquisition_date,in_service_date,
  acquisition_cost,salvage_value,useful_life_months,created_by)
 values(p_organization_id,p_company_id,btrim(p_asset_number),btrim(p_name),p_acquisition_date,p_in_service_date,
  p_acquisition_cost,p_salvage_value,p_useful_life_months,v_actor) returning id into v_id;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(p_organization_id,p_company_id,v_actor,'fixed_asset.created','fixed_asset',v_id,
  pg_catalog.jsonb_build_object('asset_number',btrim(p_asset_number),'acquisition_cost',p_acquisition_cost,'useful_life_months',p_useful_life_months));
 return query select v_id,'draft'::text;
end;
$function$;

create or replace function private.approve_fixed_asset(p_company_id uuid,p_asset_id uuid)
returns table(asset_id uuid,status text)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_creator uuid;
begin
 select a.organization_id,a.created_by into v_org,v_creator from public.fixed_assets a
 where a.id=p_asset_id and a.company_id=p_company_id and a.status='draft' for update;
 if v_org is null then raise exception using errcode='22023',message='Draft fixed asset not found'; end if;
 if not exists(select 1 from public.organization_members m where m.organization_id=v_org and m.user_id=v_actor and m.role in ('owner','admin','approver')) then
  raise exception using errcode='42501',message='Fixed asset approval permission required'; end if;
 if v_creator=v_actor then raise exception using errcode='42501',message='Fixed asset creator cannot approve their own asset'; end if;
 update public.fixed_assets as fa set status='active',approved_by=v_actor,approved_at=pg_catalog.now()
 where fa.id=p_asset_id and fa.company_id=p_company_id and fa.status='draft';
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id)
 values(v_org,p_company_id,v_actor,'fixed_asset.approved','fixed_asset',p_asset_id);
 return query select p_asset_id,'active'::text;
end;
$function$;

create or replace function private.create_fixed_asset_depreciation_run(
 p_organization_id uuid,p_company_id uuid,p_period_id uuid,p_run_number text,p_depreciation_date date
) returns table(run_id uuid,status text,line_count integer)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_id uuid; v_period record; v_asset record; v_n integer:=0; v_amount numeric;
begin
 if v_actor is null or not exists(select 1 from public.organization_members m where m.organization_id=p_organization_id
  and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
  raise exception using errcode='42501',message='Fixed asset permission required'; end if;
 perform 1 from public.companies c where c.id=p_company_id and c.organization_id=p_organization_id for update;
 select ap.starts_on,ap.ends_on,ap.status into v_period from public.accounting_periods ap
 where ap.id=p_period_id and ap.company_id=p_company_id and ap.organization_id=p_organization_id for update;
 if not found then raise exception using errcode='22023',message='Accounting period not found'; end if;
 if v_period.status<>'open' or p_depreciation_date not between v_period.starts_on and v_period.ends_on then
  raise exception using errcode='22023',message='Depreciation date must be within an open accounting period'; end if;
 if p_run_number is null or length(btrim(p_run_number)) not between 1 and 80 then
  raise exception using errcode='22023',message='Invalid depreciation run number'; end if;
 insert into public.fixed_asset_depreciation_runs(organization_id,company_id,period_id,run_number,depreciation_date,created_by)
 values(p_organization_id,p_company_id,p_period_id,btrim(p_run_number),p_depreciation_date,v_actor) returning id into v_id;
 for v_asset in select a.* from public.fixed_assets a where a.company_id=p_company_id and a.organization_id=p_organization_id
  and a.status='active' and a.in_service_date<=p_depreciation_date and a.accumulated_depreciation<a.acquisition_cost-a.salvage_value
  order by a.asset_number for update
 loop
  v_amount:=least(round((v_asset.acquisition_cost-v_asset.salvage_value)/v_asset.useful_life_months,4),
   v_asset.acquisition_cost-v_asset.salvage_value-v_asset.accumulated_depreciation);
  if v_amount>0 then
   insert into public.fixed_asset_depreciation_run_lines(organization_id,company_id,run_id,asset_id,line_number,
    opening_accumulated_depreciation,depreciation_amount,closing_accumulated_depreciation)
   values(p_organization_id,p_company_id,v_id,v_asset.id,v_n+1,v_asset.accumulated_depreciation,v_amount,v_asset.accumulated_depreciation+v_amount);
   v_n:=v_n+1;
  end if;
 end loop;
 if v_n=0 then raise exception using errcode='22023',message='No active depreciable assets are eligible for this period'; end if;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(p_organization_id,p_company_id,v_actor,'fixed_asset.depreciation_run_created','fixed_asset_depreciation_run',v_id,
  pg_catalog.jsonb_build_object('run_number',btrim(p_run_number),'line_count',v_n,'depreciation_date',p_depreciation_date));
 return query select v_id,'draft'::text,v_n;
end;
$function$;

create or replace function private.approve_fixed_asset_depreciation_run(p_company_id uuid,p_run_id uuid)
returns table(run_id uuid,status text)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_creator uuid;
begin
 select r.organization_id,r.created_by into v_org,v_creator from public.fixed_asset_depreciation_runs r
 where r.id=p_run_id and r.company_id=p_company_id and r.status='draft' for update;
 if v_org is null then raise exception using errcode='22023',message='Draft depreciation run not found'; end if;
 if not exists(select 1 from public.organization_members m where m.organization_id=v_org and m.user_id=v_actor and m.role in ('owner','admin','approver')) then
  raise exception using errcode='42501',message='Depreciation approval permission required'; end if;
 if v_creator=v_actor then raise exception using errcode='42501',message='Depreciation run creator cannot approve their own run'; end if;
 update public.fixed_asset_depreciation_runs as fr set status='approved',approved_by=v_actor,approved_at=pg_catalog.now()
 where fr.id=p_run_id and fr.company_id=p_company_id and fr.status='draft';
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id)
 values(v_org,p_company_id,v_actor,'fixed_asset.depreciation_run_approved','fixed_asset_depreciation_run',p_run_id);
 return query select p_run_id,'approved'::text;
end;
$function$;

create or replace function private.post_fixed_asset_depreciation_run(p_company_id uuid,p_run_id uuid)
returns table(run_id uuid,status text,line_count integer)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_n integer;
begin
 select r.organization_id into v_org from public.fixed_asset_depreciation_runs r
 where r.id=p_run_id and r.company_id=p_company_id and r.status='approved' for update;
 if v_org is null then raise exception using errcode='22023',message='Approved depreciation run not found'; end if;
 if not exists(select 1 from public.organization_members m where m.organization_id=v_org and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
  raise exception using errcode='42501',message='Depreciation posting permission required'; end if;
 perform 1 from public.companies c where c.id=p_company_id for update;
 if exists(select 1 from public.fixed_asset_depreciation_run_lines l
  join public.fixed_assets a on a.id=l.asset_id and a.company_id=l.company_id
  where l.run_id=p_run_id and l.company_id=p_company_id
   and a.accumulated_depreciation<>l.opening_accumulated_depreciation) then
  raise exception using errcode='40001',message='Asset balances changed after depreciation run creation'; end if;
 update public.fixed_assets a set accumulated_depreciation=l.closing_accumulated_depreciation
 from public.fixed_asset_depreciation_run_lines l
 where l.run_id=p_run_id and l.company_id=p_company_id and a.id=l.asset_id and a.company_id=l.company_id;
 get diagnostics v_n=row_count;
 update public.fixed_asset_depreciation_runs as fr set status='posted',posted_by=v_actor,posted_at=pg_catalog.now()
 where fr.id=p_run_id and fr.company_id=p_company_id and fr.status='approved';
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(v_org,p_company_id,v_actor,'fixed_asset.depreciation_run_posted','fixed_asset_depreciation_run',p_run_id,
  pg_catalog.jsonb_build_object('line_count',v_n));
 return query select p_run_id,'posted'::text,v_n;
end;
$function$;

create or replace function private.prevent_posted_fixed_asset_mutation()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare v_status text; v_id uuid; v_company uuid;
begin
 if tg_table_name='fixed_assets' then
  if tg_op='DELETE' and old.status<>'draft' then
   raise exception using errcode='55000',message='Approved fixed assets cannot be deleted';
  end if;
  if tg_op='UPDATE' and old.status<>'draft' and (
   new.organization_id is distinct from old.organization_id or new.company_id is distinct from old.company_id
   or new.asset_number is distinct from old.asset_number or new.name is distinct from old.name
   or new.acquisition_date is distinct from old.acquisition_date or new.in_service_date is distinct from old.in_service_date
   or new.acquisition_cost is distinct from old.acquisition_cost or new.salvage_value is distinct from old.salvage_value
   or new.useful_life_months is distinct from old.useful_life_months
   or new.depreciation_method is distinct from old.depreciation_method or new.status is distinct from old.status
  ) then
   raise exception using errcode='55000',message='Approved fixed asset master data is immutable';
  end if;
  if tg_op='UPDATE' and new.accumulated_depreciation<old.accumulated_depreciation then
   raise exception using errcode='55000',message='Accumulated depreciation cannot decrease';
  end if;
  if tg_op='DELETE' then return old; else return new; end if;
 end if;
 if tg_table_name='fixed_asset_depreciation_runs' then
  if old.status='posted' then raise exception using errcode='55000',message='Posted depreciation runs are immutable'; end if;
  if old.status='approved' and (
   new.organization_id is distinct from old.organization_id or new.company_id is distinct from old.company_id
   or new.period_id is distinct from old.period_id or new.run_number is distinct from old.run_number
   or new.depreciation_date is distinct from old.depreciation_date or new.created_by is distinct from old.created_by
   or new.approved_by is distinct from old.approved_by or new.approved_at is distinct from old.approved_at
   or new.status<>'posted'
  ) then
   raise exception using errcode='55000',message='Approved depreciation run metadata is immutable';
  end if;
  return new;
 end if;
 if tg_op='DELETE' then v_id:=old.run_id; v_company:=old.company_id; else v_id:=new.run_id; v_company:=new.company_id; end if;
 select r.status into v_status from public.fixed_asset_depreciation_runs r where r.id=v_id and r.company_id=v_company;
 if v_status is distinct from 'draft' then raise exception using errcode='55000',message='Depreciation lines can only change while the run is a draft'; end if;
 if tg_op='DELETE' then return old; else return new; end if;
end;
$function$;
create trigger fixed_asset_depreciation_immutable before update or delete on public.fixed_assets
for each row execute function private.prevent_posted_fixed_asset_mutation();
create trigger fixed_asset_run_immutable before update or delete on public.fixed_asset_depreciation_runs
for each row execute function private.prevent_posted_fixed_asset_mutation();
create trigger fixed_asset_run_line_immutable before insert or update or delete on public.fixed_asset_depreciation_run_lines
for each row execute function private.prevent_posted_fixed_asset_mutation();

revoke all on function private.create_fixed_asset(uuid,uuid,text,text,date,date,numeric,numeric,integer) from public,anon,authenticated;
revoke all on function private.approve_fixed_asset(uuid,uuid) from public,anon,authenticated;
revoke all on function private.create_fixed_asset_depreciation_run(uuid,uuid,uuid,text,date) from public,anon,authenticated;
revoke all on function private.approve_fixed_asset_depreciation_run(uuid,uuid) from public,anon,authenticated;
revoke all on function private.post_fixed_asset_depreciation_run(uuid,uuid) from public,anon,authenticated;
revoke all on function private.prevent_posted_fixed_asset_mutation() from public,anon,authenticated;
grant execute on function private.create_fixed_asset(uuid,uuid,text,text,date,date,numeric,numeric,integer) to authenticated;
grant execute on function private.approve_fixed_asset(uuid,uuid) to authenticated;
grant execute on function private.create_fixed_asset_depreciation_run(uuid,uuid,uuid,text,date) to authenticated;
grant execute on function private.approve_fixed_asset_depreciation_run(uuid,uuid) to authenticated;
grant execute on function private.post_fixed_asset_depreciation_run(uuid,uuid) to authenticated;

create or replace function public.create_fixed_asset(p_organization_id uuid,p_company_id uuid,p_asset_number text,p_name text,p_acquisition_date date,p_in_service_date date,p_acquisition_cost numeric,p_salvage_value numeric,p_useful_life_months integer)
returns table(asset_id uuid,status text) language sql security invoker set search_path=''
as $function$ select * from private.create_fixed_asset($1,$2,$3,$4,$5,$6,$7,$8,$9); $function$;
create or replace function public.approve_fixed_asset(p_company_id uuid,p_asset_id uuid)
returns table(asset_id uuid,status text) language sql security invoker set search_path=''
as $function$ select * from private.approve_fixed_asset($1,$2); $function$;
create or replace function public.create_fixed_asset_depreciation_run(p_organization_id uuid,p_company_id uuid,p_period_id uuid,p_run_number text,p_depreciation_date date)
returns table(run_id uuid,status text,line_count integer) language sql security invoker set search_path=''
as $function$ select * from private.create_fixed_asset_depreciation_run($1,$2,$3,$4,$5); $function$;
create or replace function public.approve_fixed_asset_depreciation_run(p_company_id uuid,p_run_id uuid)
returns table(run_id uuid,status text) language sql security invoker set search_path=''
as $function$ select * from private.approve_fixed_asset_depreciation_run($1,$2); $function$;
create or replace function public.post_fixed_asset_depreciation_run(p_company_id uuid,p_run_id uuid)
returns table(run_id uuid,status text,line_count integer) language sql security invoker set search_path=''
as $function$ select * from private.post_fixed_asset_depreciation_run($1,$2); $function$;
revoke all on function public.create_fixed_asset(uuid,uuid,text,text,date,date,numeric,numeric,integer) from public,anon,authenticated;
revoke all on function public.approve_fixed_asset(uuid,uuid) from public,anon,authenticated;
revoke all on function public.create_fixed_asset_depreciation_run(uuid,uuid,uuid,text,date) from public,anon,authenticated;
revoke all on function public.approve_fixed_asset_depreciation_run(uuid,uuid) from public,anon,authenticated;
revoke all on function public.post_fixed_asset_depreciation_run(uuid,uuid) from public,anon,authenticated;
grant execute on function public.create_fixed_asset(uuid,uuid,text,text,date,date,numeric,numeric,integer) to authenticated;
grant execute on function public.approve_fixed_asset(uuid,uuid) to authenticated;
grant execute on function public.create_fixed_asset_depreciation_run(uuid,uuid,uuid,text,date) to authenticated;
grant execute on function public.approve_fixed_asset_depreciation_run(uuid,uuid) to authenticated;
grant execute on function public.post_fixed_asset_depreciation_run(uuid,uuid) to authenticated;
