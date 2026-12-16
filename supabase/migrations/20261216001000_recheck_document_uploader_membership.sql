-- Recheck that the original uploader still has an active accounting role
-- before finalizing a pending document, including idempotent retry requests.
create or replace function private.finalize_source_document_upload(
  p_document_id uuid,
  p_actor_user_id uuid,
  p_final_status text,
  p_sha256 text default null,
  p_reason text default null
)
returns table(document_id uuid, status text)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_organization_id uuid;
  v_company_id uuid;
  v_uploaded_by uuid;
  v_current_status text;
  v_event_type text;
begin
  if p_final_status is null or p_final_status not in ('uploaded', 'rejected', 'quarantined') then
    raise exception using errcode = '22023', message = 'Unsupported document final status';
  end if;
  if p_final_status = 'uploaded' and (p_sha256 is null or p_sha256 !~ '^[0-9a-f]{64}$') then
    raise exception using errcode = '22023', message = 'A valid SHA-256 digest is required';
  end if;

  select d.organization_id, d.company_id, d.uploaded_by, d.status
    into v_organization_id, v_company_id, v_uploaded_by, v_current_status
  from public.source_documents d
  where d.id = p_document_id
  for update;

  if not found then
    raise exception using errcode = 'P0002', message = 'Source document not found';
  end if;
  if v_uploaded_by is distinct from p_actor_user_id then
    raise exception using errcode = '42501', message = 'Document uploader mismatch';
  end if;

  if not exists (
    select 1
    from public.organization_members m
    where m.organization_id = v_organization_id
      and m.user_id = p_actor_user_id
      and m.role in ('owner', 'admin', 'accountant')
  ) then
    raise exception using errcode = '42501', message = 'Current accounting membership required';
  end if;

  if v_current_status <> 'pending_upload' then
    return query select p_document_id, v_current_status;
    return;
  end if;

  update public.source_documents d
  set status = p_final_status,
      uploaded_at = case when p_final_status = 'uploaded' then pg_catalog.now() else null end,
      verified_at = pg_catalog.now(),
      sha256 = case when p_final_status = 'uploaded' then p_sha256 else null end
  where d.id = p_document_id;

  v_event_type := case
    when p_final_status = 'uploaded' then 'source_document.upload_verified'
    when p_final_status = 'rejected' then 'source_document.upload_rejected'
    else 'source_document.quarantined'
  end;

  insert into public.audit_events (
    organization_id, company_id, actor_user_id, event_type,
    entity_type, entity_id, details
  )
  values (
    v_organization_id, v_company_id, p_actor_user_id, v_event_type,
    'source_document', p_document_id,
    pg_catalog.jsonb_build_object('status', p_final_status, 'reason', p_reason, 'sha256', p_sha256)
  );

  return query select p_document_id, p_final_status;
end;
$function$;

