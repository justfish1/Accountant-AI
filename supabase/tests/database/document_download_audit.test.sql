begin;

select plan(12);

insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values
  ('00000000-0000-4000-8000-000000000021', 'authenticated', 'authenticated', 'download-auditor@example.invalid', '', now(), now(), now()),
  ('00000000-0000-4000-8000-000000000022', 'authenticated', 'authenticated', 'download-accountant@example.invalid', '', now(), now(), now()),
  ('00000000-0000-4000-8000-000000000023', 'authenticated', 'authenticated', 'download-outsider@example.invalid', '', now(), now(), now());

insert into public.organizations (id, name, default_locale)
values ('10000000-0000-4000-8000-000000000021', 'Synthetic Download Tenant', 'ar-EG');

insert into public.organization_members (organization_id, user_id, role)
values
  ('10000000-0000-4000-8000-000000000021', '00000000-0000-4000-8000-000000000021', 'auditor'),
  ('10000000-0000-4000-8000-000000000021', '00000000-0000-4000-8000-000000000022', 'accountant');

insert into public.companies (id, organization_id, legal_name, country_code, base_currency, fiscal_year_start_month)
values ('20000000-0000-4000-8000-000000000021', '10000000-0000-4000-8000-000000000021',
        'Synthetic Download Company', 'EG', 'EGP', 1);

insert into public.source_documents (
  id, organization_id, company_id, uploaded_by, original_filename,
  declared_media_type, byte_size, category, status, storage_bucket, storage_path, uploaded_at, verified_at
)
values
  ('30000000-0000-4000-8000-000000000021', '10000000-0000-4000-8000-000000000021',
   '20000000-0000-4000-8000-000000000021', '00000000-0000-4000-8000-000000000021',
   'invoice.pdf', 'application/pdf', 100, 'invoice', 'uploaded', 'accounting-documents',
   '10000000-0000-4000-8000-000000000021/20000000-0000-4000-8000-000000000021/30000000-0000-4000-8000-000000000021/original', now(), now()),
  ('30000000-0000-4000-8000-000000000022', '10000000-0000-4000-8000-000000000021',
   '20000000-0000-4000-8000-000000000021', '00000000-0000-4000-8000-000000000022',
   'payroll.pdf', 'application/pdf', 100, 'payroll_support', 'uploaded', 'accounting-documents',
   '10000000-0000-4000-8000-000000000021/20000000-0000-4000-8000-000000000021/30000000-0000-4000-8000-000000000022/original', now(), now()),
  ('30000000-0000-4000-8000-000000000023', '10000000-0000-4000-8000-000000000021',
   '20000000-0000-4000-8000-000000000021', '00000000-0000-4000-8000-000000000021',
   'pending.pdf', 'application/pdf', 100, 'invoice', 'pending_upload', 'accounting-documents',
   '10000000-0000-4000-8000-000000000021/20000000-0000-4000-8000-000000000021/30000000-0000-4000-8000-000000000023/original', null, null);

set local role service_role;

select is(
  public.log_source_document_download(
    '30000000-0000-4000-8000-000000000021',
    '00000000-0000-4000-8000-000000000021',
    60
  ),
  true,
  'auditors may receive audited download URLs for non-payroll documents'
);

select is(
  (select count(*)::integer from public.audit_events
   where entity_type = 'source_document'
     and entity_id = '30000000-0000-4000-8000-000000000021'
     and actor_user_id = '00000000-0000-4000-8000-000000000021'
     and event_type = 'source_document.download_url_issued'
     and details->>'expires_in_seconds' = '60'),
  1,
  'download issuance audit binds the actor, document, and expiry'
);

select throws_ok(
  $$select public.log_source_document_download(
    '30000000-0000-4000-8000-000000000022',
    '00000000-0000-4000-8000-000000000021',
    60
  )$$,
  '42501',
  'Payroll document access denied',
  'auditors cannot receive payroll-support download URLs'
);

select is(
  public.log_source_document_download(
    '30000000-0000-4000-8000-000000000022',
    '00000000-0000-4000-8000-000000000022',
    60
  ),
  true,
  'accountants may receive audited payroll-support download URLs'
);

select is(
  (select count(*)::integer from public.audit_events
   where entity_type = 'source_document'
     and entity_id = '30000000-0000-4000-8000-000000000022'
     and actor_user_id = '00000000-0000-4000-8000-000000000022'
     and event_type = 'source_document.download_url_issued'),
  1,
  'payroll download audit records the authorized accountant'
);

select throws_ok(
  $$select public.log_source_document_download(
    '30000000-0000-4000-8000-000000000021',
    '00000000-0000-4000-8000-000000000023',
    60
  )$$,
  '42501',
  'Organization membership required',
  'users outside the organization cannot receive download URLs'
);

select throws_ok(
  $$select public.log_source_document_download(
    '30000000-0000-4000-8000-000000000021',
    '00000000-0000-4000-8000-000000000021',
    61
  )$$,
  '22023',
  'Invalid download request',
  'download URL expiry cannot exceed sixty seconds'
);

select throws_ok(
  $$select public.log_source_document_download(
    '30000000-0000-4000-8000-000000000023',
    '00000000-0000-4000-8000-000000000021',
    60
  )$$,
  '42501',
  'Document is not available for download',
  'pending documents cannot receive signed download URLs'
);

select throws_ok(
  $$select public.log_source_document_download(
    '30000000-0000-4000-8000-000000000099',
    '00000000-0000-4000-8000-000000000021',
    60
  )$$,
  'P0002',
  'Source document not found',
  'unknown documents cannot receive signed download URLs'
);

select ok(
  not has_function_privilege('anon', 'public.log_source_document_download(uuid,uuid,integer)', 'EXECUTE'),
  'anonymous role cannot execute download audit RPC'
);

select ok(
  not has_function_privilege('authenticated', 'public.log_source_document_download(uuid,uuid,integer)', 'EXECUTE'),
  'authenticated role cannot forge download audit RPC calls'
);

select ok(
  has_function_privilege('service_role', 'public.log_source_document_download(uuid,uuid,integer)', 'EXECUTE'),
  'only the trusted service role can execute download audit RPC'
);

reset role;
select * from finish();
rollback;
