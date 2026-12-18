begin;

select plan(13);

insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values
  ('00000000-0000-4000-8000-000000000071', 'authenticated', 'authenticated', 'journal-accountant@example.invalid', '', now(), now(), now()),
  ('00000000-0000-4000-8000-000000000072', 'authenticated', 'authenticated', 'journal-approver@example.invalid', '', now(), now(), now());

insert into public.organizations (id, name, default_locale)
values ('10000000-0000-4000-8000-000000000071', 'Synthetic Journal Workflow Tenant', 'ar-EG');

insert into public.organization_members (organization_id, user_id, role)
values
  ('10000000-0000-4000-8000-000000000071', '00000000-0000-4000-8000-000000000071', 'owner'),
  ('10000000-0000-4000-8000-000000000071', '00000000-0000-4000-8000-000000000072', 'approver');

insert into public.companies (id, organization_id, legal_name, country_code, base_currency, fiscal_year_start_month)
values ('20000000-0000-4000-8000-000000000071', '10000000-0000-4000-8000-000000000071', 'Synthetic Journal Workflow Company', 'EG', 'EGP', 1);

insert into public.accounting_periods (id, organization_id, company_id, name, starts_on, ends_on, status)
values ('50000000-0000-4000-8000-000000000071', '10000000-0000-4000-8000-000000000071', '20000000-0000-4000-8000-000000000071', 'FY2026', '2026-01-01', '2026-12-31', 'open');

insert into public.accounts (id, organization_id, company_id, code, name, account_type)
values
  ('60000000-0000-4000-8000-000000000071', '10000000-0000-4000-8000-000000000071', '20000000-0000-4000-8000-000000000071', '1000', 'Cash', 'asset'),
  ('60000000-0000-4000-8000-000000000072', '10000000-0000-4000-8000-000000000071', '20000000-0000-4000-8000-000000000071', '4000', 'Sales Revenue', 'revenue');

create temporary table journal_workflow_test_ids (entry_id uuid, reversal_id uuid);
grant select, insert, update on journal_workflow_test_ids to authenticated;
grant select on journal_workflow_test_ids to service_role;

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000071', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000071","role":"authenticated"}', true);

select throws_ok(
  $sql$select * from public.create_journal_draft(
    '10000000-0000-4000-8000-000000000071',
    '20000000-0000-4000-8000-000000000071',
    '50000000-0000-4000-8000-000000000071',
    '2026-06-01',
    'Unbalanced draft',
    jsonb_build_array(
      jsonb_build_object('account_id', '60000000-0000-4000-8000-000000000071', 'debit', 100, 'credit', 0),
      jsonb_build_object('account_id', '60000000-0000-4000-8000-000000000072', 'debit', 0, 'credit', 90)
    )
  )$sql$$,
  '22023',
  'Journal entry must be balanced and non-zero',
  'database rejects unbalanced journal drafts'
);

select throws_ok(
  $sql$select * from public.create_journal_draft(
    '10000000-0000-4000-8000-000000000071',
    '20000000-0000-4000-8000-000000000071',
    '50000000-0000-4000-8000-000000000071',
    '2026-06-01',
    'Over-precision draft',
    jsonb_build_array(
      jsonb_build_object('account_id', '60000000-0000-4000-8000-000000000071', 'debit', 1.00001, 'credit', 0),
      jsonb_build_object('account_id', '60000000-0000-4000-8000-000000000072', 'debit', 0, 'credit', 1.00001)
    )
  )$sql$$,
  '22023',
  'Each journal line must have one positive debit or credit with at most 4 decimals',
  'database rejects amounts beyond four decimal places'
);

select throws_ok(
  $sql$select * from public.create_journal_draft(
    '10000000-0000-4000-8000-000000000071',
    '20000000-0000-4000-8000-000000000071',
    '50000000-0000-4000-8000-000000000071',
    '2026-06-01',
    'Too many lines',
    (select jsonb_agg(jsonb_build_object('account_id', '60000000-0000-4000-8000-000000000071', 'debit', 1, 'credit', 0))
     from generate_series(1, 501))
  )$sql$$,
  '22023',
  'Journal must contain between 2 and 500 lines',
  'database rejects journal drafts with more than 500 lines'
);

insert into journal_workflow_test_ids (entry_id)
select entry_id
from public.create_journal_draft(
  '10000000-0000-4000-8000-000000000071',
  '20000000-0000-4000-8000-000000000071',
  '50000000-0000-4000-8000-000000000071',
  '2026-06-01',
  'Synthetic test transaction',
  jsonb_build_array(
    jsonb_build_object('account_id', '60000000-0000-4000-8000-000000000071', 'debit', 100, 'credit', 0, 'description', 'Cash received'),
    jsonb_build_object('account_id', '60000000-0000-4000-8000-000000000072', 'debit', 0, 'credit', 100, 'description', 'Sales')
  )
);

select throws_ok(
  $$select * from public.approve_journal_entry('20000000-0000-4000-8000-000000000071', (select entry_id from journal_workflow_test_ids))$$,
  '42501',
  'Entry creator cannot approve their own entry',
  'journal creator cannot approve their own draft'
);

select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000072', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000072","role":"authenticated"}', true);

select is(
  (select status from public.approve_journal_entry('20000000-0000-4000-8000-000000000071', (select entry_id from journal_workflow_test_ids))),
  'approved',
  'independent approver can approve a journal draft'
);

select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000071', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000071","role":"authenticated"}', true);

