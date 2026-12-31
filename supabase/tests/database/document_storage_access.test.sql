begin;

select plan(6);

insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values
  ('00000000-0000-4000-8000-000000000011', 'authenticated', 'authenticated', 'storage-accountant@example.invalid', '', now(), now(), now()),
  ('00000000-0000-4000-8000-000000000012', 'authenticated', 'authenticated', 'storage-auditor@example.invalid', '', now(), now(), now()),
  ('00000000-0000-4000-8000-000000000013', 'authenticated', 'authenticated', 'storage-outsider@example.invalid', '', now(), now(), now());

insert into public.organizations (id, name, default_locale)
values
  ('10000000-0000-4000-8000-000000000011', 'Synthetic Storage Tenant', 'ar-EG'),
  ('10000000-0000-4000-8000-000000000012', 'Separate Synthetic Tenant', 'ar-EG');

insert into public.organization_members (organization_id, user_id, role)
values
  ('10000000-0000-4000-8000-000000000011', '00000000-0000-4000-8000-000000000011', 'accountant'),
  ('10000000-0000-4000-8000-000000000011', '00000000-0000-4000-8000-000000000012', 'auditor'),
  ('10000000-0000-4000-8000-000000000012', '00000000-0000-4000-8000-000000000013', 'owner');

insert into public.companies (id, organization_id, legal_name, country_code, base_currency, fiscal_year_start_month)
values ('20000000-0000-4000-8000-000000000011', '10000000-0000-4000-8000-000000000011', 'Synthetic Storage Company', 'EG', 'EGP', 1);

insert into public.source_documents (
  id, organization_id, company_id, uploaded_by, original_filename,
  declared_media_type, byte_size, category, status, storage_bucket,
  storage_path, uploaded_at, verified_at
)
values
  ('30000000-0000-4000-8000-000000000011', '10000000-0000-4000-8000-000000000011',
   '20000000-0000-4000-8000-000000000011', '00000000-0000-4000-8000-000000000011',
   'verified-invoice.pdf', 'application/pdf', 100, 'invoice', 'uploaded',
   'accounting-documents', '10000000-0000-4000-8000-000000000011/20000000-0000-4000-8000-000000000011/30000000-0000-4000-8000-000000000011/original', now(), now()),
  ('30000000-0000-4000-8000-000000000012', '10000000-0000-4000-8000-000000000011',
   '20000000-0000-4000-8000-000000000011', '00000000-0000-4000-8000-000000000011',
   'pending-invoice.pdf', 'application/pdf', 100, 'invoice', 'pending_upload',
   'accounting-documents', '10000000-0000-4000-8000-000000000011/20000000-0000-4000-8000-000000000011/30000000-0000-4000-8000-000000000012/original', null, null),
  ('30000000-0000-4000-8000-000000000013', '10000000-0000-4000-8000-000000000011',
   '20000000-0000-4000-8000-000000000011', '00000000-0000-4000-8000-000000000011',
   'verified-payroll.pdf', 'application/pdf', 100, 'payroll_support', 'uploaded',
   'accounting-documents', '10000000-0000-4000-8000-000000000011/20000000-0000-4000-8000-000000000011/30000000-0000-4000-8000-000000000013/original', now(), now());

insert into storage.objects (id, bucket_id, name, owner, owner_id, metadata)
values
  ('40000000-0000-4000-8000-000000000011', 'accounting-documents', '10000000-0000-4000-8000-000000000011/20000000-0000-4000-8000-000000000011/30000000-0000-4000-8000-000000000011/original', '00000000-0000-4000-8000-000000000011', '00000000-0000-4000-8000-000000000011', '{"mimetype":"application/pdf","size":100}'),
  ('40000000-0000-4000-8000-000000000012', 'accounting-documents', '10000000-0000-4000-8000-000000000011/20000000-0000-4000-8000-000000000011/30000000-0000-4000-8000-000000000012/original', '00000000-0000-4000-8000-000000000011', '00000000-0000-4000-8000-000000000011', '{"mimetype":"application/pdf","size":100}'),
  ('40000000-0000-4000-8000-000000000013', 'accounting-documents', '10000000-0000-4000-8000-000000000011/20000000-0000-4000-8000-000000000011/30000000-0000-4000-8000-000000000013/original', '00000000-0000-4000-8000-000000000011', '00000000-0000-4000-8000-000000000011', '{"mimetype":"application/pdf","size":100}');

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000012', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000012","role":"authenticated"}', true);

select is(
  (select count(*)::integer from storage.objects where bucket_id = 'accounting-documents'),
  1,
  'auditors can read verified non-payroll documents only'
);

select is(
  (select count(*)::integer from public.source_documents),
  2,
  'auditors can read non-payroll document metadata but not payroll metadata'
);

select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000011', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000011","role":"authenticated"}', true);

select is(
  (select count(*)::integer from storage.objects where bucket_id = 'accounting-documents'),
  2,
  'accountants can read verified payroll and non-payroll documents'
);

select is(
  (select count(*)::integer from public.source_documents),
  3,
  'accountants can read payroll and non-payroll document metadata'
);

select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000013', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000013","role":"authenticated"}', true);

select is(
  (select count(*)::integer from storage.objects where bucket_id = 'accounting-documents'),
  0,
  'members of a different organization cannot read these documents'
);

select is(
  (select count(*)::integer from public.source_documents),
  0,
  'members of a different organization cannot read source document metadata'
);

reset role;
select * from finish();
rollback;
