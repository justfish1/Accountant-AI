-- Reject NULL expiry values explicitly. In PL/pgSQL, a NULL comparison
-- yields NULL, and an IF condition evaluating to NULL does not enter the branch.
create or replace function private.log_source_document_download(
  p_document_id uuid,
  p_actor_user_id uuid,
  p_expires_in integer
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_organization_id uuid;
  v_company_id uuid;
  v_category text;
  v_status text;
  v_role text;
begin
  if p_actor_user_id is null or p_expires_in is null or p_expires_in not between 1 and 60 then
    raise exception using errcode = '22023', message = 'Invalid download request';
  end if;

  select d.organization_id, d.company_id, d.category, d.status
    into v_organization_id, v_company_id, v_category, v_status
  from public.source_documents d
  where d.id = p_document_id;

  if not found then
    raise exception using errcode = 'P0002', message = 'Source document not found';
  end if;
  if v_status not in ('uploaded', 'processing', 'processed', 'archived') then
    raise exception using errcode = '42501', message = 'Document is not available for download';
  end if;

  select m.role into v_role
  from public.organization_members m
  where m.organization_id = v_organization_id
    and m.user_id = p_actor_user_id;

  if v_role is null then
    raise exception using errcode = '42501', message = 'Organization membership required';
  end if;
  if v_category = 'payroll_support' and v_role not in ('owner', 'admin', 'accountant') then
    raise exception using errcode = '42501', message = 'Payroll document access denied';
  end if;

  insert into public.audit_events (
    organization_id, company_id, actor_user_id, event_type,
    entity_type, entity_id, details
  )
  values (
    v_organization_id, v_company_id, p_actor_user_id, 'source_document.download_url_issued',
    'source_document', p_document_id,
    pg_catalog.jsonb_build_object('expires_in_seconds', p_expires_in)
  );

  return true;
end;
$function$;

revoke all on function private.log_source_document_download(uuid, uuid, integer)
  from public, anon, authenticated, service_role;
grant execute on function private.log_source_document_download(uuid, uuid, integer)
  to service_role;
