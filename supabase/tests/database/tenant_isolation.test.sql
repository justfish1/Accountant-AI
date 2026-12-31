begin;

select plan(20);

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


-- Seed the complete tenant-owned accounting graph before switching roles.
insert into public.branches (id, organization_id, company_id, name)
values
  ('30000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 'Tenant A Branch'),
  ('30000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', 'Tenant B Branch');

insert into public.accounting_periods (id, organization_id, company_id, name, starts_on, ends_on)
values
  ('40000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 'Tenant A FY', date '2026-01-01', date '2026-12-31'),
  ('40000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', 'Tenant B FY', date '2026-01-01', date '2026-12-31');

insert into public.accounts (id, organization_id, company_id, code, name, account_type)
values
  ('50000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '1000', 'Tenant A Cash', 'asset'),
  ('50000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', '1000', 'Tenant B Cash', 'asset');

insert into public.source_documents (
  id, organization_id, company_id, uploaded_by, original_filename,
  declared_media_type, byte_size, category, status
)
values
  ('60000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', 'tenant-a.pdf', 'application/pdf', 100, 'invoice', 'pending_upload'),
  ('60000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000002', 'tenant-b.pdf', 'application/pdf', 100, 'invoice', 'pending_upload');

insert into public.journal_entries (
  id, organization_id, company_id, period_id, entry_date, description, source_document_id
)
values
  ('70000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '40000000-0000-4000-8000-000000000001', date '2026-02-01', 'Tenant A opening entry', '60000000-0000-4000-8000-000000000001'),
  ('70000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', '40000000-0000-4000-8000-000000000002', date '2026-02-01', 'Tenant B opening entry', '60000000-0000-4000-8000-000000000002');

insert into public.journal_entry_lines (
  id, organization_id, company_id, journal_entry_id, line_number, account_id, debit, credit
)
values
  ('80000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '70000000-0000-4000-8000-000000000001', 1, '50000000-0000-4000-8000-000000000001', 1, 0),
  ('80000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', '70000000-0000-4000-8000-000000000002', 1, '50000000-0000-4000-8000-000000000002', 1, 0);

insert into public.audit_events (
  organization_id, company_id, actor_user_id, event_type, entity_type, entity_id
)
values
  ('10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', 'test.tenant_a', 'company', '20000000-0000-4000-8000-000000000001'),
  ('10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000002', 'test.tenant_b', 'company', '20000000-0000-4000-8000-000000000002');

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

-- Tenant A cannot observe the other tenant's accounting and evidence records.
select is((select count(*)::integer from public.branches where id in ('30000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000002')), 1, 'tenant A reads only its own branches');

select is((select count(*)::integer from public.accounting_periods where id in ('40000000-0000-4000-8000-000000000001', '40000000-0000-4000-8000-000000000002')), 1, 'tenant A reads only its own accounting periods');

select is((select count(*)::integer from public.accounts where id in ('50000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000002')), 1, 'tenant A reads only its own accounts');

select is((select count(*)::integer from public.source_documents where id in ('60000000-0000-4000-8000-000000000001', '60000000-0000-4000-8000-000000000002')), 1, 'tenant A reads only its own source documents');

select is((select count(*)::integer from public.journal_entries where id in ('70000000-0000-4000-8000-000000000001', '70000000-0000-4000-8000-000000000002')), 1, 'tenant A reads only its own journal entries');

select is((select count(*)::integer from public.journal_entry_lines where id in ('80000000-0000-4000-8000-000000000001', '80000000-0000-4000-8000-000000000002')), 1, 'tenant A reads only its own journal entry lines');

select is((select count(*)::integer from public.audit_events where event_type in ('test.tenant_a', 'test.tenant_b')), 1, 'tenant A reads only its own audit events');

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


-- Tenant B cannot observe the other tenant's accounting and evidence records.
select is((select count(*)::integer from public.branches where id in ('30000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000002')), 1, 'tenant B reads only its own branches');

select is((select count(*)::integer from public.accounting_periods where id in ('40000000-0000-4000-8000-000000000001', '40000000-0000-4000-8000-000000000002')), 1, 'tenant B reads only its own accounting periods');

select is((select count(*)::integer from public.accounts where id in ('50000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000002')), 1, 'tenant B reads only its own accounts');

select is((select count(*)::integer from public.source_documents where id in ('60000000-0000-4000-8000-000000000001', '60000000-0000-4000-8000-000000000002')), 1, 'tenant B reads only its own source documents');

select is((select count(*)::integer from public.journal_entries where id in ('70000000-0000-4000-8000-000000000001', '70000000-0000-4000-8000-000000000002')), 1, 'tenant B reads only its own journal entries');

select is((select count(*)::integer from public.journal_entry_lines where id in ('80000000-0000-4000-8000-000000000001', '80000000-0000-4000-8000-000000000002')), 1, 'tenant B reads only its own journal entry lines');

select is((select count(*)::integer from public.audit_events where event_type in ('test.tenant_a', 'test.tenant_b')), 1, 'tenant B reads only its own audit events');

reset role;
select * from finish();
rollback;