select is(
  (select status from public.post_journal_entry('20000000-0000-4000-8000-000000000071', (select entry_id from journal_workflow_test_ids))),
  'posted',
  'owner can post an independently approved balanced journal'
);

-- The inventory GL-link migration is on a parallel feature branch. Add its
-- nullable link column transactionally when absent so this guard is tested
-- both before and after that branch is integrated.
reset role;
alter table public.inventory_adjustments add column if not exists journal_entry_id uuid;
set local role service_role;
insert into public.inventory_warehouses(
 id,organization_id,company_id,code,name,created_by
) values (
 '90000000-0000-4000-8000-000000000071',
 '10000000-0000-4000-8000-000000000071',
 '20000000-0000-4000-8000-000000000071',
 'WH-REV','Reversal guard test warehouse',
 '00000000-0000-4000-8000-000000000071'
);
insert into public.inventory_adjustments(
 id,organization_id,company_id,warehouse_id,adjustment_number,adjustment_date,reason,status,created_by,journal_entry_id
) values (
 '91000000-0000-4000-8000-000000000071',
 '10000000-0000-4000-8000-000000000071',
 '20000000-0000-4000-8000-000000000071',
 '90000000-0000-4000-8000-000000000071',
 'ADJ-REV-GUARD','2026-06-01','Synthetic reversal guard test','draft',
 '00000000-0000-4000-8000-000000000071',
 (select entry_id from journal_workflow_test_ids)
);
reset role;
set local role authenticated;
select throws_ok(
  $sql$select * from public.create_journal_reversal(
    '20000000-0000-4000-8000-000000000071',
    (select entry_id from journal_workflow_test_ids),
    '50000000-0000-4000-8000-000000000071',
    '2026-06-02',
    'Attempt generic inventory reversal'
  )$sql$$,
  '55000',
  'Journal entry is linked to an operational subledger; use a module-specific reversal workflow',
  'generic reversal is blocked for an inventory adjustment journal'
);
reset role;
delete from public.inventory_adjustments where id='91000000-0000-4000-8000-000000000071';
delete from public.inventory_warehouses where id='90000000-0000-4000-8000-000000000071';
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000071', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000071","role":"authenticated"}', true);

set local role service_role;
select throws_ok(
  $sql$update public.journal_entries set description = 'tampered' where id = (select entry_id from journal_workflow_test_ids)$sql$$,
  '55000',
  'Posted journal entries are immutable',
  'posted journal header cannot be modified even by a privileged database role'
);
select throws_ok(
  $sql$update public.journal_entry_lines set debit = 101, credit = 0 where journal_entry_id = (select entry_id from journal_workflow_test_ids) and line_number = 1$sql$$,
  '55000',
  'Lines of posted journal entries are immutable',
  'posted journal lines cannot be modified even by a privileged database role'
);

reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000071', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000071","role":"authenticated"}', true);

update journal_workflow_test_ids
set reversal_id = (
  select entry_id from public.create_journal_reversal(
    '20000000-0000-4000-8000-000000000071',
    (select entry_id from journal_workflow_test_ids),
    '50000000-0000-4000-8000-000000000071',
    '2026-06-02',
    'Synthetic reversal test'
  )
);

select ok(
  exists (
    select 1
    from public.journal_entries r
    join journal_workflow_test_ids t on t.reversal_id = r.id
    where r.reversal_of_entry_id = t.entry_id
      and r.status = 'draft'
      and (select count(*) from public.journal_entry_lines l where l.journal_entry_id = r.id) = 2
      and (select sum(l.debit) from public.journal_entry_lines l where l.journal_entry_id = r.id) = 100
      and (select sum(l.credit) from public.journal_entry_lines l where l.journal_entry_id = r.id) = 100
      and exists (
        select 1 from public.journal_entry_lines l
        where l.journal_entry_id = r.id
          and l.account_id = '60000000-0000-4000-8000-000000000071'
          and l.debit = 0 and l.credit = 100
      )
      and exists (
        select 1 from public.journal_entry_lines l
        where l.journal_entry_id = r.id
          and l.account_id = '60000000-0000-4000-8000-000000000072'
          and l.debit = 100 and l.credit = 0
      )
  ),
  'reversal is a balanced linked draft with debit and credit sides swapped'
);

select throws_ok(
  $$select * from public.create_journal_reversal(
    '20000000-0000-4000-8000-000000000071',
    (select entry_id from journal_workflow_test_ids),
    '50000000-0000-4000-8000-000000000071',
    '2026-06-03',
    'Second reversal attempt'
  )$$,
  '23505',
  'Journal entry has already been reversed',
  'a posted original cannot be reversed twice'
);

select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000072', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000072","role":"authenticated"}', true);

select public.approve_journal_entry('20000000-0000-4000-8000-000000000071', (select reversal_id from journal_workflow_test_ids));

select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000071', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000071","role":"authenticated"}', true);

select is(
  (select status from public.post_journal_entry('20000000-0000-4000-8000-000000000071', (select reversal_id from journal_workflow_test_ids))),
  'posted',
  'reversal draft follows the same independent approval and posting controls'
);

select ok(
  (select status = 'posted' from public.journal_entries where id = (select entry_id from journal_workflow_test_ids))
  and (select status = 'posted' from public.journal_entries where id = (select reversal_id from journal_workflow_test_ids)),
  'original posted entry remains unchanged and its linked reversal is separately posted'
);

reset role;
select * from finish();
rollback;
