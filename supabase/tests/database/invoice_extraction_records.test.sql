begin;

select plan(6);

insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values ('00000000-0000-4000-8000-000000000061', 'authenticated', 'authenticated', 'invoice-extraction@example.invalid', '', now(), now(), now());

insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values ('00000000-0000-4000-8000-000000000062', 'authenticated', 'authenticated', 'invoice-outsider@example.invalid', '', now(), now(), now());

insert into public.organizations (id, name, default_locale)
values ('10000000-0000-4000-8000-000000000061', 'Synthetic Extraction Tenant', 'ar-EG');

insert into public.organization_members (organization_id, user_id, role)
values ('10000000-0000-4000-8000-000000000061', '00000000-0000-4000-8000-000000000061', 'accountant');

insert into public.companies (id, organization_id, legal_name, country_code, base_currency, fiscal_year_start_month)
values ('20000000-0000-4000-8000-000000000061', '10000000-0000-4000-8000-000000000061', 'Synthetic Extraction Company', 'EG', 'EGP', 1);

insert into public.source_documents (
  id, organization_id, company_id, uploaded_by, original_filename,
  declared_media_type, byte_size, category, status, storage_bucket, storage_path, sha256
)
values (
  '30000000-0000-4000-8000-000000000061',
  '10000000-0000-4000-8000-000000000061',
  '20000000-0000-4000-8000-000000000061',
  '00000000-0000-4000-8000-000000000061',
  'verified-invoice.pdf', 'application/pdf', 100, 'invoice', 'uploaded',
  'accounting-documents',
  '10000000-0000-4000-8000-000000000061/20000000-0000-4000-8000-000000000061/30000000-0000-4000-8000-000000000061/original',
  repeat('a', 64)
);

insert into public.source_documents (
  id, organization_id, company_id, uploaded_by, original_filename,
  declared_media_type, byte_size, category, status, storage_bucket, storage_path
)
values (
  '30000000-0000-4000-8000-000000000062',
  '10000000-0000-4000-8000-000000000061',
  '20000000-0000-4000-8000-000000000061',
  '00000000-0000-4000-8000-000000000061',
  'pending-invoice.pdf', 'application/pdf', 100, 'invoice', 'pending_upload',
  'accounting-documents',
  '10000000-0000-4000-8000-000000000061/20000000-0000-4000-8000-000000000061/30000000-0000-4000-8000-000000000062/original'
);

set local role service_role;
select set_config('request.jwt.claim.role', 'service_role', true);

insert into public.source_document_extractions (
  organization_id, company_id, source_document_id, provider_name,
  source_sha256, confidence, extraction_payload
)
values (
  '10000000-0000-4000-8000-000000000061',
  '20000000-0000-4000-8000-000000000061',
  '30000000-0000-4000-8000-000000000061',
  'test-adapter', repeat('a', 64), 0.950,
  '{"status":"needs_review","invoice_number":"INV-1","currency":"EGP","confidence":0.950}'::jsonb
);

select is(
  (select count(*)::integer from public.audit_events
   where event_type = 'source_document.invoice_extraction_created'
     and entity_id = '30000000-0000-4000-8000-000000000061'),
  1,
  'persisting extraction output creates an audit event'
);

select is(
  (
    select attempt_number
    from public.save_invoice_extraction_attempt(
      '10000000-0000-4000-8000-000000000061',
      '20000000-0000-4000-8000-000000000061',
      '30000000-0000-4000-8000-000000000061',
      'test-adapter', null, '1', repeat('a', 64), 0.950,
      '{"status":"needs_review","invoice_number":"INV-1-RETRY","currency":"EGP","confidence":0.950}'::jsonb
    )
  ),
  2,
  'concurrent-safe persistence allocates the next attempt number'
);

select throws_ok(
  $sql$insert into public.source_document_extractions (
    organization_id, company_id, source_document_id, provider_name,
    source_sha256, confidence, extraction_payload
  ) values (
    '10000000-0000-4000-8000-000000000061',
    '20000000-0000-4000-8000-000000000061',
    '30000000-0000-4000-8000-000000000062',
    'test-adapter', repeat('a', 64), 0.900,
    '{"status":"needs_review"}'::jsonb
  )$sql$,
  '23514',
  'Only verified uploaded invoices may be extracted',
  'pending uploads cannot receive extraction results'
);

select throws_ok(
  $sql$update public.source_document_extractions
      set extraction_payload = '{"status":"needs_review","edited":true}'::jsonb
    where source_document_id = '30000000-0000-4000-8000-000000000061'$sql$,
  '42501',
  'Invoice extraction evidence is immutable',
  'authenticated service workflow cannot rewrite historical extraction evidence'
);

reset role;

set local role authenticated;
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000061', true);

select is(
  (select count(*)::integer from public.source_document_extractions
   where source_document_id = '30000000-0000-4000-8000-000000000061'),
  2,
  'organization accounting member can read extraction attempts'
);

select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000062', true);

select is(
  (select count(*)::integer from public.source_document_extractions
   where source_document_id = '30000000-0000-4000-8000-000000000061'),
  0,
  'non-member cannot read another organization extraction evidence'
);

reset role;
select * from finish();
rollback;
