-- Secure document metadata, private Storage, and verified-upload lifecycle.
-- The authenticated browser uploads to a reserved private path; a trusted Edge
-- Function verifies the object and finalizes status through a restricted RPC.

create table if not exists public.source_documents (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  uploaded_by uuid not null references auth.users(id) on delete restrict,
  original_filename text not null
    check (length(btrim(original_filename)) between 1 and 255),
  declared_media_type text not null
    check (declared_media_type in ('application/pdf', 'image/jpeg', 'image/png')),
  byte_size bigint not null
    check (byte_size between 1 and 15728640),
  category text not null default 'other'
    check (category in ('invoice', 'receipt', 'bank_statement', 'payroll_support', 'contract', 'other')),
  status text not null default 'pending_upload'
    check (status in ('pending_upload', 'uploaded', 'quarantined', 'processing', 'processed', 'rejected', 'archived')),
  storage_bucket text,
  storage_path text,
  sha256 text
    check (sha256 is null or sha256 ~ '^[0-9a-f]{64}$'),
  created_at timestamptz not null default now(),
  uploaded_at timestamptz,
  verified_at timestamptz,
  unique (organization_id, company_id, id),
  unique (storage_bucket, storage_path),
  foreign key (organization_id, company_id)
    references public.companies(organization_id, id) on delete restrict,
  check ((storage_bucket is null) = (storage_path is null)),
  check (
    (declared_media_type = 'application/pdf' and right(lower(original_filename), 4) = '.pdf')
    or (declared_media_type = 'image/jpeg' and (right(lower(original_filename), 4) = '.jpg' or right(lower(original_filename), 5) = '.jpeg'))
    or (declared_media_type = 'image/png' and right(lower(original_filename), 4) = '.png')
  ),
  check (position('/' in original_filename) = 0 and position(chr(92) in original_filename) = 0),
  check (original_filename !~ '[[:cntrl:]]')
);

create index if not exists source_documents_company_created_idx
  on public.source_documents(organization_id, company_id, created_at desc);
create index if not exists source_documents_uploader_idx
  on public.source_documents(uploaded_by, created_at desc);

alter table public.source_documents enable row level security;

drop policy if exists members_read_their_source_documents on public.source_documents;
create policy members_read_their_source_documents
  on public.source_documents for select to authenticated
  using (
    exists (
      select 1
      from public.organization_members m
      where m.organization_id = source_documents.organization_id
        and m.user_id = (select auth.uid())
        and (
          source_documents.category <> 'payroll_support'
          or m.role in ('owner', 'admin', 'accountant')
        )
    )
  );

revoke all on table public.source_documents from anon, authenticated;
grant select on table public.source_documents to authenticated;



-- Private Storage bucket: only PDF/JPEG/PNG, max 15 MiB per object.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'accounting-documents',
  'accounting-documents',
  false,
  15728640,
  array['application/pdf', 'image/jpeg', 'image/png']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

-- Users may upload only to the exact path reserved by their own pending
-- metadata record. No upsert/update/delete policy is intentionally provided.
drop policy if exists accountant_documents_upload_reserved_path on storage.objects;
create policy accountant_documents_upload_reserved_path
on storage.objects for insert to authenticated
with check (
  bucket_id = 'accounting-documents'
  and exists (
    select 1
    from public.source_documents d
    join public.organization_members m
      on m.organization_id = d.organization_id
     and m.user_id = (select auth.uid())
    where d.storage_bucket = bucket_id
      and d.storage_path = name
      and d.status = 'pending_upload'
      and d.uploaded_by = (select auth.uid())
      and m.role in ('owner', 'admin', 'accountant')
  )
);

-- Reads require membership in the owning organization. Payroll-support
-- documents remain restricted to owner/admin/accountant.
drop policy if exists accountant_documents_read_member_path on storage.objects;
create policy accountant_documents_read_member_path
on storage.objects for select to authenticated
using (
  bucket_id = 'accounting-documents'
  and exists (
    select 1
    from public.source_documents d
    join public.organization_members m
      on m.organization_id = d.organization_id
     and m.user_id = (select auth.uid())
    where d.storage_bucket = bucket_id
      and d.storage_path = name
      and d.status in ('uploaded', 'processing', 'processed', 'archived')
      and (
        d.category <> 'payroll_support'
        or m.role in ('owner', 'admin', 'accountant')
      )
  )
);

-- Preserve source evidence and prevent cross-company/cross-tenant document links.
do $block$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'journal_entries_source_document_tenant_fk'
      and conrelid = 'public.journal_entries'::regclass
  ) then
    alter table public.journal_entries
      add constraint journal_entries_source_document_tenant_fk
      foreign key (organization_id, company_id, source_document_id)
      references public.source_documents(organization_id, company_id, id)
      on delete restrict;
  end if;
end;
$block$;

