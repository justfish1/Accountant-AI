-- Make review metadata and timestamps server-authored even for direct table inserts.
-- The review table is intentionally writable by authenticated accounting members
-- under RLS, so its trigger must enforce the same strict shape as the API.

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
  v_allowed_fields text[] := array[
    'supplier_name', 'invoice_number', 'issue_date', 'due_date',
    'grand_total', 'currency', 'tax_total'
  ];
  v_declared_fields text[];
  v_changed_fields text[] := array[]::text[];
  v_field text;
  v_value text;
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
    if exists (
      select 1
      from jsonb_object_keys(new.reviewed_payload - 'review_metadata') as supplied(key)
      where not (
        supplied.key = any(v_allowed_fields)
        or exists (
          select 1 from jsonb_object_keys(v_extraction_payload) as original(key)
          where original.key = supplied.key
        )
      )
    ) then
      raise exception using errcode = '23514',
        message = 'Corrected review payload contains unsupported fields';
    end if;

    if exists (
      select 1
      from jsonb_object_keys(v_extraction_payload) as original(key)
      where not (original.key = any(v_allowed_fields))
        and (v_extraction_payload -> original.key) is distinct from
            (new.reviewed_payload -> original.key)
    ) then
      raise exception using errcode = '23514',
        message = 'Corrected review cannot alter non-editable extraction fields';
    end if;

    foreach v_field in array array['supplier_name', 'invoice_number'] loop
      if new.reviewed_payload ? v_field then
        if jsonb_typeof(new.reviewed_payload -> v_field) not in ('string', 'null') then
          raise exception using errcode = '23514', message = 'Invalid corrected invoice text field';
        end if;
        v_value := new.reviewed_payload ->> v_field;
        if v_value is not null and (pg_catalog.length(v_value) = 0 or pg_catalog.length(v_value) >
           case when v_field = 'supplier_name' then 250 else 120 end) then
          raise exception using errcode = '23514', message = 'Invalid corrected invoice text field';
        end if;
      end if;
    end loop;

    foreach v_field in array array['issue_date', 'due_date'] loop
      if new.reviewed_payload ? v_field then
        if jsonb_typeof(new.reviewed_payload -> v_field) not in ('string', 'null') then
          raise exception using errcode = '23514', message = 'Invalid corrected invoice date';
        end if;
        v_value := new.reviewed_payload ->> v_field;
        if v_value is not null and v_value !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
          raise exception using errcode = '23514', message = 'Invalid corrected invoice date';
        end if;
      end if;
    end loop;

    if new.reviewed_payload ->> 'issue_date' is not null
       and new.reviewed_payload ->> 'due_date' is not null
       and new.reviewed_payload ->> 'due_date' < new.reviewed_payload ->> 'issue_date' then
      raise exception using errcode = '23514', message = 'Corrected invoice due date precedes issue date';
    end if;

    if new.reviewed_payload ? 'grand_total' then
      v_value := new.reviewed_payload ->> 'grand_total';
      if jsonb_typeof(new.reviewed_payload -> 'grand_total') not in ('string', 'number', 'null')
         or (v_value is not null and v_value !~ '^[0-9]{1,16}([.][0-9]{1,4})?$') then
        raise exception using errcode = '23514', message = 'Invalid corrected invoice amount';
      end if;
    end if;
    if new.reviewed_payload ? 'tax_total' then
      v_value := new.reviewed_payload ->> 'tax_total';
      if jsonb_typeof(new.reviewed_payload -> 'tax_total') not in ('string', 'number', 'null')
         or (v_value is not null and v_value !~ '^[0-9]{1,16}([.][0-9]{1,4})?$') then
        raise exception using errcode = '23514', message = 'Invalid corrected invoice amount';
      end if;
    end if;
    if new.reviewed_payload ? 'currency'
       and jsonb_typeof(new.reviewed_payload -> 'currency') not in ('string', 'null') then
      raise exception using errcode = '23514', message = 'Invalid corrected invoice currency';
    end if;
    if new.reviewed_payload ->> 'currency' is not null
       and new.reviewed_payload ->> 'currency' !~ '^[A-Z]{3}$' then
      raise exception using errcode = '23514', message = 'Invalid corrected invoice currency';
    end if;

    v_review_metadata := new.reviewed_payload -> 'review_metadata';
    if jsonb_typeof(v_review_metadata) is distinct from 'object' then
      raise exception using errcode = '23514',
        message = 'Corrected review must include valid field-level review provenance';
    end if;
    if (select count(*) from jsonb_object_keys(v_review_metadata)) <> 2
       or v_review_metadata ->> 'method' is distinct from 'human_correction' then
      raise exception using errcode = '23514',
        message = 'Corrected review must include valid field-level review provenance';
    end if;
    if jsonb_typeof(v_review_metadata -> 'corrected_fields') is distinct from 'array' then
      raise exception using errcode = '23514',
        message = 'Corrected review must include valid field-level review provenance';
    end if;
    if jsonb_array_length(v_review_metadata -> 'corrected_fields') < 1 then
      raise exception using errcode = '23514',
        message = 'Corrected review must include valid field-level review provenance';
    end if;

    select array_agg(value order by value)
      into v_declared_fields
    from jsonb_array_elements_text(v_review_metadata -> 'corrected_fields') as item(value);

    if v_declared_fields is null
       or cardinality(v_declared_fields) <> (
         select count(distinct value)
         from jsonb_array_elements_text(v_review_metadata -> 'corrected_fields') as item(value)
       )
       or exists (
         select 1 from unnest(v_declared_fields) as item(value)
         where not (value = any(v_allowed_fields))
       ) then
      raise exception using errcode = '23514',
        message = 'Corrected review provenance contains duplicate or unsupported fields';
    end if;

    foreach v_field in array v_allowed_fields loop
      if (v_extraction_payload -> v_field) is distinct from (new.reviewed_payload -> v_field) then
        v_changed_fields := array_append(v_changed_fields, v_field);
      end if;
    end loop;

    if cardinality(v_changed_fields) = 0
       or cardinality(v_declared_fields) <> cardinality(v_changed_fields)
       or not (v_declared_fields @> v_changed_fields)
       or not (v_changed_fields @> v_declared_fields) then
      raise exception using errcode = '23514',
        message = 'Corrected review metadata must match changed fields';
    end if;
  elsif new.reviewed_payload ? 'review_metadata' then
    raise exception using errcode = '23514',
      message = 'Review provenance metadata is only valid for corrected invoices';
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
  new.created_at := pg_catalog.now();
  return new;
end;
$function$;
