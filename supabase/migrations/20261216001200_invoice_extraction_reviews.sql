-- Human review decisions are immutable evidence separate from OCR output.
create table if not exists public.source_document_extraction_reviews (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  source_document_id uuid not null,
  extraction_id uuid not null references public.source_document_extractions(id) on delete restrict,
  review_number integer not null check (review_number > 0),
  reviewer_user_id uuid not null default auth.uid() references auth.users(id) on delete restrict,
  outcome text not null check (outcome in ('accepted', 'corrected', 'rejected')),
  reviewed_payload jsonb not null
    check (jsonb_typeof(reviewed_payload) = 'object')
    check (pg_column_size(reviewed_payload) <= 2097152),
  reviewer_notes text check (reviewer_notes is null or length(reviewer_notes) <= 2000),
  created_at timestamptz not null default now(),
  unique (extraction_id, review_number),
  foreign key (organization_id, company_id, source_document_id)
    references public.source_documents(organization_id, company_id, id)
    on delete restrict
);

create index if not exists source_document_extraction_reviews_document_idx
  on public.source_document_extraction_reviews(
    organization_id, company_id, source_document_id, created_at desc
  );

alter table public.source_document_extraction_reviews enable row level security;

drop policy if exists members_read_invoice_extraction_reviews
  on public.source_document_extraction_reviews;
create policy members_read_invoice_extraction_reviews
  on public.source_document_extraction_reviews for select to authenticated
  using (
    exists (
      select 1 from public.organization_members m
      where m.organization_id = source_document_extraction_reviews.organization_id
        and m.user_id = (select auth.uid())
    )
  );

revoke all on table public.source_document_extraction_reviews from public, anon, authenticated;
grant select on table public.source_document_extraction_reviews to authenticated, service_role;

create or replace function private.guard_invoice_extraction_review_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text;
  v_source_status text;
  v_source_category text;
  v_source_sha256 text;
  v_extraction_payload jsonb;
  v_extraction_org uuid;
  v_extraction_company uuid;
  v_extraction_document uuid;
  v_review_metadata jsonb;
  v_expected_fields text[];
  v_claimed_fields text[];
begin
  if auth.role() is distinct from 'authenticated' or auth.uid() is null then
    raise exception using errcode = '42501', message = 'Authenticated reviewer is required';
  end if;

  select m.role into v_role
  from public.organization_members m
  where m.organization_id = new.organization_id
    and m.user_id = auth.uid();

  if v_role is null or v_role not in ('owner', 'admin', 'accountant') then
    raise exception using errcode = '42501', message = 'Accounting reviewer role is required';
  end if;

  select e.organization_id, e.company_id, e.source_document_id, e.extraction_payload
    into v_extraction_org, v_extraction_company, v_extraction_document, v_extraction_payload
  from public.source_document_extractions e
  where e.id = new.extraction_id
  for key share;

  if not found or v_extraction_org is distinct from new.organization_id
     or v_extraction_company is distinct from new.company_id
     or v_extraction_document is distinct from new.source_document_id then
    raise exception using errcode = '23503', message = 'Extraction does not match the reviewed source document';
  end if;

  select d.status, d.category, d.sha256
    into v_source_status, v_source_category, v_source_sha256
  from public.source_documents d
  where d.id = new.source_document_id
    and d.organization_id = new.organization_id
    and d.company_id = new.company_id
  for key share;

  if not found or v_source_status <> 'uploaded' or v_source_category <> 'invoice' then
    raise exception using errcode = '23514', message = 'Only verified invoice documents may be reviewed';
  end if;

  if v_source_sha256 is null or not exists (
    select 1 from public.source_document_extractions e
    where e.id = new.extraction_id and e.source_sha256 = v_source_sha256
  ) then
    raise exception using errcode = '23514', message = 'Review source digest does not match verified invoice';
  end if;

  if new.reviewed_payload ->> 'status' is distinct from 'needs_review'
     or jsonb_typeof(new.reviewed_payload -> 'confidence') is distinct from 'number'
     or (new.reviewed_payload ->> 'confidence')::numeric is distinct from
        (v_extraction_payload ->> 'confidence')::numeric then
    raise exception using errcode = '23514',
      message = 'Reviewed invoice must preserve review-only status and original extraction confidence';
  end if;

  if new.outcome = 'accepted' and new.reviewed_payload is distinct from v_extraction_payload then
    raise exception using errcode = '23514', message = 'Accepted review must preserve the original extraction payload';
  end if;
  if new.outcome = 'rejected' and new.reviewed_payload is distinct from v_extraction_payload then
    raise exception using errcode = '23514', message = 'Rejected review must preserve the original extraction payload';
  end if;
  if new.outcome = 'corrected' then
    v_review_metadata := new.reviewed_payload -> 'review_metadata';
    if jsonb_typeof(v_review_metadata) is distinct from 'object'
       or v_review_metadata ->> 'method' is distinct from 'human_correction'
       or jsonb_typeof(v_review_metadata -> 'corrected_fields') is distinct from 'array'
       or (v_review_metadata - 'method' - 'corrected_fields') <> '{}'::jsonb then
      raise exception using errcode = '23514',
        message = 'Corrected review metadata must match changed fields';
    end if;

    if exists (
      select 1
      from jsonb_array_elements(v_review_metadata -> 'corrected_fields') as item(value)
      where jsonb_typeof(item.value) is distinct from 'string'
         or item.value #>> '{}' not in (
           'supplier_name', 'invoice_number', 'issue_date', 'due_date',
           'grand_total', 'currency', 'tax_total'
         )
    ) then
      raise exception using errcode = '23514',
        message = 'Corrected review metadata must match changed fields';
    end if;

    select coalesce(array_agg(field order by field), array[]::text[])
      into v_expected_fields
    from unnest(array[
      'supplier_name', 'invoice_number', 'issue_date', 'due_date',
      'grand_total', 'currency', 'tax_total'
    ]) as field
    where new.reviewed_payload -> field is distinct from v_extraction_payload -> field;

    select coalesce(array_agg(item.value #>> '{}' order by item.value #>> '{}'), array[]::text[])
      into v_claimed_fields
    from jsonb_array_elements(v_review_metadata -> 'corrected_fields') as item(value);

    if cardinality(v_expected_fields) = 0 or v_expected_fields is distinct from v_claimed_fields then
      raise exception using errcode = '23514',
        message = 'Corrected review metadata must match changed fields';
    end if;
  end if;

  if new.outcome in ('corrected', 'rejected') and
     pg_catalog.length(pg_catalog.btrim(coalesce(new.reviewer_notes, ''))) < 5 then
    raise exception using errcode = '23514', message = 'Correction or rejection requires reviewer notes';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(new.extraction_id::text, 0)
  );
  select coalesce(max(r.review_number), 0) + 1
    into new.review_number
  from public.source_document_extraction_reviews r
  where r.extraction_id = new.extraction_id;

  new.reviewer_user_id := auth.uid();
  return new;
end;
$function$;

revoke all on function private.guard_invoice_extraction_review_insert()
  from public, anon, authenticated, service_role;
create trigger guard_invoice_extraction_review_insert
  before insert on public.source_document_extraction_reviews
  for each row execute function private.guard_invoice_extraction_review_insert();

create or replace function private.audit_invoice_extraction_review_insert()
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
    new.organization_id, new.company_id, new.reviewer_user_id,
    'source_document.invoice_extraction_reviewed',
    'source_document', new.source_document_id,
    pg_catalog.jsonb_build_object(
      'extraction_id', new.extraction_id,
      'review_id', new.id,
      'review_number', new.review_number,
      'outcome', new.outcome
    )
  );
  return new;
