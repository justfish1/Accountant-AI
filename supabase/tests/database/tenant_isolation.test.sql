begin;

select plan(6);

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

reset role;
select * from finish();
rollback;
