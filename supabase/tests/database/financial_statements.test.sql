begin;

select plan(7);

insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values
  ('00000000-0000-4000-8000-000000000111', 'authenticated', 'authenticated', 'statement-accountant@example.invalid', '', now(), now(), now()),
  ('00000000-0000-4000-8000-000000000112', 'authenticated', 'authenticated', 'statement-approver@example.invalid', '', now(), now(), now());

insert into public.organizations (id, name, default_locale)
values ('10000000-0000-4000-8000-000000000111', 'Synthetic Financial Statement Tenant', 'ar-EG');

insert into public.organization_members (organization_id, user_id, role)
values
  ('10000000-0000-4000-8000-000000000111', '00000000-0000-4000-8000-000000000111', 'accountant'),
  ('10000000-0000-4000-8000-000000000111', '00000000-0000-4000-8000-000000000112', 'approver');

insert into public.companies (id, organization_id, legal_name, country_code, base_currency, fiscal_year_start_month)
values ('20000000-0000-4000-8000-000000000111', '10000000-0000-4000-8000-000000000111', 'Synthetic Financial Statement Company', 'EG', 'EGP', 4);

insert into public.accounting_periods (id, organization_id, company_id, name, starts_on, ends_on, status)
values
  ('50000000-0000-4000-8000-000000000111', '10000000-0000-4000-8000-000000000111', '20000000-0000-4000-8000-000000000111', 'FY2025/26', '2025-04-01', '2026-03-31', 'open'),
  ('50000000-0000-4000-8000-000000000112', '10000000-0000-4000-8000-000000000111', '20000000-0000-4000-8000-000000000111', 'FY2026/27', '2026-04-01', '2027-03-31', 'open');

insert into public.accounts (id, organization_id, company_id, code, name, account_type)
values
  ('60000000-0000-4000-8000-000000000111', '10000000-0000-4000-8000-000000000111', '20000000-0000-4000-8000-000000000111', '1000', 'Cash', 'asset'),
  ('60000000-0000-4000-8000-000000000112', '10000000-0000-4000-8000-000000000111', '20000000-0000-4000-8000-000000000111', '4000', 'Sales Revenue', 'revenue'),
  ('60000000-0000-4000-8000-000000000113', '10000000-0000-4000-8000-000000000111', '20000000-0000-4000-8000-000000000111', '6000', 'Rent Expense', 'expense'),
  ('60000000-0000-4000-8000-000000000114', '10000000-0000-4000-8000-000000000111', '20000000-0000-4000-8000-000000000111', '3000', 'Retained Earnings', 'equity');

create temporary table financial_statement_test_ids (
  current_entry_id uuid,
  prior_entry_id uuid,
  closing_entry_id uuid
);
grant select, insert, update on financial_statement_test_ids to authenticated;

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000111', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000111","role":"authenticated"}', true);

insert into financial_statement_test_ids (current_entry_id)
select entry_id
from public.create_journal_draft(
  '10000000-0000-4000-8000-000000000111',
  '20000000-0000-4000-8000-000000000111',
  '50000000-0000-4000-8000-000000000112',
  '2026-06-01',
  'Current year revenue and rent transaction',
  jsonb_build_array(
    jsonb_build_object('account_id', '60000000-0000-4000-8000-000000000111', 'debit', 70, 'credit', 0, 'description', 'Cash'),
    jsonb_build_object('account_id', '60000000-0000-4000-8000-000000000113', 'debit', 30, 'credit', 0, 'description', 'Rent'),
    jsonb_build_object('account_id', '60000000-0000-4000-8000-000000000112', 'debit', 0, 'credit', 100, 'description', 'Sales')
  )
);

select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000112', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000112","role":"authenticated"}', true);
select public.approve_journal_entry('20000000-0000-4000-8000-000000000111', (select current_entry_id from financial_statement_test_ids));

select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000111', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000111","role":"authenticated"}', true);
select public.post_journal_entry('20000000-0000-4000-8000-000000000111', (select current_entry_id from financial_statement_test_ids));

