-- Version 02750 follows the inventory-costing and budgeting migrations (02650, 02700).
-- This keeps fixed-asset depreciation GL integration unique across the parallel feature stacks.
-- Link fixed-asset depreciation subledger posting to the general ledger.
-- Depreciation runs create a balanced journal draft; approval and GL posting
-- remain independent. The subledger run cannot post until its linked journal posts.

alter table public.fixed_assets
  add column depreciation_expense_account_id uuid,
  add column accumulated_depreciation_account_id uuid,
  add constraint fixed_assets_depreciation_expense_account_fk
    foreign key(company_id,depreciation_expense_account_id)
    references public.accounts(company_id,id) on delete restrict,
  add constraint fixed_assets_accumulated_depreciation_account_fk
    foreign key(company_id,accumulated_depreciation_account_id)
    references public.accounts(company_id,id) on delete restrict;

alter table public.fixed_asset_depreciation_runs
  add column journal_entry_id uuid,
  add constraint fixed_asset_runs_journal_entry_fk
    foreign key(company_id,journal_entry_id)
    references public.journal_entries(company_id,id) on delete restrict,
  add constraint fixed_asset_runs_journal_entry_unique
    unique(company_id,journal_entry_id);

-- Replace the legacy create signature so every newly registered asset has
-- explicit, same-company GL mappings. Drop its public invoker wrapper first.
drop function public.create_fixed_asset(uuid,uuid,text,text,date,date,numeric,numeric,integer);
drop function private.create_fixed_asset(uuid,uuid,text,text,date,date,numeric,numeric,integer);

create or replace function private.create_fixed_asset(
 p_organization_id uuid,p_company_id uuid,p_asset_number text,p_name text,p_acquisition_date date,p_in_service_date date,
 p_acquisition_cost numeric,p_salvage_value numeric,p_useful_life_months integer,
 p_depreciation_expense_account_id uuid,p_accumulated_depreciation_account_id uuid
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
 if p_depreciation_expense_account_id is null or p_accumulated_depreciation_account_id is null
  or p_depreciation_expense_account_id=p_accumulated_depreciation_account_id
  or not exists(select 1 from public.accounts a where a.id=p_depreciation_expense_account_id
   and a.company_id=p_company_id and a.organization_id=p_organization_id and a.account_type='expense' and a.is_active)
  or not exists(select 1 from public.accounts a where a.id=p_accumulated_depreciation_account_id
   and a.company_id=p_company_id and a.organization_id=p_organization_id and a.account_type='asset' and a.is_active) then
  raise exception using errcode='22023',message='Depreciation accounts must be active same-company expense and asset accounts'; end if;
 insert into public.fixed_assets(organization_id,company_id,asset_number,name,acquisition_date,in_service_date,
  acquisition_cost,salvage_value,useful_life_months,depreciation_expense_account_id,accumulated_depreciation_account_id,created_by)
 values(p_organization_id,p_company_id,btrim(p_asset_number),btrim(p_name),p_acquisition_date,p_in_service_date,
  p_acquisition_cost,p_salvage_value,p_useful_life_months,p_depreciation_expense_account_id,p_accumulated_depreciation_account_id,v_actor)
 returning id into v_id;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(p_organization_id,p_company_id,v_actor,'fixed_asset.created','fixed_asset',v_id,
  pg_catalog.jsonb_build_object('asset_number',btrim(p_asset_number),'acquisition_cost',p_acquisition_cost,
   'useful_life_months',p_useful_life_months,'depreciation_expense_account_id',p_depreciation_expense_account_id,
   'accumulated_depreciation_account_id',p_accumulated_depreciation_account_id));
 return query select v_id,'draft'::text;
end;
$function$;

create or replace function private.create_fixed_asset_depreciation_journal(p_company_id uuid,p_run_id uuid)
returns table(run_id uuid,journal_entry_id uuid,journal_status text,line_count integer,total_debit numeric,total_credit numeric)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_run record; v_lines jsonb; v_entry uuid; v_count integer; v_total numeric;
begin
 if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
 select r.organization_id,r.period_id,r.depreciation_date,r.run_number,r.status,r.journal_entry_id
 into v_run from public.fixed_asset_depreciation_runs r
 where r.id=p_run_id and r.company_id=p_company_id for update;
 if not found then raise exception using errcode='P0002',message='Depreciation run not found'; end if;
 if not exists(select 1 from public.organization_members m where m.organization_id=v_run.organization_id
  and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
  raise exception using errcode='42501',message='Accounting access required'; end if;
 if v_run.status<>'approved' then raise exception using errcode='22023',message='Only approved depreciation runs can create journal drafts'; end if;
 if v_run.journal_entry_id is not null then raise exception using errcode='23505',message='Depreciation run already has a linked journal'; end if;
 if exists(
  select 1 from public.fixed_asset_depreciation_run_lines l
  join public.fixed_assets a on a.id=l.asset_id and a.company_id=l.company_id
  left join public.accounts e on e.id=a.depreciation_expense_account_id and e.company_id=a.company_id
  left join public.accounts c on c.id=a.accumulated_depreciation_account_id and c.company_id=a.company_id
  where l.run_id=p_run_id and l.company_id=p_company_id
   and (e.id is null or e.account_type<>'expense' or not e.is_active
     or c.id is null or c.account_type<>'asset' or not c.is_active)
 ) then raise exception using errcode='22023',message='An asset has missing or invalid depreciation account mappings'; end if;
 with grouped as (
  select a.depreciation_expense_account_id as account_id,sum(l.depreciation_amount) as debit,0::numeric as credit,
   'Depreciation expense'::text as description
  from public.fixed_asset_depreciation_run_lines l join public.fixed_assets a
   on a.id=l.asset_id and a.company_id=l.company_id
  where l.run_id=p_run_id and l.company_id=p_company_id
  group by a.depreciation_expense_account_id
  union all
  select a.accumulated_depreciation_account_id,sum(0::numeric),sum(l.depreciation_amount),
   'Accumulated depreciation'
  from public.fixed_asset_depreciation_run_lines l join public.fixed_assets a
   on a.id=l.asset_id and a.company_id=l.company_id
  where l.run_id=p_run_id and l.company_id=p_company_id
  group by a.accumulated_depreciation_account_id
 )
 select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
   'account_id',account_id,'debit',debit,'credit',credit,'description',description
 ) order by description,account_id),count(*)::integer,sum(debit)
 into v_lines,v_count,v_total from grouped where debit+credit>0;
 if v_count<2 or v_total is null or v_total<=0 then
  raise exception using errcode='22023',message='Depreciation run has no journalable value'; end if;
 select d.entry_id into v_entry from private.create_journal_draft(
  v_run.organization_id,p_company_id,v_run.period_id,v_run.depreciation_date,
  'Fixed asset depreciation - '||v_run.run_number,v_lines
 ) d;
 update public.fixed_asset_depreciation_runs r set journal_entry_id=v_entry
 where r.id=p_run_id and r.company_id=p_company_id and r.status='approved' and r.journal_entry_id is null;
 if not found then raise exception using errcode='40001',message='Depreciation journal link changed concurrently'; end if;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(v_run.organization_id,p_company_id,v_actor,'fixed_asset.depreciation_journal_created',
  'fixed_asset_depreciation_run',p_run_id,pg_catalog.jsonb_build_object('journal_entry_id',v_entry,'total',v_total,'line_count',v_count));
 return query select p_run_id,v_entry,'draft'::text,v_count,v_total,v_total;
