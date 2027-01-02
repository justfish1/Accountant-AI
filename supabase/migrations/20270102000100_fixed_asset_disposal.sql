-- Fixed asset disposal (sale or scrapping) with an independently approved journal.
-- Partial-period depreciation is not computed: post the due depreciation runs first.
create table public.fixed_asset_disposals (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  asset_id uuid not null,
  disposal_date date not null,
  proceeds numeric(20,4) not null check (proceeds>=0),
  accumulated_depreciation numeric(20,4) not null,
  gain_loss numeric(20,4) not null,
  journal_entry_id uuid,
  status text not null default 'pending' check (status in ('pending','completed','cancelled')),
  created_by uuid not null,
  created_at timestamptz not null default now(),
  completed_at timestamptz,
  foreign key (company_id,asset_id) references public.fixed_assets(company_id,id) on delete restrict,
  foreign key (company_id,journal_entry_id) references public.journal_entries(company_id,id) on delete restrict
);
create unique index fixed_asset_disposals_one_live_idx on public.fixed_asset_disposals(company_id,asset_id)
  where status<>'cancelled';
alter table public.fixed_asset_disposals enable row level security;
revoke all on public.fixed_asset_disposals from anon,authenticated;
grant select on public.fixed_asset_disposals to authenticated;
create policy fixed_asset_disposals_member_read on public.fixed_asset_disposals for select to authenticated
  using (exists(select 1 from public.organization_members m
    where m.organization_id=fixed_asset_disposals.organization_id and m.user_id=(select auth.uid())));

create or replace function private.create_fixed_asset_disposal(
  p_company_id uuid,p_asset_id uuid,p_disposal_date date,p_proceeds numeric,
  p_asset_account_id uuid,p_proceeds_account_id uuid,p_gain_loss_account_id uuid
) returns uuid
language plpgsql security definer set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid(); v_a public.fixed_assets%rowtype; v_period uuid; v_diff numeric;
  v_lines jsonb:='[]'::jsonb; v_journal uuid; v_id uuid;
begin
  select * into v_a from public.fixed_assets a where a.id=p_asset_id and a.company_id=p_company_id for update;
  if v_a.id is null or v_actor is null or not exists(select 1 from public.organization_members m
    where m.organization_id=v_a.organization_id and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Fixed asset permission required';
  end if;
  if v_a.status<>'active' then
    raise exception using errcode='22023',message='Only an active asset can be disposed';
  end if;
  if p_disposal_date is null or p_disposal_date<v_a.in_service_date or p_proceeds is null
    or p_proceeds<0 or p_proceeds<>round(p_proceeds,4) then
    raise exception using errcode='22023',message='Invalid disposal date or proceeds';
  end if;
  if exists(select 1 from public.fixed_asset_disposals d
    where d.company_id=p_company_id and d.asset_id=p_asset_id and d.status<>'cancelled') then
    raise exception using errcode='22023',message='Asset already has a disposal';
  end if;
  if exists(select 1 from public.fixed_asset_depreciation_run_lines l
    join public.fixed_asset_depreciation_runs r on r.id=l.run_id and r.company_id=l.company_id
    where l.company_id=p_company_id and l.asset_id=p_asset_id
      and (r.status in ('draft','approved')
        or (r.status='posted' and r.reversed_at is null and r.depreciation_date>p_disposal_date))) then
    raise exception using errcode='22023',message='Resolve open or later depreciation runs before disposal';
  end if;
  v_diff:=p_proceeds-(v_a.acquisition_cost-v_a.accumulated_depreciation);
  if not exists(select 1 from public.accounts a where a.id=p_asset_account_id and a.company_id=p_company_id
      and a.is_active and a.account_type='asset' and a.id<>v_a.accumulated_depreciation_account_id)
    or (p_proceeds>0 and not exists(select 1 from public.accounts a where a.id=p_proceeds_account_id
      and a.company_id=p_company_id and a.is_active and a.account_type='asset' and a.id<>p_asset_account_id))
    or (v_diff<>0 and not exists(select 1 from public.accounts a where a.id=p_gain_loss_account_id
      and a.company_id=p_company_id and a.is_active
      and a.account_type=case when v_diff>0 then 'revenue' else 'expense' end)) then
    raise exception using errcode='22023',message='Disposal accounts do not match the disposal';
  end if;
  select ap.id into v_period from public.accounting_periods ap
    where ap.company_id=p_company_id and ap.status='open' and p_disposal_date between ap.starts_on and ap.ends_on
    order by ap.starts_on desc limit 1;
  if v_period is null then
    raise exception using errcode='22023',message='Entry date must be inside an open accounting period';
  end if;

  if v_a.accumulated_depreciation>0 then
    v_lines:=v_lines||pg_catalog.jsonb_build_object('account_id',v_a.accumulated_depreciation_account_id,'debit',v_a.accumulated_depreciation,'credit',0);
  end if;
  if p_proceeds>0 then
    v_lines:=v_lines||pg_catalog.jsonb_build_object('account_id',p_proceeds_account_id,'debit',p_proceeds,'credit',0);
  end if;
  if v_diff<0 then
    v_lines:=v_lines||pg_catalog.jsonb_build_object('account_id',p_gain_loss_account_id,'debit',-v_diff,'credit',0);
  end if;
  v_lines:=v_lines||pg_catalog.jsonb_build_object('account_id',p_asset_account_id,'debit',0,'credit',v_a.acquisition_cost);
  if v_diff>0 then
    v_lines:=v_lines||pg_catalog.jsonb_build_object('account_id',p_gain_loss_account_id,'debit',0,'credit',v_diff);
  end if;
  select j.entry_id into v_journal from private.create_journal_draft(
    v_a.organization_id,p_company_id,v_period,p_disposal_date,'Disposal of asset '||v_a.asset_number,v_lines) j;
  insert into public.fixed_asset_disposals(organization_id,company_id,asset_id,disposal_date,proceeds,
    accumulated_depreciation,gain_loss,journal_entry_id,created_by)
  values(v_a.organization_id,p_company_id,p_asset_id,p_disposal_date,p_proceeds,
    v_a.accumulated_depreciation,v_diff,v_journal,v_actor) returning id into v_id;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_a.organization_id,p_company_id,v_actor,'fixed_asset.disposal_drafted','fixed_asset',p_asset_id,
    pg_catalog.jsonb_build_object('journal_entry_id',v_journal,'proceeds',p_proceeds,'gain_loss',v_diff));
  return v_id;
