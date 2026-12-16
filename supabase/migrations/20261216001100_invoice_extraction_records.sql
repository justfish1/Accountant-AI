-- Immutable, tenant-scoped storage for AI/OCR invoice extraction results.
-- Only the trusted service role may insert; organization members may read via RLS.

create table if not exists public.source_document_extractions (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  source_document_id uuid not null,
  attempt_number integer not null default 1 check (attempt_number > 0),
  provider_name text not null check (length(btrim(provider_name)) between 1 and 80),
  provider_model text check (provider_model is null or length(provider_model) <= 120),
  schema_version text not null default '1',
  source_sha256 text not null check (source_sha256 ~ '^[0-9a-f]{64}$'),
  confidence numeric(4,3) not null check (confidence between 0 and 1),
  extraction_payload jsonb not null
    check (jsonb_typeof(extraction_payload) = 'object')
    check (extraction_payload ->> 'status' = 'needs_review')
    check (
      extraction_payload ? 'confidence'
      and jsonb_typeof(extraction_payload -> 'confidence') = 'number'
      and (extraction_payload ->> 'confidence')::numeric = confidence
    )
    check (pg_column_size(extraction_payload) <= 2097152),
  created_at timestamptz not null default now(),
  unique (organization_id, company_id, source_document_id, attempt_number),
  foreign key (organization_id, company_id, source_document_id)
    references public.source_documents(organization_id, company_id, id)
    on delete restrict
);

create index if not exists source_document_extractions_document_idx
  on public.source_document_extractions(organization_id, company_id, source_document_id, created_at desc);

alter table public.source_document_extractions enable row level security;

drop policy if exists members_read_invoice_extractions on public.source_document_extractions;
create policy members_read_invoice_extractions
  on public.source_document_extractions for select to authenticated
  using (
    exists (
      select 1
      from public.organization_members m
      where m.organization_id = source_document_extractions.organization_id
        and m.user_id = (select auth.uid())
    )
  );

revoke all on table public.source_document_extractions from anon, authenticated;
grant select on table public.source_document_extractions to authenticated;
revoke all on table public.source_document_extractions from public;
grant insert, select on table public.source_document_extractions to service_role;

create or replace function private.guard_invoice_extraction_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_document_status text;
  v_document_category text;
  v_document_sha256 text;
begin
  select d.status, d.category, d.sha256
    into v_document_status, v_document_category, v_document_sha256
  from public.source_documents d
  where d.id = new.source_document_id
    and d.organization_id = new.organization_id
    and d.company_id = new.company_id
  for key share;

  if not found then
    raise exception using errcode = '23503', message = 'Source document not found';
  end if;
  if v_document_status <> 'uploaded' or v_document_category <> 'invoice' then
    raise exception using errcode = '23514', message = 'Only verified uploaded invoices may be extracted';
  end if;
  if v_document_sha256 is distinct from new.source_sha256 then
    raise exception using errcode = '23514', message = 'Extraction source digest does not match verified document';
  end if;

  return new;
end;
$function$;

revoke all on function private.guard_invoice_extraction_insert() from public, anon, authenticated, service_role;
create trigger guard_invoice_extraction_insert
  before insert on public.source_document_extractions
  for each row execute function private.guard_invoice_extraction_insert();

create or replace function private.audit_invoice_extraction_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  insert into public.audit_events (
    organization_id, company_id, actor_user_id, event_type,
    entity_type, entity_id, details
  )
  values (
    new.organization_id, new.company_id, null,
    'source_document.invoice_extraction_created',
    'source_document', new.source_document_id,
    pg_catalog.jsonb_build_object(
      'extraction_id', new.id,
      'attempt_number', new.attempt_number,
      'provider_name', new.provider_name,
      'schema_version', new.schema_version,
      'confidence', new.confidence
    )
  );
  return new;
end;
$function$;

revoke all on function private.audit_invoice_extraction_insert() from public, anon, authenticated, service_role;
create trigger audit_invoice_extraction_insert
  after insert on public.source_document_extractions
  for each row execute function private.audit_invoice_extraction_insert();

-- Extraction rows are evidence records: correction means a new attempt, never
-- mutating or deleting the prior provider output.

 
-- Even the privileged extraction worker must append a new attempt rather
-- than rewriting or deleting evidence from a previous provider response.
create or replace function private.reject_invoice_extraction_mutation()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  raise exception using
    errcode = '42501',
    message = 'Invoice extraction evidence is immutable';
end;
$function$;

revoke all on function private.reject_invoice_extraction_mutation() from public, anon, authenticated, service_role;
create trigger reject_invoice_extraction_mutation
  before update or delete on public.source_document_extractions
  for each row execute function private.reject_invoice_extraction_mutation();

 
-- Allocate attempts under a per-document transaction lock so simultaneous
-- workers cannot race on the unique attempt-number constraint.
create or replace function public.save_invoice_extraction_attempt(
  p_organization_id uuid,
  p_company_id uuid,
  p_source_document_id uuid,
  p_provider_name text,
  p_provider_model text,
  p_schema_version text,
  p_source_sha256 text,
  p_confidence numeric,
  p_extraction_payload jsonb
)
returns setof public.source_document_extractions
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_attempt_number integer;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception using errcode = '42501', message = 'Service role is required';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(
      p_organization_id::text || ':' || p_company_id::text || ':' || p_source_document_id::text,
      0
    )
  );

  select coalesce(max(e.attempt_number), 0) + 1
    into v_attempt_number
  from public.source_document_extractions e
  where e.organization_id = p_organization_id
    and e.company_id = p_company_id
    and e.source_document_id = p_source_document_id;

  return query
    insert into public.source_document_extractions (
      organization_id, company_id, source_document_id, attempt_number,
      provider_name, provider_model, schema_version, source_sha256,
      confidence, extraction_payload
    )
    values (
      p_organization_id, p_company_id, p_source_document_id, v_attempt_number,
      p_provider_name, p_provider_model, p_schema_version, p_source_sha256,
      p_confidence, p_extraction_payload
    )
    returning *;
end;
$function$;

revoke all on function public.save_invoice_extraction_attempt(
  uuid, uuid, uuid, text, text, text, text, numeric, jsonb
) from public, anon, authenticated;
grant execute on function public.save_invoice_extraction_attempt(
  uuid, uuid, uuid, text, text, text, text, numeric, jsonb
) to service_role;