end;
$function$;

create or replace function private.post_fixed_asset_depreciation_run(p_company_id uuid,p_run_id uuid)
returns table(run_id uuid,status text,line_count integer)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_journal uuid; v_n integer;
begin
 select r.organization_id,r.journal_entry_id into v_org,v_journal
 from public.fixed_asset_depreciation_runs r
 where r.id=p_run_id and r.company_id=p_company_id and r.status='approved' for update;
 if v_org is null then raise exception using errcode='22023',message='Approved depreciation run not found'; end if;
 if not exists(select 1 from public.organization_members m where m.organization_id=v_org
  and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
  raise exception using errcode='42501',message='Depreciation posting permission required'; end if;
 perform 1 from public.companies c where c.id=p_company_id for update;
 if v_journal is null or not exists(select 1 from public.journal_entries je
  where je.id=v_journal and je.company_id=p_company_id and je.status='posted') then
  raise exception using errcode='22023',message='Linked depreciation journal must be posted before the asset subledger run'; end if;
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
  pg_catalog.jsonb_build_object('line_count',v_n,'journal_entry_id',v_journal));
 return query select p_run_id,'posted'::text,v_n;
end;
$function$;

-- Extend the existing immutability guard to protect account mappings and allow
-- only a one-time journal link while an approved run awaits GL approval/posting.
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
   or new.depreciation_expense_account_id is distinct from old.depreciation_expense_account_id
   or new.accumulated_depreciation_account_id is distinct from old.accumulated_depreciation_account_id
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
   or new.status not in ('approved','posted')
   or (new.journal_entry_id is distinct from old.journal_entry_id
     and (old.journal_entry_id is not null or new.journal_entry_id is null))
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

create or replace function public.create_fixed_asset(
 p_organization_id uuid,p_company_id uuid,p_asset_number text,p_name text,p_acquisition_date date,p_in_service_date date,
 p_acquisition_cost numeric,p_salvage_value numeric,p_useful_life_months integer,
 p_depreciation_expense_account_id uuid,p_accumulated_depreciation_account_id uuid
) returns table(asset_id uuid,status text) language sql security invoker set search_path=''
as $function$ select * from private.create_fixed_asset($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11); $function$;

create or replace function public.create_fixed_asset_depreciation_journal(p_company_id uuid,p_run_id uuid)
returns table(run_id uuid,journal_entry_id uuid,journal_status text,line_count integer,total_debit numeric,total_credit numeric)
language sql security invoker set search_path=''
as $function$ select * from private.create_fixed_asset_depreciation_journal($1,$2); $function$;

revoke all on function private.create_fixed_asset(uuid,uuid,text,text,date,date,numeric,numeric,integer,uuid,uuid) from public,anon,authenticated;
revoke all on function private.create_fixed_asset_depreciation_journal(uuid,uuid) from public,anon,authenticated;
revoke all on function private.post_fixed_asset_depreciation_run(uuid,uuid) from public,anon,authenticated;
grant execute on function private.create_fixed_asset(uuid,uuid,text,text,date,date,numeric,numeric,integer,uuid,uuid) to authenticated;
grant execute on function private.create_fixed_asset_depreciation_journal(uuid,uuid) to authenticated;
grant execute on function private.post_fixed_asset_depreciation_run(uuid,uuid) to authenticated;

revoke all on function public.create_fixed_asset(uuid,uuid,text,text,date,date,numeric,numeric,integer,uuid,uuid) from public,anon,authenticated;
revoke all on function public.create_fixed_asset_depreciation_journal(uuid,uuid) from public,anon,authenticated;
revoke all on function public.post_fixed_asset_depreciation_run(uuid,uuid) from public,anon,authenticated;
grant execute on function public.create_fixed_asset(uuid,uuid,text,text,date,date,numeric,numeric,integer,uuid,uuid) to authenticated;
grant execute on function public.create_fixed_asset_depreciation_journal(uuid,uuid) to authenticated;
grant execute on function public.post_fixed_asset_depreciation_run(uuid,uuid) to authenticated;
