-- Controlled, atomic reversal for posted fixed-asset depreciation runs.
-- The GL reversal remains a draft until independently approved and posted.
-- Only posting that linked reversal journal changes the asset subledger.

create table private.fixed_asset_depreciation_reversal_requests (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  run_id uuid not null,
  original_journal_entry_id uuid not null,
  reversal_journal_entry_id uuid,
  requested_by uuid not null references auth.users(id) on delete restrict,
  request_transaction_id bigint not null,
  requested_at timestamptz not null default pg_catalog.now(),
  posted_at timestamptz,
  unique(company_id,run_id),
  unique(company_id,reversal_journal_entry_id),
  foreign key (company_id,run_id)
    references public.fixed_asset_depreciation_runs(company_id,id) on delete restrict,
  foreign key (company_id,original_journal_entry_id)
    references public.journal_entries(company_id,id) on delete restrict,
  foreign key (company_id,reversal_journal_entry_id)
    references public.journal_entries(company_id,id) on delete restrict
);

revoke all on private.fixed_asset_depreciation_reversal_requests from public,anon,authenticated;

alter table public.fixed_asset_depreciation_runs
  add column reversed_at timestamptz,
  add column reversed_by uuid references auth.users(id) on delete restrict,
  add column reversal_journal_entry_id uuid,
  add constraint fixed_asset_runs_reversal_journal_fk
    foreign key(company_id,reversal_journal_entry_id)
    references public.journal_entries(company_id,id) on delete restrict,
  add constraint fixed_asset_runs_reversal_journal_unique
    unique(company_id,reversal_journal_entry_id),
  add constraint fixed_asset_runs_reversal_fields_check check (
    (reversed_at is null and reversed_by is null and reversal_journal_entry_id is null)
    or (status='posted' and reversed_at is not null and reversed_by is not null and reversal_journal_entry_id is not null)
  );

-- Extend the fail-closed generic reversal guard with a transaction-scoped,
-- private authorization created only by the module-specific RPC. Also protect
-- the module reversal journal itself from generic reversal.
create or replace function private.prevent_generic_reversal_of_subledger_journal()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_linked boolean := false;
  v_inventory_table oid;
begin
  if new.reversal_of_entry_id is null then
    return new;
  end if;

  select
    exists (
      select 1 from public.commercial_invoices i
      where i.company_id = new.company_id
        and i.journal_entry_id = new.reversal_of_entry_id
    )
    or exists (
      select 1 from public.commercial_payments p
      where p.company_id = new.company_id
        and p.journal_entry_id = new.reversal_of_entry_id
    )
    or exists (
      select 1 from public.commercial_credit_debit_notes n
      where n.company_id = new.company_id
        and n.journal_entry_id = new.reversal_of_entry_id
    )
    or exists (
      select 1 from public.fixed_asset_depreciation_runs r
      where r.company_id = new.company_id
        and r.journal_entry_id = new.reversal_of_entry_id
        and not exists (
          select 1
          from private.fixed_asset_depreciation_reversal_requests req
          where req.company_id = r.company_id
            and req.original_journal_entry_id = r.journal_entry_id
            and req.request_transaction_id = pg_catalog.txid_current()
            and req.reversal_journal_entry_id is null
        )
    )
    or exists (
      select 1
      from private.fixed_asset_depreciation_reversal_requests req
      where req.company_id = new.company_id
        and req.reversal_journal_entry_id = new.reversal_of_entry_id
    )
    or exists (
      select 1
      from public.bank_reconciliation_matches m
      join public.journal_entry_lines jl
        on jl.id = m.journal_entry_line_id
       and jl.company_id = m.company_id
      where m.company_id = new.company_id
        and m.voided_at is null
        and jl.journal_entry_id = new.reversal_of_entry_id
    )
  into v_linked;

  v_inventory_table := pg_catalog.to_regclass('public.inventory_adjustments');
  if not v_linked
     and v_inventory_table is not null
     and exists (
       select 1
       from pg_catalog.pg_attribute a
       where a.attrelid = v_inventory_table
         and a.attname = 'journal_entry_id'
         and a.attnum > 0
         and not a.attisdropped
     )
  then
    execute
      'select exists (
         select 1
         from public.inventory_adjustments a
         where a.company_id = $1
           and a.journal_entry_id = $2
       )'
      into v_linked
      using new.company_id, new.reversal_of_entry_id;
  end if;

  if v_linked then
    raise exception using
      errcode = '55000',
      message = 'Journal entry is linked to an operational subledger; use a module-specific reversal workflow';
  end if;

  return new;
