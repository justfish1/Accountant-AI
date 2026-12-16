begin;

select plan(6);

insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values
  ('00000000-0000-4000-8000-000000000091', 'authenticated', 'authenticated', 'period-owner@example.invalid', '', now(), now(), now()),
  ('00000000-0000-4000-8000-000000000092', 'authenticated', 'authenticated', 'period-accountant@example.invalid', '', now(), now(), now());

insert into public.organizations (id, name, default_locale)
values ('10000000-0000-4000-8000-000000000091', 'Synthetic Period Control Tenant', 'ar-EG');

insert into public.organization_members (organization_id, user_id, role)
values
  ('10000000-0000-4000-8000-000000000091', '00000000-0000-4000-8000-000000000091', 'owner'),
  ('10000000-0000-4000-8000-000000000091', '00000000-0000-4000-8000-000000000092', 'accountant');

insert into public.companies (id, organization_id, legal_name, country_code, base_currency, fiscal_year_start_month)
values ('20000000-0000-4000-8000-000000000091', '10000000-0000-4000-8000-000000000091', 'Synthetic Period Control Company', 'EG', 'EGP', 1);

insert into public.accounting_periods (id, organization_id, company_id, name, starts_on, ends_on, status)
values ('50000000-0000-4000-8000-000000000091', '10000000-0000-4000-8000-000000000091', '20000000-0000-4000-8000-000000000091', 'FY2026', '2026-01-01', '2026-12-31', 'open');

insert into public.journal_entries (
  id, organization_id, company_id, period_id, entry_number, entry_date, description, status, created_by
)
values (
  '70000000-0000-4000-8000-000000000091',
  '10000000-0000-4000-8000-000000000091',
  '20000000-0000-4000-8000-000000000091',
  '50000000-0000-4000-8000-000000000091',
  1, '2026-06-01', 'Synthetic unresolved draft', 'draft',
  '00000000-0000-4000-8000-000000000091'
);

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000092', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000092","role":"authenticated"}', true);

select throws_ok(
  $$select * from public.close_accounting_period('20000000-0000-4000-8000-000000000091', '50000000-0000-4000-8000-000000000091')$$,
  '42501',
  'Organization administrator access required',
  'accountant cannot close an accounting period'
);

select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000091', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000091","role":"authenticated"}', true);

select throws_ok(
  $$select * from public.close_accounting_period('20000000-0000-4000-8000-000000000091', '50000000-0000-4000-8000-000000000091')$$,
  '55000',
  'All draft and approved journal entries must be resolved before closing',
  'owner cannot close a period with unresolved draft entries'
);

reset role;
delete from public.journal_entries where id = '70000000-0000-4000-8000-000000000091';

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000091', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000091","role":"authenticated"}', true);

select is(
  (select status from public.close_accounting_period('20000000-0000-4000-8000-000000000091', '50000000-0000-4000-8000-000000000091')),
  'closed',
  'owner can close a period after all drafts are resolved'
);

select throws_ok(
  $$select * from public.reopen_accounting_period('20000000-0000-4000-8000-000000000091', '50000000-0000-4000-8000-000000000091', 'too short')$$,
  '22023',
  'A reason between 10 and 500 characters is required',
  'reopening requires a meaningful reason'
);

select is(
  (select status from public.reopen_accounting_period('20000000-0000-4000-8000-000000000091', '50000000-0000-4000-8000-000000000091', 'Approved correction after review')),
  'open',
  'owner can reopen a closed period with an audited reason'
);

select is(
  (select count(*)::integer from public.audit_events
   where organization_id = '10000000-0000-4000-8000-000000000091'
     and event_type in ('accounting_period.closed', 'accounting_period.reopened')),
  2,
  'period close and reopen each create an audit event'
);

reset role;
select * from finish();
rollback;