end;
$function$;

-- p_action: 'complete' after the journal is posted, or 'cancel' while it is not.
create or replace function private.resolve_fixed_asset_disposal(p_company_id uuid,p_disposal_id uuid,p_action text)
returns text
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_d public.fixed_asset_disposals%rowtype; v_journal_status text;
begin
  select * into v_d from public.fixed_asset_disposals d
    where d.id=p_disposal_id and d.company_id=p_company_id for update;
  if v_d.id is null or v_actor is null or not exists(select 1 from public.organization_members m
    where m.organization_id=v_d.organization_id and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Fixed asset permission required';
  end if;
  if v_d.status<>'pending' or p_action is null or p_action not in ('complete','cancel') then
    raise exception using errcode='22023',message='Pending disposal not found';
  end if;
  select je.status into v_journal_status from public.journal_entries je
    where je.id=v_d.journal_entry_id and je.company_id=p_company_id for update;
  if p_action='complete' then
    if v_journal_status is distinct from 'posted' then
      raise exception using errcode='22023',message='Post the disposal journal first';
    end if;
    if not exists(select 1 from public.fixed_assets a where a.id=v_d.asset_id and a.company_id=p_company_id
      and a.accumulated_depreciation=v_d.accumulated_depreciation for update) then
      raise exception using errcode='55000',message='Asset depreciation changed after the disposal was drafted';
    end if;
    update public.fixed_asset_disposals set status='completed',completed_at=pg_catalog.now() where id=v_d.id;
    update public.fixed_assets set status='disposed' where id=v_d.asset_id and company_id=p_company_id;
  else
    if v_journal_status is null or v_journal_status not in ('draft','approved') then
      raise exception using errcode='55000',message='A posted disposal journal cannot be cancelled';
    end if;
    update public.fixed_asset_disposals set status='cancelled',journal_entry_id=null where id=v_d.id;
    delete from public.journal_entry_lines l where l.journal_entry_id=v_d.journal_entry_id and l.company_id=p_company_id;
    delete from public.journal_entries je where je.id=v_d.journal_entry_id and je.company_id=p_company_id;
  end if;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id)
  values(v_d.organization_id,p_company_id,v_actor,
    case when p_action='complete' then 'fixed_asset.disposed' else 'fixed_asset.disposal_cancelled' end,
    'fixed_asset',v_d.asset_id);
  return case when p_action='complete' then 'completed' else 'cancelled' end;