end;
$function$;

revoke all on function private.audit_invoice_extraction_review_insert()
  from public, anon, authenticated, service_role;
create trigger audit_invoice_extraction_review_insert
  after insert on public.source_document_extraction_reviews
  for each row execute function private.audit_invoice_extraction_review_insert();

create or replace function private.reject_invoice_extraction_review_mutation()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  raise exception using errcode = '42501',
    message = 'Invoice extraction review evidence is immutable';
end;
$function$;

revoke all on function private.reject_invoice_extraction_review_mutation()
  from public, anon, authenticated, service_role;
create trigger reject_invoice_extraction_review_mutation
  before update or delete on public.source_document_extraction_reviews
  for each row execute function private.reject_invoice_extraction_review_mutation();

-- Review writes go through a narrow SECURITY DEFINER RPC so authenticated
-- clients never receive direct INSERT privilege on the evidence table.
create or replace function public.submit_invoice_extraction_review(
  p_extraction_id uuid,
  p_source_document_id uuid,
  p_outcome text,
  p_reviewed_payload jsonb,
  p_reviewer_notes text default null
)
returns setof public.source_document_extraction_reviews
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_extraction record;
begin
  if auth.role() is distinct from 'authenticated' or auth.uid() is null then
    raise exception using errcode = '42501', message = 'Authenticated reviewer is required';
  end if;

  select e.organization_id, e.company_id, e.source_document_id
    into v_extraction
  from public.source_document_extractions e
  where e.id = p_extraction_id;

  if not found or v_extraction.source_document_id is distinct from p_source_document_id then
    raise exception using errcode = 'P0002', message = 'Invoice extraction not found for this source document';
  end if;

  return query
    insert into public.source_document_extraction_reviews (
      organization_id, company_id, source_document_id, extraction_id,
      review_number, reviewer_user_id, outcome, reviewed_payload, reviewer_notes
    )
    values (
      v_extraction.organization_id, v_extraction.company_id, v_extraction.source_document_id,
      p_extraction_id, 1, auth.uid(), p_outcome, p_reviewed_payload, p_reviewer_notes
    )
    returning *;
end;
$function$;

revoke all on function public.submit_invoice_extraction_review(uuid, uuid, text, jsonb, text)
  from public, anon, authenticated;
grant execute on function public.submit_invoice_extraction_review(uuid, uuid, text, jsonb, text)
  to authenticated;