end;
$function$;

revoke all on function private.prevent_generic_reversal_of_subledger_journal() from public,anon,authenticated;

create or replace function private.create_fixed_asset_depreciation_reversal(
  p_company_id uuid,
  p_run_id uuid,
  p_period_id uuid,
  p_reversal_date date,
  p_description text default null
)
returns table(
  run_id uuid,
  status text,
  reversal_journal_entry_id uuid,
  journal_status text,
  line_count integer,
  total_debit numeric,
  total_credit numeric
)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_run record;
  v_reversal_id uuid;
  v_line_count integer;
  v_total_debit numeric;
  v_total_credit numeric;
begin
  if v_actor is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;

  select r.organization_id,r.period_id,r.depreciation_date,r.status,
         r.journal_entry_id,r.reversed_at
    into v_run
    from public.fixed_asset_depreciation_runs r
    where r.id=p_run_id and r.company_id=p_company_id
    for update;

  if not found then
    raise exception using errcode='P0002',message='Depreciation run not found';
  end if;
  if not exists (
    select 1 from public.organization_members m
    where m.organization_id=v_run.organization_id
      and m.user_id=v_actor and m.role in ('owner','admin','accountant')
  ) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;
  if v_run.status<>'posted' or v_run.journal_entry_id is null then
    raise exception using errcode='22023',message='Only posted depreciation runs with a linked journal can be reversed';
  end if;
  if v_run.reversed_at is not null or exists (
    select 1 from private.fixed_asset_depreciation_reversal_requests req
    where req.company_id=p_company_id and req.run_id=p_run_id
  ) then
    raise exception using errcode='23505',message='Depreciation run already has a reversal request';
  end if;
  if not exists (
    select 1 from public.journal_entries je
    where je.id=v_run.journal_entry_id and je.company_id=p_company_id
      and je.status='posted' and je.reversal_of_entry_id is null
  ) then
    raise exception using errcode='22023',message='Linked depreciation journal is not an original posted entry';
  end if;

  perform 1 from public.companies c
    where c.id=p_company_id and c.organization_id=v_run.organization_id
    for update;

  if p_reversal_date<v_run.depreciation_date then
    raise exception using errcode='22023',message='Reversal date cannot be earlier than the depreciation run';
  end if;

  if not exists (
    select 1 from public.accounting_periods ap
    where ap.id=p_period_id and ap.company_id=p_company_id
      and ap.organization_id=v_run.organization_id
      and ap.status='open' and p_reversal_date between ap.starts_on and ap.ends_on
  ) then
    raise exception using errcode='22023',message='Reversal date must be inside an open accounting period';
  end if;

  if not exists (
    select 1 from public.fixed_asset_depreciation_run_lines l
    where l.company_id=p_company_id and l.run_id=p_run_id
  ) then
    raise exception using errcode='22023',message='Depreciation run has no asset lines to reverse';
  end if;

  -- Reverse in strict per-asset chronological order. A prior run cannot be
  -- undone while any later posted run still depends on its closing balance.
  if exists (
    select 1
    from public.fixed_asset_depreciation_run_lines target_line
    join public.fixed_asset_depreciation_runs later_run
      on later_run.company_id=target_line.company_id
     and later_run.status='posted'
     and later_run.reversed_at is null
     and later_run.depreciation_date>v_run.depreciation_date
    join public.fixed_asset_depreciation_run_lines later_line
      on later_line.company_id=later_run.company_id
     and later_line.run_id=later_run.id
     and later_line.asset_id=target_line.asset_id
    where target_line.company_id=p_company_id
      and target_line.run_id=p_run_id
  ) then
    raise exception using errcode='55000',message='Reverse later depreciation runs for these assets first';
  end if;

  perform 1
  from public.fixed_assets a
  join public.fixed_asset_depreciation_run_lines l
    on l.company_id=a.company_id and l.asset_id=a.id
  where l.company_id=p_company_id and l.run_id=p_run_id
  order by a.id
  for update of a;

  if exists (
    select 1
    from public.fixed_asset_depreciation_run_lines l
    join public.fixed_assets a
      on a.company_id=l.company_id and a.id=l.asset_id
    where l.company_id=p_company_id and l.run_id=p_run_id
      and a.accumulated_depreciation<>l.closing_accumulated_depreciation
  ) then
    raise exception using errcode='40001',message='Asset balances no longer match this depreciation run; reverse later activity first';
  end if;

  insert into private.fixed_asset_depreciation_reversal_requests(
    organization_id,company_id,run_id,original_journal_entry_id,
    requested_by,request_transaction_id
  ) values (
    v_run.organization_id,p_company_id,p_run_id,v_run.journal_entry_id,
    v_actor,pg_catalog.txid_current()
  );

  select r.entry_id,r.line_count,r.total_debit,r.total_credit
    into v_reversal_id,v_line_count,v_total_debit,v_total_credit
    from private.create_journal_reversal(
      p_company_id,v_run.journal_entry_id,p_period_id,p_reversal_date,
      coalesce(nullif(pg_catalog.btrim(p_description),''),
        'Fixed asset depreciation reversal - run '||p_run_id::text)
    ) r;

  update private.fixed_asset_depreciation_reversal_requests req
    set reversal_journal_entry_id=v_reversal_id
    where req.company_id=p_company_id and req.run_id=p_run_id
      and req.request_transaction_id=pg_catalog.txid_current()
      and req.reversal_journal_entry_id is null;
  if not found then
    raise exception using errcode='40001',message='Depreciation reversal request changed concurrently';
  end if;

  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values (
    v_run.organization_id,p_company_id,v_actor,
    'fixed_asset.depreciation_reversal_draft_created',
    'fixed_asset_depreciation_run',p_run_id,
    pg_catalog.jsonb_build_object(
      'original_journal_entry_id',v_run.journal_entry_id,
      'reversal_journal_entry_id',v_reversal_id,
      'line_count',v_line_count,
      'total',v_total_debit
    )
  );

  return query select p_run_id,'reversal_draft_created'::text,v_reversal_id,
    'draft'::text,v_line_count,v_total_debit,v_total_credit;