end;
$function$;

-- No depreciation while a disposal is pending: it would make the disposal journal stale.
create or replace function private.block_depreciation_during_disposal()
returns trigger language plpgsql security definer set search_path=''
as $function$
begin
  if exists(select 1 from public.fixed_asset_disposals d
    where d.company_id=new.company_id and d.asset_id=new.asset_id and d.status='pending') then
    raise exception using errcode='55000',message='Asset has a pending disposal';
  end if;
  return new;
end;
$function$;
create trigger block_depreciation_during_disposal before insert on public.fixed_asset_depreciation_run_lines
  for each row execute function private.block_depreciation_during_disposal();

create or replace function private.block_generic_reversal_of_disposal_journal()
returns trigger language plpgsql security definer set search_path=''
as $function$
begin
  if new.reversal_of_entry_id is not null and exists(select 1 from public.fixed_asset_disposals d
    where d.company_id=new.company_id and d.journal_entry_id=new.reversal_of_entry_id) then
    raise exception using errcode='55000',
      message='Journal entry is linked to an operational subledger; use a module-specific reversal workflow';
  end if;
  return new;
end;
$function$;
create trigger journal_entries_block_disposal_reversal before insert or update of reversal_of_entry_id
  on public.journal_entries for each row execute function private.block_generic_reversal_of_disposal_journal();
revoke all on function private.block_depreciation_during_disposal() from public,anon,authenticated;
revoke all on function private.block_generic_reversal_of_disposal_journal() from public,anon,authenticated;

