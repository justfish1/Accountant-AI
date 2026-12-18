-- Allow authorized cancellation of unposted module-specific reversal drafts.
-- The audit event preserves the cancellation record; deleting the draft journal
-- and its private request releases the source document for a later retry.

create or replace function private.cancel_fixed_asset_depreciation_reversal(
  p_company_id uuid,p_run_id uuid
)
returns table(run_id uuid,status text,cancelled_journal_entry_id uuid)
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_request record;
  v_journal_status text;
  v_reversal_of_entry_id uuid;
  v_run record;
begin
  if v_actor is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;

  -- Read the journal id first, then lock journal -> request -> source run,
  -- matching the posting trigger's lock order.
  select req.id,req.organization_id,req.reversal_journal_entry_id,
         req.original_journal_entry_id
    into v_request
    from private.fixed_asset_depreciation_reversal_requests req
    where req.company_id=p_company_id and req.run_id=p_run_id
      and req.posted_at is null;

  if not found or v_request.reversal_journal_entry_id is null then
    raise exception using errcode='P0002',message='Pending depreciation reversal draft not found';
  end if;

  select je.status,je.reversal_of_entry_id into v_journal_status,v_reversal_of_entry_id
  from public.journal_entries je
  where je.company_id=p_company_id and je.id=v_request.reversal_journal_entry_id
  for update;

  if not found or v_journal_status not in ('draft','approved')
     or v_reversal_of_entry_id is distinct from v_request.original_journal_entry_id then
    raise exception using errcode='55000',message='Only an unposted depreciation reversal journal can be cancelled';
  end if;

  perform 1
  from private.fixed_asset_depreciation_reversal_requests req
  where req.id=v_request.id and req.posted_at is null
  for update;
  if not found then
    raise exception using errcode='40001',message='Depreciation reversal request changed concurrently';
  end if;

  select r.organization_id,r.status,r.journal_entry_id,r.reversed_at
    into v_run
    from public.fixed_asset_depreciation_runs r
    where r.company_id=p_company_id and r.id=p_run_id
    for update;
  if not found or v_run.status<>'posted'
     or v_run.journal_entry_id is distinct from v_request.original_journal_entry_id
     or v_run.reversed_at is not null then
    raise exception using errcode='55000',message='Depreciation run is no longer eligible for draft cancellation';
  end if;

  if not exists (
    select 1 from public.organization_members m
    where m.organization_id=v_run.organization_id
      and m.user_id=v_actor and m.role in ('owner','admin','accountant')
  ) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;

  perform 1 from public.companies c
  where c.id=p_company_id and c.organization_id=v_run.organization_id
  for update;

  delete from private.fixed_asset_depreciation_reversal_requests req
  where req.id=v_request.id and req.posted_at is null;

  delete from public.journal_entry_lines jl
  where jl.company_id=p_company_id
    and jl.journal_entry_id=v_request.reversal_journal_entry_id;

  delete from public.journal_entries je
  where je.company_id=p_company_id
    and je.id=v_request.reversal_journal_entry_id
    and je.status in ('draft','approved');
  if not found then
    raise exception using errcode='40001',message='Depreciation reversal journal could not be cancelled';
  end if;

  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values (
    v_run.organization_id,p_company_id,v_actor,
    'fixed_asset.depreciation_reversal_draft_cancelled',
    'fixed_asset_depreciation_run',p_run_id,
    pg_catalog.jsonb_build_object(
      'original_journal_entry_id',v_request.original_journal_entry_id,
      'cancelled_journal_entry_id',v_request.reversal_journal_entry_id
    )
  );

  return query select p_run_id,'cancelled'::text,v_request.reversal_journal_entry_id;
end;
$function$;

revoke all on function private.cancel_fixed_asset_depreciation_reversal(uuid,uuid) from public,anon,authenticated;
grant execute on function private.cancel_fixed_asset_depreciation_reversal(uuid,uuid) to authenticated;

create or replace function public.cancel_fixed_asset_depreciation_reversal(
  p_company_id uuid,p_run_id uuid
)
returns table(run_id uuid,status text,cancelled_journal_entry_id uuid)
language sql
security invoker
set search_path=''
as $function$
  select * from private.cancel_fixed_asset_depreciation_reversal(p_company_id,p_run_id);
$function$;