end;
$function$;

revoke all on function private.create_fixed_asset_depreciation_reversal(uuid,uuid,uuid,date,text) from public,anon,authenticated;
grant execute on function private.create_fixed_asset_depreciation_reversal(uuid,uuid,uuid,date,text) to authenticated;

create or replace function private.apply_fixed_asset_depreciation_reversal()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_request record;
  v_run record;
  v_actor uuid := auth.uid();
  v_count integer;
  v_expected integer;
begin
  if new.status<>'posted' or old.status='posted' or new.reversal_of_entry_id is null then
    return new;
  end if;

  select req.* into v_request
  from private.fixed_asset_depreciation_reversal_requests req
  where req.company_id=new.company_id
    and req.reversal_journal_entry_id=new.id
    and req.posted_at is null
  for update;

  if not found then
    return new;
  end if;
  if v_request.original_journal_entry_id is distinct from new.reversal_of_entry_id then
    raise exception using errcode='55000',message='Depreciation reversal journal does not match its authorized original';
  end if;

  select r.* into v_run
  from public.fixed_asset_depreciation_runs r
  where r.company_id=new.company_id and r.id=v_request.run_id
  for update;

  if not found or v_run.status<>'posted'
     or v_run.journal_entry_id is distinct from v_request.original_journal_entry_id
     or v_run.reversed_at is not null then
    raise exception using errcode='55000',message='Depreciation run is no longer eligible for reversal';
  end if;

  perform 1 from public.companies c
  where c.id=new.company_id and c.organization_id=v_request.organization_id
  for update;

  if exists (
    select 1
    from public.fixed_asset_depreciation_run_lines target_line
    join public.fixed_asset_depreciation_runs later_run
      on later_run.company_id=target_line.company_id
     and later_run.status='posted'
     and later_run.reversed_at is null
     and later_run.depreciation_date>v_run.depreciation_date
    join public.fixed_asset_depreciation_run_lines later_line
      on later_line.company_id=later_run.company_id
     and later_line.run_id=later_run.id
     and later_line.asset_id=target_line.asset_id
    where target_line.company_id=new.company_id
      and target_line.run_id=v_run.id
  ) then
    raise exception using errcode='55000',message='Reverse later depreciation runs for these assets first';
  end if;

  perform 1
  from public.fixed_assets a
  join public.fixed_asset_depreciation_run_lines l
    on l.company_id=a.company_id and l.asset_id=a.id
  where l.company_id=new.company_id and l.run_id=v_run.id
  order by a.id
  for update of a;

  if exists (
    select 1
    from public.fixed_asset_depreciation_run_lines l
    join public.fixed_assets a
      on a.company_id=l.company_id and a.id=l.asset_id
    where l.company_id=new.company_id and l.run_id=v_run.id
      and a.accumulated_depreciation<>l.closing_accumulated_depreciation
  ) then
    raise exception using errcode='40001',message='Asset balances changed; reverse later depreciation activity first';
  end if;

  select count(*)::integer into v_expected
  from public.fixed_asset_depreciation_run_lines l
  where l.company_id=new.company_id and l.run_id=v_run.id;

  update public.fixed_assets a
  set accumulated_depreciation=l.opening_accumulated_depreciation
  from public.fixed_asset_depreciation_run_lines l
  where l.company_id=new.company_id and l.run_id=v_run.id
    and a.company_id=l.company_id and a.id=l.asset_id
    and a.accumulated_depreciation=l.closing_accumulated_depreciation;
  get diagnostics v_count=row_count;
  if v_count<>v_expected then
    raise exception using errcode='40001',message='Not all fixed asset balances were reversed';
  end if;

  update public.fixed_asset_depreciation_runs r
  set reversed_at=pg_catalog.now(),
      reversed_by=v_actor,
      reversal_journal_entry_id=new.id
  where r.company_id=new.company_id and r.id=v_run.id
    and r.status='posted' and r.reversed_at is null;
  if not found then
    raise exception using errcode='40001',message='Depreciation run reversal state changed concurrently';
  end if;

  update private.fixed_asset_depreciation_reversal_requests req
  set posted_at=pg_catalog.now()
  where req.id=v_request.id and req.posted_at is null;

  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values (
    v_request.organization_id,new.company_id,v_actor,
    'fixed_asset.depreciation_run_reversed',
    'fixed_asset_depreciation_run',v_run.id,
    pg_catalog.jsonb_build_object(
      'original_journal_entry_id',v_request.original_journal_entry_id,
      'reversal_journal_entry_id',new.id,
      'reversed_asset_count',v_count
    )
  );

  return new;
