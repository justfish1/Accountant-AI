-- Expose pending module-specific payment reversal drafts without granting
-- authenticated users direct access to the private request table.
create or replace function private.list_commercial_payment_reversal_requests(
  p_company_id uuid
)
returns table(
  payment_id uuid,
  reversal_journal_entry_id uuid,
  requested_at timestamptz,
  journal_status text
)
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_organization_id uuid;
begin
  if v_actor is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;

  select c.organization_id into v_organization_id
  from public.companies c where c.id=p_company_id;
  if not found then
    raise exception using errcode='P0002',message='Company not found';
  end if;

  if not exists (
    select 1 from public.organization_members m
    where m.organization_id=v_organization_id
      and m.user_id=v_actor and m.role in ('owner','admin','accountant')
  ) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;

  return query
  select req.payment_id,req.reversal_journal_entry_id,req.requested_at,je.status
  from private.commercial_payment_reversal_requests req
  join public.journal_entries je
    on je.company_id=req.company_id and je.id=req.reversal_journal_entry_id
  where req.company_id=p_company_id and req.posted_at is null
  order by req.requested_at,req.payment_id;
end;
$function$;

revoke all on function private.list_commercial_payment_reversal_requests(uuid) from public,anon,authenticated;
grant execute on function private.list_commercial_payment_reversal_requests(uuid) to authenticated;

create or replace function public.list_commercial_payment_reversal_requests(
  p_company_id uuid
)
returns table(
  payment_id uuid,
  reversal_journal_entry_id uuid,
  requested_at timestamptz,
  journal_status text
)
language sql
security invoker
set search_path=''
as $function$
  select * from private.list_commercial_payment_reversal_requests(p_company_id);
$function$;

revoke all on function public.list_commercial_payment_reversal_requests(uuid) from public,anon,authenticated;
grant execute on function public.list_commercial_payment_reversal_requests(uuid) to authenticated;
