-- Audited cancellation for an unposted commercial-invoice reversal.
-- Lock order is journal -> request -> invoice, matching the posting trigger:
-- whichever transaction wins the journal lock determines whether the draft
-- can be cancelled or must finish posting.

create or replace function private.cancel_commercial_invoice_reversal(
  p_company_id uuid,
  p_invoice_id uuid
)
returns table(invoice_id uuid,status text,cancelled_journal_entry_id uuid)
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_request record;
  v_journal_status text;
  v_reversal_of_entry_id uuid;
  v_invoice record;
begin
  if v_actor is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;

  -- Read without locking first so the journal row is always the first lock.
  select req.id,req.organization_id,req.reversal_journal_entry_id,
         req.original_journal_entry_id
    into v_request
    from private.commercial_invoice_reversal_requests req
    where req.company_id=p_company_id and req.invoice_id=p_invoice_id
      and req.posted_at is null;

  if not found or v_request.reversal_journal_entry_id is null then
    raise exception using errcode='P0002',message='Pending invoice reversal draft not found';
  end if;

  select je.status,je.reversal_of_entry_id
    into v_journal_status,v_reversal_of_entry_id
    from public.journal_entries je
    where je.company_id=p_company_id
      and je.id=v_request.reversal_journal_entry_id
    for update;

  if not found
     or v_journal_status not in ('draft','approved')
     or v_reversal_of_entry_id is distinct from v_request.original_journal_entry_id then
    raise exception using errcode='55000',message='Only an unposted invoice reversal journal can be cancelled';
  end if;

  perform 1
    from private.commercial_invoice_reversal_requests req
    where req.id=v_request.id and req.posted_at is null
    for update;
  if not found then
    raise exception using errcode='40001',message='Invoice reversal request changed concurrently';
  end if;

  select i.organization_id,i.status,i.journal_entry_id,i.reversed_at,i.reversal_journal_entry_id
    into v_invoice
    from public.commercial_invoices i
    where i.company_id=p_company_id and i.id=p_invoice_id
    for update;

  if not found
     or v_invoice.status<>'journal_draft_created'
     or v_invoice.journal_entry_id is distinct from v_request.original_journal_entry_id
     or v_invoice.reversed_at is not null
     or v_invoice.reversal_journal_entry_id is not null then
    raise exception using errcode='55000',message='Commercial invoice is no longer eligible for reversal draft cancellation';
  end if;

  if not exists (
    select 1
      from public.organization_members m
      where m.organization_id=v_invoice.organization_id
        and m.user_id=v_actor
        and m.role in ('owner','admin','accountant')
  ) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;

  perform 1
    from public.companies c
    where c.id=p_company_id and c.organization_id=v_invoice.organization_id
    for update;

  -- Remove the private request before deleting its referenced journal.
  -- The source invoice and original posted journal are intentionally untouched.
  delete from private.commercial_invoice_reversal_requests req
    where req.id=v_request.id and req.posted_at is null;
  if not found then
    raise exception using errcode='40001',message='Invoice reversal request could not be cancelled';
  end if;

  delete from public.journal_entry_lines jl
    where jl.company_id=p_company_id
      and jl.journal_entry_id=v_request.reversal_journal_entry_id;

  delete from public.journal_entries je
    where je.company_id=p_company_id
      and je.id=v_request.reversal_journal_entry_id
      and je.status in ('draft','approved');
  if not found then
    raise exception using errcode='40001',message='Invoice reversal journal could not be cancelled';
  end if;

  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values (
    v_invoice.organization_id,p_company_id,v_actor,
    'commercial_invoice.reversal_draft_cancelled',
    'commercial_invoice',p_invoice_id,
    pg_catalog.jsonb_build_object(
      'original_journal_entry_id',v_request.original_journal_entry_id,
      'cancelled_journal_entry_id',v_request.reversal_journal_entry_id
    )
  );

  return query select p_invoice_id,'cancelled'::text,v_request.reversal_journal_entry_id;
end;
$function$;

revoke all on function private.cancel_commercial_invoice_reversal(uuid,uuid) from public,anon,authenticated;
grant execute on function private.cancel_commercial_invoice_reversal(uuid,uuid) to authenticated;

create or replace function public.cancel_commercial_invoice_reversal(
  p_company_id uuid,
  p_invoice_id uuid
)
returns table(invoice_id uuid,status text,cancelled_journal_entry_id uuid)
language sql
security invoker
set search_path=''
as $function$
  select * from private.cancel_commercial_invoice_reversal(p_company_id,p_invoice_id);
$function$;

revoke all on function public.cancel_commercial_invoice_reversal(uuid,uuid) from public,anon,authenticated;
grant execute on function public.cancel_commercial_invoice_reversal(uuid,uuid) to authenticated;
