-- Audited cancellation for an unposted commercial credit/debit note reversal.
-- The lock order matches the posting trigger: journal -> request -> invoice -> note.

create or replace function private.cancel_commercial_credit_debit_note_reversal(
  p_company_id uuid,
  p_note_id uuid
)
returns table(note_id uuid,status text,cancelled_journal_entry_id uuid)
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
  v_note record;
begin
  if v_actor is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;

  -- Read request metadata without locking; acquire the journal lock first.
  select req.id,req.organization_id,req.source_invoice_id,
         req.reversal_journal_entry_id,req.original_journal_entry_id
    into v_request
    from private.commercial_credit_debit_note_reversal_requests req
    where req.company_id=p_company_id and req.note_id=p_note_id
      and req.posted_at is null;

  if not found or v_request.reversal_journal_entry_id is null then
    raise exception using errcode='P0002',message='Pending credit/debit note reversal draft not found';
  end if;

  select je.status,je.reversal_of_entry_id
    into v_journal_status,v_reversal_of_entry_id
    from public.journal_entries je
    where je.company_id=p_company_id and je.id=v_request.reversal_journal_entry_id
    for update;

  if not found
     or v_journal_status not in ('draft','approved')
     or v_reversal_of_entry_id is distinct from v_request.original_journal_entry_id then
    raise exception using errcode='55000',message='Only an unposted credit/debit note reversal journal can be cancelled';
  end if;

  perform 1
    from private.commercial_credit_debit_note_reversal_requests req
    where req.id=v_request.id and req.posted_at is null
    for update;
  if not found then
    raise exception using errcode='40001',message='Credit/debit note reversal request changed concurrently';
  end if;

  select i.organization_id,i.status
    into v_invoice
    from public.commercial_invoices i
    where i.company_id=p_company_id and i.id=v_request.source_invoice_id
    for update;
  if not found or v_invoice.status<>'journal_draft_created' then
    raise exception using errcode='55000',message='Source invoice is no longer eligible for note reversal draft cancellation';
  end if;

  select n.organization_id,n.source_invoice_id,n.status,n.journal_entry_id,
         n.reversed_at,n.reversal_journal_entry_id
    into v_note
    from public.commercial_credit_debit_notes n
    where n.company_id=p_company_id and n.id=p_note_id
    for update;
  if not found
     or v_note.status<>'journal_draft_created'
     or v_note.source_invoice_id is distinct from v_request.source_invoice_id
     or v_note.journal_entry_id is distinct from v_request.original_journal_entry_id
     or v_note.reversed_at is not null
     or v_note.reversal_journal_entry_id is not null then
    raise exception using errcode='55000',message='Credit/debit note is no longer eligible for reversal draft cancellation';
  end if;

  if not exists (
    select 1 from public.organization_members m
    where m.organization_id=v_note.organization_id
      and m.user_id=v_actor and m.role in ('owner','admin','accountant')
  ) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;

  perform 1
    from public.companies c
    where c.id=p_company_id and c.organization_id=v_note.organization_id
    for update;

  delete from private.commercial_credit_debit_note_reversal_requests req
    where req.id=v_request.id and req.posted_at is null;
  if not found then
    raise exception using errcode='40001',message='Credit/debit note reversal request could not be cancelled';
  end if;

  delete from public.journal_entry_lines jl
    where jl.company_id=p_company_id
      and jl.journal_entry_id=v_request.reversal_journal_entry_id;

  delete from public.journal_entries je
    where je.company_id=p_company_id
      and je.id=v_request.reversal_journal_entry_id
      and je.status in ('draft','approved');
  if not found then
    raise exception using errcode='40001',message='Credit/debit note reversal journal could not be cancelled';
  end if;

  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values (
    v_note.organization_id,p_company_id,v_actor,
    'commercial_note.reversal_draft_cancelled',
    'commercial_credit_debit_note',p_note_id,
    pg_catalog.jsonb_build_object(
      'source_invoice_id',v_request.source_invoice_id,
      'original_journal_entry_id',v_request.original_journal_entry_id,
      'cancelled_journal_entry_id',v_request.reversal_journal_entry_id
    )
  );

  return query select p_note_id,'cancelled'::text,v_request.reversal_journal_entry_id;
end;
$function$;

revoke all on function private.cancel_commercial_credit_debit_note_reversal(uuid,uuid) from public,anon,authenticated;
grant execute on function private.cancel_commercial_credit_debit_note_reversal(uuid,uuid) to authenticated;

create or replace function public.cancel_commercial_credit_debit_note_reversal(
  p_company_id uuid,
  p_note_id uuid
)
returns table(note_id uuid,status text,cancelled_journal_entry_id uuid)
language sql
security invoker
set search_path=''
as $function$
  select * from private.cancel_commercial_credit_debit_note_reversal(p_company_id,p_note_id);
$function$;

revoke all on function public.cancel_commercial_credit_debit_note_reversal(uuid,uuid) from public,anon,authenticated;
grant execute on function public.cancel_commercial_credit_debit_note_reversal(uuid,uuid) to authenticated;