create or replace function public.create_fixed_asset_disposal(p_company_id uuid,p_asset_id uuid,p_disposal_date date,p_proceeds numeric,p_asset_account_id uuid,p_proceeds_account_id uuid,p_gain_loss_account_id uuid)
returns uuid language sql security invoker set search_path=''
as $function$ select private.create_fixed_asset_disposal($1,$2,$3,$4,$5,$6,$7); $function$;
revoke all on function private.create_fixed_asset_disposal(uuid,uuid,date,numeric,uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function private.create_fixed_asset_disposal(uuid,uuid,date,numeric,uuid,uuid,uuid) to authenticated;
revoke all on function public.create_fixed_asset_disposal(uuid,uuid,date,numeric,uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.create_fixed_asset_disposal(uuid,uuid,date,numeric,uuid,uuid,uuid) to authenticated;

create or replace function public.resolve_fixed_asset_disposal(p_company_id uuid,p_disposal_id uuid,p_action text)
returns text language sql security invoker set search_path=''
as $function$ select private.resolve_fixed_asset_disposal($1,$2,$3); $function$;
revoke all on function private.resolve_fixed_asset_disposal(uuid,uuid,text) from public,anon,authenticated;
grant execute on function private.resolve_fixed_asset_disposal(uuid,uuid,text) to authenticated;
revoke all on function public.resolve_fixed_asset_disposal(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.resolve_fixed_asset_disposal(uuid,uuid,text) to authenticated;

CREATE OR REPLACE FUNCTION private.prevent_posted_fixed_asset_mutation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_status text;
  v_id uuid;
  v_company uuid;
begin
  if tg_table_name='fixed_assets' then
    if tg_op='UPDATE' and old.status='disposed' then
      raise exception using errcode='55000',message='Disposed fixed assets are immutable';
    end if;
    if tg_op='DELETE' and old.status<>'draft' then
      raise exception using errcode='55000',message='Approved fixed assets cannot be deleted';
    end if;
    if tg_op='UPDATE' and old.status<>'draft' and (
      new.organization_id is distinct from old.organization_id
      or new.company_id is distinct from old.company_id
      or new.asset_number is distinct from old.asset_number
      or new.name is distinct from old.name
      or new.acquisition_date is distinct from old.acquisition_date
      or new.in_service_date is distinct from old.in_service_date
      or new.acquisition_cost is distinct from old.acquisition_cost
      or new.salvage_value is distinct from old.salvage_value
      or new.useful_life_months is distinct from old.useful_life_months
      or new.depreciation_method is distinct from old.depreciation_method
      or (new.status is distinct from old.status and not (old.status='active' and new.status='disposed'
        and exists(select 1 from public.fixed_asset_disposals d
          where d.company_id=old.company_id and d.asset_id=old.id and d.status='completed')))
      or new.depreciation_expense_account_id is distinct from old.depreciation_expense_account_id
      or new.accumulated_depreciation_account_id is distinct from old.accumulated_depreciation_account_id
    ) then
      raise exception using errcode='55000',message='Approved fixed asset master data is immutable';
    end if;
    if tg_op='UPDATE' and new.accumulated_depreciation<old.accumulated_depreciation
       and not exists (
         select 1
         from private.fixed_asset_depreciation_reversal_requests req
         join public.fixed_asset_depreciation_run_lines l
           on l.company_id=req.company_id and l.run_id=req.run_id
         where req.company_id=old.company_id
           and l.asset_id=old.id
           and req.posted_at is null
           and req.reversal_journal_entry_id is not null
           and new.accumulated_depreciation=l.opening_accumulated_depreciation
           and old.accumulated_depreciation=l.closing_accumulated_depreciation
           and exists (
             select 1 from public.journal_entries je
             where je.company_id=req.company_id
               and je.id=req.reversal_journal_entry_id
               and je.status='posted'
               and je.reversal_of_entry_id=req.original_journal_entry_id
           )
       ) then
      raise exception using errcode='55000',message='Accumulated depreciation cannot decrease outside a posted module reversal';
    end if;
    if tg_op='DELETE' then return old; else return new; end if;
  end if;

  if tg_table_name='fixed_asset_depreciation_runs' then
    if old.status='posted' then
      if tg_op='DELETE'
         or new.organization_id is distinct from old.organization_id
         or new.company_id is distinct from old.company_id
         or new.period_id is distinct from old.period_id
         or new.run_number is distinct from old.run_number
         or new.depreciation_date is distinct from old.depreciation_date
         or new.created_by is distinct from old.created_by
         or new.created_at is distinct from old.created_at
         or new.approved_by is distinct from old.approved_by
         or new.approved_at is distinct from old.approved_at
         or new.posted_by is distinct from old.posted_by
         or new.posted_at is distinct from old.posted_at
         or new.status is distinct from old.status
         or new.journal_entry_id is distinct from old.journal_entry_id
         or old.reversed_at is not null
         or new.reversed_at is null
         or new.reversed_by is null
         or new.reversal_journal_entry_id is null
         or not exists (
           select 1
           from private.fixed_asset_depreciation_reversal_requests req
           join public.journal_entries je
             on je.company_id=req.company_id and je.id=req.reversal_journal_entry_id
           where req.company_id=old.company_id and req.run_id=old.id
             and req.reversal_journal_entry_id=new.reversal_journal_entry_id
             and req.posted_at is null and je.status='posted'
         ) then
        raise exception using errcode='55000',message='Posted depreciation runs are immutable except for a verified module reversal';
      end if;
      return new;
    end if;

    if old.status='approved' and (
      new.organization_id is distinct from old.organization_id
      or new.company_id is distinct from old.company_id
      or new.period_id is distinct from old.period_id
      or new.run_number is distinct from old.run_number
      or new.depreciation_date is distinct from old.depreciation_date
      or new.created_by is distinct from old.created_by
      or new.approved_by is distinct from old.approved_by
      or new.approved_at is distinct from old.approved_at
      or new.status not in ('approved','posted')
      or (new.journal_entry_id is distinct from old.journal_entry_id
        and (old.journal_entry_id is not null or new.journal_entry_id is null))
    ) then
      raise exception using errcode='55000',message='Approved depreciation run metadata is immutable';
    end if;
    return new;
  end if;

  if tg_op='DELETE' then
    v_id:=old.run_id;
    v_company:=old.company_id;
  else
    v_id:=new.run_id;
    v_company:=new.company_id;
  end if;
  select r.status into v_status
  from public.fixed_asset_depreciation_runs r
  where r.id=v_id and r.company_id=v_company;
  if v_status is distinct from 'draft' then
    raise exception using errcode='55000',message='Depreciation lines can only change while the run is a draft';
  end if;
  if tg_op='DELETE' then return old; else return new; end if;
end;
$function$;