-- Prior-year operating profit is closed to retained earnings.
update financial_statement_test_ids
set prior_entry_id = (
  select entry_id from public.create_journal_draft(
    '10000000-0000-4000-8000-000000000111',
    '20000000-0000-4000-8000-000000000111',
    '50000000-0000-4000-8000-000000000111',
    '2025-06-01',
    'Prior year operating result',
    jsonb_build_array(
      jsonb_build_object('account_id', '60000000-0000-4000-8000-000000000111', 'debit', 30, 'credit', 0),
      jsonb_build_object('account_id', '60000000-0000-4000-8000-000000000113', 'debit', 20, 'credit', 0),
      jsonb_build_object('account_id', '60000000-0000-4000-8000-000000000112', 'debit', 0, 'credit', 50)
    )
  )
);

select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000112', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000112","role":"authenticated"}', true);
select public.approve_journal_entry('20000000-0000-4000-8000-000000000111', (select prior_entry_id from financial_statement_test_ids));

select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000111', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000111","role":"authenticated"}', true);
select public.post_journal_entry('20000000-0000-4000-8000-000000000111', (select prior_entry_id from financial_statement_test_ids));

update financial_statement_test_ids
set closing_entry_id = (
  select entry_id from public.create_journal_draft(
    '10000000-0000-4000-8000-000000000111',
    '20000000-0000-4000-8000-000000000111',
    '50000000-0000-4000-8000-000000000111',
    '2026-03-31',
    'Prior year closing entry',
    jsonb_build_array(
      jsonb_build_object('account_id', '60000000-0000-4000-8000-000000000112', 'debit', 50, 'credit', 0),
      jsonb_build_object('account_id', '60000000-0000-4000-8000-000000000113', 'debit', 0, 'credit', 20),
      jsonb_build_object('account_id', '60000000-0000-4000-8000-000000000114', 'debit', 0, 'credit', 30)
    )
  )
);

select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000112', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000112","role":"authenticated"}', true);
select public.approve_journal_entry('20000000-0000-4000-8000-000000000111', (select closing_entry_id from financial_statement_test_ids));

select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000111', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000111","role":"authenticated"}', true);
select public.post_journal_entry('20000000-0000-4000-8000-000000000111', (select closing_entry_id from financial_statement_test_ids));

-- An unposted current-year draft must not affect any posted-only report.
select * from public.create_journal_draft(
  '10000000-0000-4000-8000-000000000111',
  '20000000-0000-4000-8000-000000000111',
  '50000000-0000-4000-8000-000000000112',
  '2026-06-02',
  'Unposted transaction excluded from reports',
  jsonb_build_array(
    jsonb_build_object('account_id', '60000000-0000-4000-8000-000000000111', 'debit', 900, 'credit', 0),
    jsonb_build_object('account_id', '60000000-0000-4000-8000-000000000112', 'debit', 0, 'credit', 900)
  )
);

select is(
  (select amount from public.get_income_statement('20000000-0000-4000-8000-000000000111', '2026-04-01', '2027-03-31')
   where account_id = '60000000-0000-4000-8000-000000000112'),
  100::numeric,
  'income statement reports current-year posted revenue only'
);

select is(
  (select amount from public.get_income_statement('20000000-0000-4000-8000-000000000111', '2026-04-01', '2027-03-31')
   where account_id = '60000000-0000-4000-8000-000000000113'),
  30::numeric,
  'income statement reports current-year posted expenses only'
);

select is(
  (select amount from public.get_balance_sheet('20000000-0000-4000-8000-000000000111', '2027-03-31')
   where account_id = '60000000-0000-4000-8000-000000000111'),
  100::numeric,
  'balance sheet carries forward cash from prior and current years'
);

select is(
  (select amount from public.get_balance_sheet('20000000-0000-4000-8000-000000000111', '2027-03-31')
   where account_code = 'CURRENT_EARNINGS'),
  70::numeric,
  'balance sheet current earnings are limited to the current fiscal year'
);

select is(
  (select sum(amount) from public.get_balance_sheet('20000000-0000-4000-8000-000000000111', '2027-03-31')
   where account_type in ('liability','equity')),
  100::numeric,
  'balance sheet equity includes prior retained earnings plus current earnings'
);

select is(
  (select sum(total_debit) from public.trial_balance
   where company_id = '20000000-0000-4000-8000-000000000111'),
  200::numeric,
  'trial balance includes posted debit totals only'
);

select is(
  (select sum(total_credit) from public.trial_balance
   where company_id = '20000000-0000-4000-8000-000000000111'),
  200::numeric,
  'trial balance includes posted credit totals only'
);

reset role;
select * from finish();
rollback;
