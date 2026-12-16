begin;

select plan(3);

insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values
  ('00000000-0000-4000-8000-000000000201', 'authenticated', 'authenticated', 'storage-uploader@example.invalid', '', now(), now(), now()),
  ('00000000-0000-4000-8000-000000000202', 'authenticated', 'authenticated', 'storage-auditor@example.invalid', '', now(), now(), now());

insert into public.organizations (id, name, default_locale)
values ('10000000-0000-4000-8000-000000000201', 'Synthetic Upload Policy Tenant', 'ar-EG');

insert into public.organization_members (organization_id, user_id, role)
values
  ('10000000-0000-4000-8000-000000000201', '00000000-0000-4000-8000-000000000201', 'accountant'),
  ('10000000-0000-4000-8000-000000000201', '00000000-0000-4000-8000-000000000202', 'auditor');

insert into public.companies (id, organization_id, legal_name, country_code, base_currency, fiscal_year_start_month)
values ('20000000-0000-4000-8000-000000000201', '10000000-0000-4000-8000-000000000201', 'Synthetic Upload Policy Company', 'EG', 'EGP', 1);

insert into public.source_documents (
  id, organization_id, company_id, uploaded_by, original_filename,
  declared_media_type, byte_size, category, status, storage_bucket, storage_path
)
values
  (
    '30000000-0000-4000-8000-000000000201',
    '10000000-0000-4000-8000-000000000201',
    '20000000-0000-4000-8000-000000000201',
    '00000000-0000-4000-8000-000000000201',
    'reserved-upload.pdf', 'application/pdf', 100, 'invoice', 'pending_upload',
    'accounting-documents',
    '10000000-0000-4000-8000-000000000201/20000000-0000-4000-8000-000000000201/30000000-0000-4000-8000-000000000201/original'
  ),
  (
    '30000000-0000-4000-8000-000000000202',
    '10000000-0000-4000-8000-000000000201',
    '20000000-0000-4000-8000-000000000201',
    '00000000-0000-4000-8000-000000000201',
    'auditor-upload.pdf', 'application/pdf', 100, 'invoice', 'pending_upload',
    'accounting-documents',
    '10000000-0000-4000-8000-000000000201/20000000-0000-4000-8000-000000000201/30000000-0000-4000-8000-000000000202/original'
  );

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000201', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000201","role":"authenticated"}', true);

select lives_ok(
  $sql$insert into storage.objects (id, bucket_id, name, owner, owner_id, metadata)
    values (
      '40000000-0000-4000-8000-000000000201',
      'accounting-documents',
      '10000000-0000-4000-8000-000000000201/20000000-0000-4000-8000-000000000201/30000000-0000-4000-8000-000000000201/original',
      '00000000-0000-4000-8000-000000000201',
      '00000000-0000-4000-8000-000000000201',
      '{"mimetype":"application/pdf","size":100}'::jsonb
    )$sql$,
  'uploader can insert an object at the exact reserved pending-document path'
);

select throws_ok(
  $sql$insert into storage.objects (id, bucket_id, name, owner, owner_id, metadata)
    values (
      '40000000-0000-4000-8000-000000000202',
      'accounting-documents',
      '10000000-0000-4000-8000-000000000201/20000000-0000-4000-8000-000000000201/random-document/original',
      '00000000-0000-4000-8000-000000000201',
      '00000000-0000-4000-8000-000000000201',
      '{"mimetype":"application/pdf","size":100}'::jsonb
    )$sql$,
  '42501',
  'new row violates row-level security policy for table "objects"',
  'uploader cannot insert into an unreserved path'
);

select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000202', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000202","role":"authenticated"}', true);

select throws_ok(
  $sql$insert into storage.objects (id, bucket_id, name, owner, owner_id, metadata)
    values (
      '40000000-0000-4000-8000-000000000203',
      'accounting-documents',
      '10000000-0000-4000-8000-000000000201/20000000-0000-4000-8000-000000000201/30000000-0000-4000-8000-000000000202/original',
      '00000000-0000-4000-8000-000000000202',
      '00000000-0000-4000-8000-000000000202',
      '{"mimetype":"application/pdf","size":100}'::jsonb
    )$sql$,
  '42501',
  'new row violates row-level security policy for table "objects"',
  'auditor cannot upload even to another user reserved path'
);

reset role;
select * from finish();
rollback;