create or replace function private.create_source_document(
  p_company_id uuid,
  p_original_filename text,
  p_declared_media_type text,
  p_byte_size bigint,
  p_category text default 'other'
)
returns table (
  id uuid,
  organization_id uuid,
  company_id uuid,
  original_filename text,
  declared_media_type text,
  byte_size bigint,
  category text,
  status text,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_organization_id uuid;
  v_actor_role text;
  v_filename text := btrim(p_original_filename);
  v_document_id uuid;
  v_storage_path text;
begin
  if v_actor is null then
    raise exception using errcode = '42501', message = 'Authentication required';
  end if;

  select c.organization_id into v_organization_id
  from public.companies c
  where c.id = p_company_id;

  if v_organization_id is null then
    raise exception using errcode = 'P0002', message = 'Company not found';
  end if;

  select m.role into v_actor_role
  from public.organization_members m
  where m.organization_id = v_organization_id
    and m.user_id = v_actor
  for key share;

  if v_actor_role is null or v_actor_role not in ('owner', 'admin', 'accountant') then
    raise exception using errcode = '42501', message = 'Document upload permission required';
  end if;

  if v_filename is null or length(v_filename) not between 1 and 255
     or position('/' in v_filename) > 0
     or position(chr(92) in v_filename) > 0
     or v_filename ~ '[[:cntrl:]]' then
    raise exception using errcode = '22023', message = 'Invalid document filename';
  end if;

  if p_declared_media_type is null or p_declared_media_type not in ('application/pdf', 'image/jpeg', 'image/png') then
    raise exception using errcode = '22023', message = 'Unsupported document media type';
  end if;

  if p_byte_size is null or p_byte_size not between 1 and 15728640 then
    raise exception using errcode = '22023', message = 'Document size is outside the allowed limit';
  end if;

  if p_category is null or p_category not in ('invoice', 'receipt', 'bank_statement', 'payroll_support', 'contract', 'other') then
    raise exception using errcode = '22023', message = 'Unsupported document category';
  end if;

  if not (
    (p_declared_media_type = 'application/pdf' and right(lower(v_filename), 4) = '.pdf')
    or (p_declared_media_type = 'image/jpeg' and (right(lower(v_filename), 4) = '.jpg' or right(lower(v_filename), 5) = '.jpeg'))
    or (p_declared_media_type = 'image/png' and right(lower(v_filename), 4) = '.png')
  ) then
    raise exception using errcode = '22023', message = 'Filename extension does not match declared media type';
  end if;

  v_document_id := gen_random_uuid();
  v_storage_path := v_organization_id::text || '/' || p_company_id::text
    || '/' || v_document_id::text || '/original';

  insert into public.source_documents (
    id, organization_id, company_id, uploaded_by, original_filename,
    declared_media_type, byte_size, category, status, storage_bucket, storage_path
  )
  values (
    v_document_id, v_organization_id, p_company_id, v_actor, v_filename,
    p_declared_media_type, p_byte_size, p_category, 'pending_upload',
    'accounting-documents', v_storage_path
  );

  insert into public.audit_events (
    organization_id, company_id, actor_user_id, event_type,
    entity_type, entity_id, details
  )
  values (
    v_organization_id, p_company_id, v_actor, 'source_document.metadata_created',
    'source_document', v_document_id,
    pg_catalog.jsonb_build_object(
      'category', p_category,
      'declared_media_type', p_declared_media_type,
      'byte_size', p_byte_size
    )
  );

  return query
    select d.id, d.organization_id, d.company_id, d.original_filename,
           d.declared_media_type, d.byte_size, d.category, d.status, d.created_at
    from public.source_documents d
    where d.id = v_document_id;
end;
$function$;

revoke all on function private.create_source_document(uuid, text, text, bigint, text)
  from public, anon, authenticated;
grant execute on function private.create_source_document(uuid, text, text, bigint, text)
  to authenticated;

create or replace function public.create_source_document(
  p_company_id uuid,
  p_original_filename text,
  p_declared_media_type text,
  p_byte_size bigint,
  p_category text default 'other'
)
returns table (
  id uuid,
  organization_id uuid,
  company_id uuid,
  original_filename text,
  declared_media_type text,
  byte_size bigint,
  category text,
  status text,
  created_at timestamptz
)
language sql
security invoker
set search_path = ''
as $function$
  select * from private.create_source_document(
    p_company_id, p_original_filename, p_declared_media_type, p_byte_size, p_category
  );
$function$;

revoke all on function public.create_source_document(uuid, text, text, bigint, text)
  from public, anon, authenticated;
grant execute on function public.create_source_document(uuid, text, text, bigint, text)
  to authenticated;


-- Only the trusted verification Edge Function may finalize an upload. The
-- private implementation updates the document and audit event atomically.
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

revoke all on function private.finalize_source_document_upload(uuid, uuid, text, text, text)
  from public, anon, authenticated, service_role;
grant usage on schema private to service_role;
grant execute on function private.finalize_source_document_upload(uuid, uuid, text, text, text)
  to service_role;

create or replace function public.finalize_source_document_upload(
  p_document_id uuid,
  p_actor_user_id uuid,
  p_final_status text,
  p_sha256 text default null,
  p_reason text default null
)
returns table(document_id uuid, status text)
language sql
security invoker
set search_path = ''
as $function$
  select * from private.finalize_source_document_upload(
    p_document_id, p_actor_user_id, p_final_status, p_sha256, p_reason
  );
$function$;

revoke all on function public.finalize_source_document_upload(uuid, uuid, text, text, text)
  from public, anon, authenticated;
grant execute on function public.finalize_source_document_upload(uuid, uuid, text, text, text)
  to service_role;


-- Signed document downloads are issued only by a trusted Edge Function.
-- The audit event records URL issuance; the URL itself is short-lived.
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
  if p_actor_user_id is null or p_expires_in not between 1 and 60 then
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

create or replace function public.log_source_document_download(
  p_document_id uuid,
  p_actor_user_id uuid,
  p_expires_in integer
)
returns boolean
language sql
security invoker
set search_path = ''
as $function$
  select private.log_source_document_download(p_document_id, p_actor_user_id, p_expires_in);
$function$;

revoke all on function public.log_source_document_download(uuid, uuid, integer)
  from public, anon, authenticated;
grant execute on function public.log_source_document_download(uuid, uuid, integer)
  to service_role;

create index if not exists journal_entries_source_document_tenant_fk_idx
on public.journal_entries (organization_id, company_id, source_document_id);
