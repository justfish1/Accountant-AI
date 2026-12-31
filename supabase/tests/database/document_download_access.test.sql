begin;

select plan(4);

insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values ('00000000-0000-4000-8000-000000000003', 'authenticated', 'authenticated', 'auditor-test@example.invalid', '', now(), now(), now());

insert into public.organizations (id, name, default_locale)
values ('10000000-0000-4000-8000-000000000003', 'Synthetic Payroll Test Tenant', 'ar-EG');

insert into public.organization_members (organization_id, user_id, role)
values ('10000000-0000-4000-8000-000000000003', '00000000-0000-4000-8000-000000000003', 'auditor');

insert into public.companies (id, organization_id, legal_name, country_code, base_currency, fiscal_year_start_month)
values ('20000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000003', 'Synthetic Payroll Test Company', 'EG', 'EGP', 1);

insert into public.source_documents (
  id, organization_id, company_id, uploaded_by, original_filename,
  declared_media_type, byte_size, category, status, storage_bucket,
  storage_path, uploaded_at, verified_at
)
values
  ('30000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000003',
   '20000000-0000-4000-8000-000000000003', '00000000-0000-4000-8000-000000000003',
   'payroll-test.pdf', 'application/pdf', 100, 'payroll_support', 'uploaded',
   'accounting-documents', '10000000-0000-4000-8000-000000000003/20000000-0000-4000-8000-000000000003/30000000-0000-4000-8000-000000000003/original',
   now(), now()),
  ('30000000-0000-4000-8000-000000000004', '10000000-0000-4000-8000-000000000003',
   '20000000-0000-4000-8000-000000000003', '00000000-0000-4000-8000-000000000003',
   'invoice-test.pdf', 'application/pdf', 100, 'invoice', 'uploaded',
   'accounting-documents', '10000000-0000-4000-8000-000000000003/20000000-0000-4000-8000-000000000003/30000000-0000-4000-8000-000000000004/original',
   now(), now());

set local role service_role;

select throws_ok(
  $$select public.log_source_document_download(
    '30000000-0000-4000-8000-000000000003',
    '00000000-0000-4000-8000-000000000003',
    60
  )$$,
  '42501',
  'Payroll document access denied',
  'auditors cannot obtain payroll-support document download links'
);

select ok(
  public.log_source_document_download(
    '30000000-0000-4000-8000-000000000004',
    '00000000-0000-4000-8000-000000000003',
    60
  ),
  'auditors may obtain links for non-payroll documents they can access'
);

select throws_ok(
  $$select public.log_source_document_download(
    '30000000-0000-4000-8000-000000000004',
    '00000000-0000-4000-8000-000000000003',
    61
  )$$,
  '22023',
  'Invalid download request',
  'signed download links cannot exceed 60 seconds'
);

reset role;

select throws_ok(
  $$select public.log_source_document_download(
    '30000000-0000-4000-8000-000000000004',
    '00000000-0000-4000-8000-000000000003',
    null
  )$$,
  '22023',
  'Invalid download request',
  'download URL expiry must not be null'
);
select * from finish();
rollback;
