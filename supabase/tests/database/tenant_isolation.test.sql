begin;

select plan(22);

insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values
  ('00000000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', 'tenant-a-test@example.invalid', '', now(), now(), now()),
  ('00000000-0000-4000-8000-000000000002', 'authenticated', 'authenticated', 'tenant-b-test@example.invalid', '', now(), now(), now());

insert into public.organizations (id, name, default_locale)
values
  ('10000000-0000-4000-8000-000000000001', 'Synthetic Tenant A', 'ar-EG'),
  ('10000000-0000-4000-8000-000000000002', 'Synthetic Tenant B', 'ar-EG');

insert into public.organization_members (organization_id, user_id, role)
values
  ('10000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', 'owner'),
  ('10000000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000002', 'owner');

insert into public.companies (id, organization_id, legal_name, country_code, base_currency, fiscal_year_start_month)
values
  ('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 'Synthetic Company A', 'EG', 'EGP', 1),
  ('20000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002', 'Synthetic Company B', 'EG', 'EGP', 1);

-- Seed tenant-owned rows as the migration-test owner. All records are synthetic
-- and the enclosing transaction is rolled back after the assertions.
insert into public.branches (id, organization_id, company_id, name)
values
  ('50000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 'Tenant A Branch'),
  ('50000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', 'Tenant B Branch');

insert into public.accounting_periods (id, organization_id, company_id, name, starts_on, ends_on)
values
  ('60000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 'Tenant A FY 2026', '2026-01-01', '2026-12-31'),
  ('60000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', 'Tenant B FY 2026', '2026-01-01', '2026-12-31');

insert into public.accounts (id, organization_id, company_id, code, name, account_type)
values
  ('70000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '1000', 'Tenant A Cash', 'asset'),
  ('70000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', '1000', 'Tenant B Cash', 'asset');

insert into public.journal_entries (
  id, organization_id, company_id, period_id, entry_date, description, status, created_by
)
values
  ('80000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '60000000-0000-4000-8000-000000000001', '2026-06-01', 'Tenant A synthetic draft', 'draft', '00000000-0000-4000-8000-000000000001'),
  ('80000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', '60000000-0000-4000-8000-000000000002', '2026-06-01', 'Tenant B synthetic draft', 'draft', '00000000-0000-4000-8000-000000000002');

insert into public.journal_entry_lines (
  id, organization_id, company_id, journal_entry_id, line_number, account_id, description, debit, credit
)
values
  ('90000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '80000000-0000-4000-8000-000000000001', 1, '70000000-0000-4000-8000-000000000001', 'Tenant A debit', 100, 0),
  ('90000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '80000000-0000-4000-8000-000000000001', 2, '70000000-0000-4000-8000-000000000001', 'Tenant A credit', 0, 100),
  ('90000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', '80000000-0000-4000-8000-000000000002', 1, '70000000-0000-4000-8000-000000000002', 'Tenant B debit', 100, 0),
  ('90000000-0000-4000-8000-000000000004', '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', '80000000-0000-4000-8000-000000000002', 2, '70000000-0000-4000-8000-000000000002', 'Tenant B credit', 0, 100);

insert into public.audit_events (organization_id, company_id, actor_user_id, event_type, entity_type, details)
values
  ('10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', 'tenant.test', 'test_fixture', '{}'::jsonb),
  ('10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000002', 'tenant.test', 'test_fixture', '{}'::jsonb);

insert into public.source_documents (
  id, organization_id, company_id, uploaded_by, original_filename, declared_media_type,
  byte_size, category, status, storage_bucket, storage_path
)
values
  ('30000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', 'tenant-a.pdf', 'application/pdf', 100, 'invoice', 'pending_upload', 'accounting-documents', '10000000-0000-4000-8000-000000000001/20000000-0000-4000-8000-000000000001/30000000-0000-4000-8000-000000000001/original'),
  ('30000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000002', 'tenant-b.pdf', 'application/pdf', 100, 'invoice', 'pending_upload', 'accounting-documents', '10000000-0000-4000-8000-000000000002/20000000-0000-4000-8000-000000000002/30000000-0000-4000-8000-000000000002/original');

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000001","role":"authenticated"}', true);

select is(
  (select count(*)::integer from public.organizations
   where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002')),
  1,
  'tenant A can read only its own organization'
);

select is(
  (select count(*)::integer from public.companies
   where id in ('20000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000002')),
  1,
  'tenant A can read only its own company'
);

select is((select count(*)::integer from public.branches where id in ('50000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000002')), 1, 'tenant A can read only its own branches');
select is((select count(*)::integer from public.accounting_periods where id in ('60000000-0000-4000-8000-000000000001','60000000-0000-4000-8000-000000000002')), 1, 'tenant A can read only its own accounting periods');
select is((select count(*)::integer from public.accounts where id in ('70000000-0000-4000-8000-000000000001','70000000-0000-4000-8000-000000000002')), 1, 'tenant A can read only its own accounts');
select is((select count(*)::integer from public.journal_entries where id in ('80000000-0000-4000-8000-000000000001','80000000-0000-4000-8000-000000000002')), 1, 'tenant A can read only its own journal entries');
select is((select count(*)::integer from public.journal_entry_lines where id in ('90000000-0000-4000-8000-000000000001','90000000-0000-4000-8000-000000000002','90000000-0000-4000-8000-000000000003','90000000-0000-4000-8000-000000000004')), 2, 'tenant A can read only its own journal lines');
select is((select count(*)::integer from public.audit_events where event_type = 'tenant.test'), 1, 'tenant A can read only its own audit events');
select is((select count(*)::integer from public.source_documents where id in ('30000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000002')), 1, 'tenant A can read only its own source documents');
select is((select count(*)::integer from public.trial_balance where account_id in ('70000000-0000-4000-8000-000000000001','70000000-0000-4000-8000-000000000002')), 1, 'tenant A can read only its own trial balance view');

select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000002', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000002","role":"authenticated"}', true);

select is(
  (select count(*)::integer from public.organizations
   where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002')),
  1,
  'tenant B can read only its own organization'
);

select is(
  (select count(*)::integer from public.companies
   where id in ('20000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000002')),
  1,
  'tenant B can read only its own company'
);

select is((select count(*)::integer from public.branches where id in ('50000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000002')), 1, 'tenant B can read only its own branches');
select is((select count(*)::integer from public.accounting_periods where id in ('60000000-0000-4000-8000-000000000001','60000000-0000-4000-8000-000000000002')), 1, 'tenant B can read only its own accounting periods');
select is((select count(*)::integer from public.accounts where id in ('70000000-0000-4000-8000-000000000001','70000000-0000-4000-8000-000000000002')), 1, 'tenant B can read only its own accounts');
select is((select count(*)::integer from public.journal_entries where id in ('80000000-0000-4000-8000-000000000001','80000000-0000-4000-8000-000000000002')), 1, 'tenant B can read only its own journal entries');
select is((select count(*)::integer from public.journal_entry_lines where id in ('90000000-0000-4000-8000-000000000001','90000000-0000-4000-8000-000000000002','90000000-0000-4000-8000-000000000003','90000000-0000-4000-8000-000000000004')), 2, 'tenant B can read only its own journal lines');
select is((select count(*)::integer from public.audit_events where event_type = 'tenant.test'), 1, 'tenant B can read only its own audit events');
select is((select count(*)::integer from public.source_documents where id in ('30000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000002')), 1, 'tenant B can read only its own source documents');
select is((select count(*)::integer from public.trial_balance where account_id in ('70000000-0000-4000-8000-000000000001','70000000-0000-4000-8000-000000000002')), 1, 'tenant B can read only its own trial balance view');

select throws_ok(
  $$select * from public.create_company(
    '10000000-0000-4000-8000-000000000001',
    'Cross Tenant Attempt',
    'EG', 'EGP', 1
  )$$,
  '42501',
  'Organization administrator access required',
  'tenant B cannot create a company inside tenant A'
);

select throws_ok(
  $$insert into public.companies
    (organization_id, legal_name, country_code, base_currency, fiscal_year_start_month)
    values ('10000000-0000-4000-8000-000000000001', 'Direct Write Attempt', 'EG', 'EGP', 1)$$,
  '42501',
  'permission denied for table companies',
  'authenticated users cannot bypass company creation RPCs with direct table writes'
);

reset role;
select * from finish();
rollback;