revoke all on function public.cancel_fixed_asset_depreciation_reversal(uuid,uuid) from public,anon,authenticated;
grant execute on function public.cancel_fixed_asset_depreciation_reversal(uuid,uuid) to authenticated;

create or replace function private.cancel_commercial_payment_reversal(
  p_company_id uuid,p_payment_id uuid
)
returns table(payment_id uuid,status text,cancelled_journal_entry_id uuid)
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_request record;
  v_journal_status text;
  v_reversal_of_entry_id uuid;
  v_payment record;
begin
  if v_actor is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;

  -- Read the journal id first, then lock journal -> request -> payment,
  -- matching the posting trigger's lock order.
  select req.id,req.organization_id,req.reversal_journal_entry_id,
         req.original_journal_entry_id
    into v_request
    from private.commercial_payment_reversal_requests req
    where req.company_id=p_company_id and req.payment_id=p_payment_id
      and req.posted_at is null;

  if not found or v_request.reversal_journal_entry_id is null then
    raise exception using errcode='P0002',message='Pending payment reversal draft not found';
  end if;

  select je.status,je.reversal_of_entry_id into v_journal_status,v_reversal_of_entry_id
  from public.journal_entries je
  where je.company_id=p_company_id and je.id=v_request.reversal_journal_entry_id
  for update;

  if not found or v_journal_status not in ('draft','approved')
     or v_reversal_of_entry_id is distinct from v_request.original_journal_entry_id then
    raise exception using errcode='55000',message='Only an unposted payment reversal journal can be cancelled';
  end if;

  perform 1
  from private.commercial_payment_reversal_requests req
  where req.id=v_request.id and req.posted_at is null
  for update;
  if not found then
    raise exception using errcode='40001',message='Payment reversal request changed concurrently';
  end if;

  select p.organization_id,p.status,p.journal_entry_id,p.reversed_at
    into v_payment
    from public.commercial_payments p
    where p.company_id=p_company_id and p.id=p_payment_id
    for update;
  if not found or v_payment.status<>'journal_draft_created'
     or v_payment.journal_entry_id is distinct from v_request.original_journal_entry_id
     or v_payment.reversed_at is not null then
    raise exception using errcode='55000',message='Commercial payment is no longer eligible for draft cancellation';
  end if;

  if not exists (
    select 1 from public.organization_members m
    where m.organization_id=v_payment.organization_id
      and m.user_id=v_actor and m.role in ('owner','admin','accountant')
  ) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;

  perform 1 from public.companies c
  where c.id=p_company_id and c.organization_id=v_payment.organization_id
  for update;

  delete from private.commercial_payment_reversal_requests req
  where req.id=v_request.id and req.posted_at is null;

  delete from public.journal_entry_lines jl
  where jl.company_id=p_company_id
    and jl.journal_entry_id=v_request.reversal_journal_entry_id;

  delete from public.journal_entries je
  where je.company_id=p_company_id
    and je.id=v_request.reversal_journal_entry_id
    and je.status in ('draft','approved');
  if not found then
    raise exception using errcode='40001',message='Payment reversal journal could not be cancelled';
  end if;

  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values (
    v_payment.organization_id,p_company_id,v_actor,
    'commercial_payment.reversal_draft_cancelled',
    'commercial_payment',p_payment_id,
    pg_catalog.jsonb_build_object(
      'original_journal_entry_id',v_request.original_journal_entry_id,
      'cancelled_journal_entry_id',v_request.reversal_journal_entry_id
    )
  );

  return query select p_payment_id,'cancelled'::text,v_request.reversal_journal_entry_id;
end;
$function$;

revoke all on function private.cancel_commercial_payment_reversal(uuid,uuid) from public,anon,authenticated;
grant execute on function private.cancel_commercial_payment_reversal(uuid,uuid) to authenticated;

create or replace function public.cancel_commercial_payment_reversal(
  p_company_id uuid,p_payment_id uuid
)
returns table(payment_id uuid,status text,cancelled_journal_entry_id uuid)
language sql
security invoker
set search_path=''
as $function$
  select * from private.cancel_commercial_payment_reversal(p_company_id,p_payment_id);
$function$;

revoke all on function public.cancel_commercial_payment_reversal(uuid,uuid) from public,anon,authenticated;
grant execute on function public.cancel_commercial_payment_reversal(uuid,uuid) to authenticated;