end;
$function$;

revoke all on function private.apply_fixed_asset_depreciation_reversal() from public,anon,authenticated;

create or replace function private.prevent_posted_fixed_asset_mutation()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_status text;
  v_id uuid;
  v_company uuid;
begin
  if tg_table_name='fixed_assets' then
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
      or new.status is distinct from old.status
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

revoke all on function private.prevent_posted_fixed_asset_mutation() from public,anon,authenticated;

create trigger fixed_asset_depreciation_reversal_after_journal_post
after update of status on public.journal_entries
for each row
when (new.status='posted' and old.status is distinct from 'posted' and new.reversal_of_entry_id is not null)
execute function private.apply_fixed_asset_depreciation_reversal();

create or replace function public.create_fixed_asset_depreciation_reversal(
  p_company_id uuid,
  p_run_id uuid,
  p_period_id uuid,
  p_reversal_date date,
  p_description text default null
)
returns table(
  run_id uuid,
  status text,
  reversal_journal_entry_id uuid,
  journal_status text,
  line_count integer,
  total_debit numeric,
  total_credit numeric
)
language sql
security invoker
set search_path=''
as $function$
  select * from private.create_fixed_asset_depreciation_reversal(
    p_company_id,p_run_id,p_period_id,p_reversal_date,p_description
  );
$function$;

revoke all on function public.create_fixed_asset_depreciation_reversal(uuid,uuid,uuid,date,text) from public,anon,authenticated;
grant execute on function public.create_fixed_asset_depreciation_reversal(uuid,uuid,uuid,date,text) to authenticated;
