-- Preserve draft history while allowing authorized cancellation before approval.
-- Approved invoices and invoices with linked journals cannot be voided; use reviewed reversal workflows after posting.
alter table public.commercial_invoices
  add column if not exists voided_by uuid references auth.users(id) on delete set null,
  add column if not exists voided_at timestamptz,
  add column if not exists void_reason text;

alter table public.commercial_invoices
  drop constraint if exists commercial_invoices_status_check,
  add constraint commercial_invoices_status_check
    check (status in ('draft','approved','journal_draft_created','voided')),
  drop constraint if exists commercial_invoices_approval_state_check,
  add constraint commercial_invoices_approval_state_check check (
    (status='draft' and approved_by is null and approved_at is null and journal_entry_id is null
      and voided_at is null and voided_by is null and void_reason is null)
    or (status='approved' and approved_by is not null and approved_at is not null and journal_entry_id is null
      and voided_at is null and voided_by is null and void_reason is null)
    or (status='journal_draft_created' and approved_by is not null and approved_at is not null and journal_entry_id is not null
      and voided_at is null and voided_by is null and void_reason is null)
    or (status='voided' and approved_by is null and approved_at is null and journal_entry_id is null
      and voided_at is not null and length(btrim(void_reason)) between 5 and 500)
  );

create or replace function private.void_commercial_invoice_draft(
  p_company_id uuid,p_invoice_id uuid,p_reason text
)
returns table(invoice_id uuid,status text,voided_by uuid,voided_at timestamptz,void_reason text)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_status text;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  if p_reason is null or length(btrim(p_reason)) not between 5 and 500 then
    raise exception using errcode='22023',message='Void reason must contain between 5 and 500 characters';
  end if;
  select i.organization_id,i.status into v_org,v_status
    from public.commercial_invoices i
    where i.id=p_invoice_id and i.company_id=p_company_id
    for update;
  if v_org is null then raise exception using errcode='P0002',message='Commercial invoice not found'; end if;
  if not exists(select 1 from public.organization_members m
    where m.organization_id=v_org and m.user_id=v_actor
      and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting member access required';
  end if;
  if v_status<>'draft' then
    raise exception using errcode='22023',message='Only unapproved draft invoices can be voided';
  end if;
  update public.commercial_invoices i set
    status='voided',voided_by=v_actor,voided_at=pg_catalog.now(),void_reason=pg_catalog.btrim(p_reason)
    where i.id=p_invoice_id and i.company_id=p_company_id and i.status='draft';
  if not found then raise exception using errcode='40001',message='Invoice state changed before voiding'; end if;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
    values(v_org,p_company_id,v_actor,'commercial_invoice.voided','commercial_invoice',p_invoice_id,
      pg_catalog.jsonb_build_object('reason',pg_catalog.btrim(p_reason)));
  return query select i.id,i.status,i.voided_by,i.voided_at,i.void_reason
    from public.commercial_invoices i where i.id=p_invoice_id;
end;
$function$;

revoke all on function private.void_commercial_invoice_draft(uuid,uuid,text) from public,anon,authenticated;
grant execute on function private.void_commercial_invoice_draft(uuid,uuid,text) to authenticated;

create or replace function public.void_commercial_invoice_draft(
  p_company_id uuid,p_invoice_id uuid,p_reason text
)
returns table(invoice_id uuid,status text,voided_by uuid,voided_at timestamptz,void_reason text)
language sql security invoker set search_path=''
as $function$ select * from private.void_commercial_invoice_draft(p_company_id,p_invoice_id,p_reason); $function$;
revoke all on function public.void_commercial_invoice_draft(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.void_commercial_invoice_draft(uuid,uuid,text) to authenticated;
