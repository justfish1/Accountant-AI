begin;

select plan(4);

insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values ('00000000-0000-4000-8000-000000000051', 'authenticated', 'authenticated', 'document-finalize@example.invalid', '', now(), now(), now());

insert into public.organizations (id, name, default_locale)
values ('10000000-0000-4000-8000-000000000051', 'Synthetic Finalization Tenant', 'ar-EG');

insert into public.organization_members (organization_id, user_id, role)
values ('10000000-0000-4000-8000-000000000051', '00000000-0000-4000-8000-000000000051', 'accountant');

insert into public.companies (id, organization_id, legal_name, country_code, base_currency, fiscal_year_start_month)
values ('20000000-0000-4000-8000-000000000051', '10000000-0000-4000-8000-000000000051', 'Synthetic Finalization Company', 'EG', 'EGP', 1);

insert into public.source_documents (
  id, organization_id, company_id, uploaded_by, original_filename,
  declared_media_type, byte_size, category, status, storage_bucket, storage_path
)
values (
  '30000000-0000-4000-8000-000000000051',
  '10000000-0000-4000-8000-000000000051',
  '20000000-0000-4000-8000-000000000051',
  '00000000-0000-4000-8000-000000000051',
  'finalize-test.pdf', 'application/pdf', 100, 'invoice', 'pending_upload',
  'accounting-documents',
  '10000000-0000-4000-8000-000000000051/20000000-0000-4000-8000-000000000051/30000000-0000-4000-8000-000000000051/original'
);

insert into public.source_documents (
  id, organization_id, company_id, uploaded_by, original_filename,
  declared_media_type, byte_size, category, status, storage_bucket, storage_path
)
values (
  '30000000-0000-4000-8000-000000000052',
  '10000000-0000-4000-8000-000000000051',
  '20000000-0000-4000-8000-000000000051',
  '00000000-0000-4000-8000-000000000051',
  'revoked-member-test.pdf', 'application/pdf', 100, 'invoice', 'pending_upload',
  'accounting-documents',
  '10000000-0000-4000-8000-000000000051/20000000-0000-4000-8000-000000000051/30000000-0000-4000-8000-000000000052/original'
);

set local role service_role;

select is(
  (select f.status
   from public.finalize_source_document_upload(
     '30000000-0000-4000-8000-000000000051',
     '00000000-0000-4000-8000-000000000051',
     'uploaded',
     repeat('a', 64),
     null
   ) f),
  'uploaded',
  'trusted finalization transitions a pending document to uploaded'
);

select is(
  (select count(*)::integer from public.audit_events
   where event_type = 'source_document.upload_verified'
     and entity_id = '30000000-0000-4000-8000-000000000051'),
  1,
  'successful finalization writes one audit event'
);

select is(
  (select f.status
   from public.finalize_source_document_upload(
     '30000000-0000-4000-8000-000000000051',
     '00000000-0000-4000-8000-000000000051',
     'uploaded',
     repeat('b', 64),
     null
   ) f),
  'uploaded',
  'repeated finalization is idempotent and preserves the first verification'
);

delete from public.organization_members
where organization_id = '10000000-0000-4000-8000-000000000051'
  and user_id = '00000000-0000-4000-8000-000000000051';

select throws_ok(
  $sql$select * from public.finalize_source_document_upload(
    '30000000-0000-4000-8000-000000000052',
    '00000000-0000-4000-8000-000000000051',
    'uploaded',
    repeat('c', 64),
    null
  )$sql$,
  '42501',
  'Current accounting membership required',
  'revoked uploader cannot finalize an old pending upload'
);

reset role;
select * from finish();
rollback;
