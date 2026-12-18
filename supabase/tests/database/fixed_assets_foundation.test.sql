begin;
select plan(50);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000081','authenticated','authenticated','asset-admin@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000082','authenticated','authenticated','asset-approver@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000083','authenticated','authenticated','asset-other@example.invalid','',now(),now(),now());
insert into public.organizations(id,name) values
 ('10000000-0000-4000-8000-000000000081','Fixed asset tenant A'),
 ('10000000-0000-4000-8000-000000000082','Fixed asset tenant B');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-000000000081','00000000-0000-4000-8000-000000000081','admin'),
 ('10000000-0000-4000-8000-000000000081','00000000-0000-4000-8000-000000000082','approver'),
 ('10000000-0000-4000-8000-000000000082','00000000-0000-4000-8000-000000000083','owner');
insert into public.companies(id,organization_id,legal_name)
values ('20000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081','Fixed asset company A'),
       ('20000000-0000-4000-8000-000000000082','10000000-0000-4000-8000-000000000082','Fixed asset company B');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status)
values ('25000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000082','20000000-0000-4000-8000-000000000082','FY 2026','2026-01-01','2026-12-31','open'),
       ('25000000-0000-4000-8000-000000000082','10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081','FY 2027','2027-01-01','2027-12-31','closed'),
       ('25000000-0000-4000-8000-000000000083','10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081','December 2026','2026-12-01','2026-12-31','open'),
       ('25000000-0000-4000-8000-000000000084','10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081','January 2027','2027-01-01','2027-01-31','open');
insert into public.accounts(id,organization_id,company_id,code,name,account_type)
values
 ('30000000-0000-4000-8000-000000000091','10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081','6100','Depreciation expense','expense'),
 ('30000000-0000-4000-8000-000000000092','10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081','1590','Accumulated depreciation','asset');

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);

select throws_ok(
 $$select * from public.create_fixed_asset(
 '10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081',
 'FA-BAD','Bad mapping','2026-01-01','2026-01-01',1000,0,12,
 '30000000-0000-4000-8000-000000000092','30000000-0000-4000-8000-000000000092')$$,
 '22023','Depreciation accounts must be active same-company expense and asset accounts',
 'fixed assets reject invalid depreciation account classifications');
select set_config('test.asset_id',(select asset_id::text from public.create_fixed_asset(
 '10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081',
 'FA-001','Office equipment','2026-01-01','2026-01-01',12000,1200,12,'30000000-0000-4000-8000-000000000091','30000000-0000-4000-8000-000000000092')),true);
select is((select status from public.fixed_assets where id=current_setting('test.asset_id')::uuid),'draft',
 'new fixed asset starts as a draft');
select throws_ok(
 $$select * from public.approve_fixed_asset('20000000-0000-4000-8000-000000000081',current_setting('test.asset_id')::uuid)$$,
 '42501','Fixed asset creator cannot approve their own asset',
 'fixed asset creator cannot self-approve');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
select is((select status from public.approve_fixed_asset(
 '20000000-0000-4000-8000-000000000081',current_setting('test.asset_id')::uuid)),'active',
 'independent approver activates the asset');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000083',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000083","role":"authenticated"}',true);
select throws_ok(
 $sql$select * from public.create_fixed_asset_depreciation_run(
 '10000000-0000-4000-8000-000000000082','20000000-0000-4000-8000-000000000082',
 '25000000-0000-4000-8000-000000000081','DEP-ANNUAL-REJECT','2026-12-31')$sql$,
 '22023','Depreciation runs require a single calendar-month period and its final date',
 'annual accounting period cannot be used for one monthly depreciation installment'
);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);
select set_config('test.midmonth_asset_id',(select asset_id::text from public.create_fixed_asset(
 '10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081',
 'FA-002','Mid-month office equipment','2026-12-15','2026-12-15',2400,0,12,
 '30000000-0000-4000-8000-000000000091','30000000-0000-4000-8000-000000000092')),true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
select * from public.approve_fixed_asset('20000000-0000-4000-8000-000000000081',current_setting('test.midmonth_asset_id')::uuid);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);
select set_config('test.run_id',(select run_id::text from public.create_fixed_asset_depreciation_run(
 '10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081',
 '25000000-0000-4000-8000-000000000083','DEP-2026-12','2026-12-31')),true);
select is((select status from public.fixed_asset_depreciation_runs where id=current_setting('test.run_id')::uuid),'draft',
 'depreciation run is created as a draft');
select is((select depreciation_amount from public.fixed_asset_depreciation_run_lines where run_id=current_setting('test.run_id')::uuid),900::numeric,
 'straight-line monthly depreciation respects residual value and useful life');
select ok(not exists(select 1 from public.fixed_asset_depreciation_run_lines
 where run_id=current_setting('test.run_id')::uuid and asset_id=current_setting('test.midmonth_asset_id')::uuid),
 'asset placed in service mid-month is deferred to the first full month');
select is((select accumulated_depreciation from public.fixed_assets where id=current_setting('test.asset_id')::uuid),0::numeric,
 'draft depreciation does not change the asset book balance');

select throws_ok(
 $$select * from public.approve_fixed_asset_depreciation_run('20000000-0000-4000-8000-000000000081',current_setting('test.run_id')::uuid)$$,
 '42501','Depreciation run creator cannot approve their own run',
 'depreciation run creator cannot self-approve');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
select is((select status from public.approve_fixed_asset_depreciation_run(
 '20000000-0000-4000-8000-000000000081',current_setting('test.run_id')::uuid)),'approved',
 'separate approver approves depreciation run');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);
select throws_ok(
 $$select * from public.post_fixed_asset_depreciation_run('20000000-0000-4000-8000-000000000081',current_setting('test.run_id')::uuid)$$,
 '22023','Linked depreciation journal must be posted before the asset subledger run',
 'asset subledger cannot post before its linked general-ledger journal');
select set_config('test.journal_id',(select journal_entry_id::text from public.create_fixed_asset_depreciation_journal(
 '20000000-0000-4000-8000-000000000081',current_setting('test.run_id')::uuid)),true);
select is((select status from public.journal_entries where id=current_setting('test.journal_id')::uuid),'draft',
 'depreciation workflow creates a journal draft, not an auto-posted entry');
select is((select sum(debit) from public.journal_entry_lines where journal_entry_id=current_setting('test.journal_id')::uuid),
 (select sum(credit) from public.journal_entry_lines where journal_entry_id=current_setting('test.journal_id')::uuid),
 'depreciation journal draft is balanced');
select throws_ok(
 $$select * from public.post_fixed_asset_depreciation_run('20000000-0000-4000-8000-000000000081',current_setting('test.run_id')::uuid)$$,
 '22023','Linked depreciation journal must be posted before the asset subledger run',
 'asset subledger remains blocked while the general-ledger journal is only a draft');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
select * from public.approve_journal_entry('20000000-0000-4000-8000-000000000081',current_setting('test.journal_id')::uuid);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);
select * from public.post_journal_entry('20000000-0000-4000-8000-000000000081',current_setting('test.journal_id')::uuid);
select is((select status from public.post_fixed_asset_depreciation_run(
 '20000000-0000-4000-8000-000000000081',current_setting('test.run_id')::uuid)),'posted',
 'depreciation subledger posts only after its linked GL journal posts');
select is((select accumulated_depreciation from public.fixed_assets where id=current_setting('test.asset_id')::uuid),900::numeric,
 'posted depreciation updates accumulated depreciation');

set local role service_role;
select throws_ok(
 $$update public.fixed_assets set acquisition_cost=13000 where id=current_setting('test.asset_id')::uuid$$,
 '55000','Approved fixed asset master data is immutable',
 'approved fixed asset master data cannot be altered');
select throws_ok(
 $$update public.fixed_asset_depreciation_runs set run_number='TAMPERED' where id=current_setting('test.run_id')::uuid$$,
 '55000','Posted depreciation runs are immutable except for a verified module reversal',
 'posted depreciation run metadata cannot be altered');
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);

select throws_ok(
 $dupe$select * from public.create_fixed_asset_depreciation_run(
 '10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081',
 '25000000-0000-4000-8000-000000000083','DEP-DUP','2026-12-31')$dupe$,
 '23505',null,
 'only one depreciation run can be recorded for an accounting period');
select throws_ok(
 $$select * from public.create_fixed_asset_depreciation_run(
 '10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081',
 '25000000-0000-4000-8000-000000000082','DEP-CLOSED','2027-12-31')$$,
 '22023','Depreciation date must be within an open accounting period',
 'depreciation cannot be created in a closed period');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000083',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000083","role":"authenticated"}',true);
select is((select count(*)::integer from public.fixed_assets),0,
 'another tenant cannot read this company fixed assets');


select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);
select throws_ok(
 $sql$select * from public.create_journal_reversal(
 '20000000-0000-4000-8000-000000000081',current_setting('test.journal_id')::uuid,
 '25000000-0000-4000-8000-000000000083','2026-12-31','Attempt generic depreciation reversal'
 )$sql$,
 '55000',
 'Journal entry is linked to an operational subledger; use a module-specific reversal workflow',
 'generic reversal is blocked for a fixed-asset depreciation journal'
);



-- A later depreciation run on the same asset must be reversed first.
select set_config('test.jan_run_id',(select run_id::text from public.create_fixed_asset_depreciation_run(
 '10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081',
 '25000000-0000-4000-8000-000000000084','DEP-2027-01','2027-01-31')),true);
select is((select status from public.fixed_asset_depreciation_runs where id=current_setting('test.jan_run_id')::uuid),
 'draft','next-month depreciation run is created');
select is((select depreciation_amount from public.fixed_asset_depreciation_run_lines where run_id=current_setting('test.jan_run_id')::uuid
 and asset_id=current_setting('test.asset_id')::uuid),
 900::numeric,'next-month depreciation uses the same straight-line installment for the target asset');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
select is((select status from public.approve_fixed_asset_depreciation_run(
 '20000000-0000-4000-8000-000000000081',current_setting('test.jan_run_id')::uuid)),
 'approved','independent approver approves the later depreciation run');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);
select set_config('test.jan_journal_id',(select journal_entry_id::text from public.create_fixed_asset_depreciation_journal(
 '20000000-0000-4000-8000-000000000081',current_setting('test.jan_run_id')::uuid)),true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
select * from public.approve_journal_entry('20000000-0000-4000-8000-000000000081',current_setting('test.jan_journal_id')::uuid);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);
select is((select status from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000081',current_setting('test.jan_journal_id')::uuid)),
 'posted','later depreciation journal posts');
select is((select status from public.post_fixed_asset_depreciation_run(
 '20000000-0000-4000-8000-000000000081',current_setting('test.jan_run_id')::uuid)),
 'posted','later depreciation subledger run posts');
select is((select accumulated_depreciation from public.fixed_assets where id=current_setting('test.asset_id')::uuid),
 1800::numeric,'later depreciation adds to accumulated depreciation');
select throws_ok(
 $chron$select * from public.create_fixed_asset_depreciation_reversal(
 '20000000-0000-4000-8000-000000000081',current_setting('test.run_id')::uuid,
 '25000000-0000-4000-8000-000000000084','2027-01-31','Attempt out-of-order December reversal'
 )$chron$,
 '55000','Reverse later depreciation runs for these assets first',
 'earlier depreciation run cannot be reversed while a later run remains posted'
);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);
select set_config('test.jan_reversal_id',(select reversal_journal_entry_id::text
 from public.create_fixed_asset_depreciation_reversal(
 '20000000-0000-4000-8000-000000000081',current_setting('test.jan_run_id')::uuid,
 '25000000-0000-4000-8000-000000000084','2027-01-31','Reverse January depreciation first'
 )),true);
select is((select status from public.journal_entries where id=current_setting('test.jan_reversal_id')::uuid),
 'draft','latest depreciation run can be reversed first');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
select * from public.approve_journal_entry('20000000-0000-4000-8000-000000000081',current_setting('test.jan_reversal_id')::uuid);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);
select is((select status from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000081',current_setting('test.jan_reversal_id')::uuid)),
 'posted','latest depreciation reversal journal posts');
select is((select accumulated_depreciation from public.fixed_assets where id=current_setting('test.asset_id')::uuid),
 900::numeric,'latest reversal restores the prior run closing balance');
select is((select reversed_at is not null from public.fixed_asset_depreciation_runs
 where id=current_setting('test.jan_run_id')::uuid),true,
 'latest depreciation run is marked reversed before reversing the prior run');


select set_config('test.cancelled_reversal_id',(select reversal_journal_entry_id::text
 from public.create_fixed_asset_depreciation_reversal(
  '20000000-0000-4000-8000-000000000081',
  current_setting('test.run_id')::uuid,
  '25000000-0000-4000-8000-000000000083',
  '2026-12-31',
  'Draft reversal to cancel before retry'
  )),true);
select is((select status from public.cancel_fixed_asset_depreciation_reversal(
 '20000000-0000-4000-8000-000000000081',current_setting('test.run_id')::uuid)),
 'cancelled','unposted fixed asset reversal draft can be cancelled');
select is((select count(*)::integer from public.journal_entries
 where id=current_setting('test.cancelled_reversal_id')::uuid),
 0,'cancelled fixed asset reversal journal is deleted');
select ok((select status='posted' and reversed_at is null
 from public.fixed_asset_depreciation_runs where id=current_setting('test.run_id')::uuid)
 and (select accumulated_depreciation=900::numeric
 from public.fixed_assets where id=current_setting('test.asset_id')::uuid),
 'cancelling a draft leaves the depreciation run and asset balance unchanged');
select is((select count(*)::integer from public.audit_events
 where entity_type='fixed_asset_depreciation_run'
  and entity_id=current_setting('test.run_id')::uuid
  and event_type='fixed_asset.depreciation_reversal_draft_cancelled'),
 1,'fixed asset reversal draft cancellation writes one audit event');

select set_config('test.reversal_id',(select reversal_journal_entry_id::text
 from public.create_fixed_asset_depreciation_reversal(
  '20000000-0000-4000-8000-000000000081',
  current_setting('test.run_id')::uuid,
  '25000000-0000-4000-8000-000000000083',
  '2026-12-31',
  'Controlled reversal of December depreciation'
 )),true);
select is((select status from public.journal_entries where id=current_setting('test.reversal_id')::uuid),
 'draft','module reversal creates a draft journal for independent approval');
select is((select sum(debit) from public.journal_entry_lines where journal_entry_id=current_setting('test.reversal_id')::uuid),
 900::numeric,'depreciation reversal journal debits the accumulated depreciation balance');
select is((select sum(credit) from public.journal_entry_lines where journal_entry_id=current_setting('test.reversal_id')::uuid),
 900::numeric,'depreciation reversal journal credits depreciation expense');
select is((select accumulated_depreciation from public.fixed_assets where id=current_setting('test.asset_id')::uuid),
 900::numeric,'asset subledger remains unchanged until reversal journal posts');
select throws_ok(
 $duprev$select * from public.create_fixed_asset_depreciation_reversal(
 '20000000-0000-4000-8000-000000000081',current_setting('test.run_id')::uuid,
 '25000000-0000-4000-8000-000000000083','2026-12-31','Duplicate reversal request'
 )$duprev$,
 '23505','Depreciation run already has a reversal request',
 'duplicate depreciation reversal requests are rejected'
);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
select is((select status from public.approve_journal_entry(
 '20000000-0000-4000-8000-000000000081',current_setting('test.reversal_id')::uuid)),
 'approved','depreciation reversal journal requires independent approval');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);
select is((select status from public.post_journal_entry(
 '20000000-0000-4000-8000-000000000081',current_setting('test.reversal_id')::uuid)),
 'posted','posting the approved reversal journal completes the GL reversal');
select is((select accumulated_depreciation from public.fixed_assets where id=current_setting('test.asset_id')::uuid),
 0::numeric,'posting the reversal journal atomically restores the asset accumulated depreciation');
select is((select reversal_journal_entry_id from public.fixed_asset_depreciation_runs
 where id=current_setting('test.run_id')::uuid),current_setting('test.reversal_id')::uuid,
 'depreciation run records its posted reversal journal');
select ok((select reversed_at is not null and reversed_by='00000000-0000-4000-8000-000000000081'::uuid
 from public.fixed_asset_depreciation_runs where id=current_setting('test.run_id')::uuid),
 'depreciation run is marked reversed only after its GL reversal posts');
select throws_ok(
 $revrev$select * from public.create_journal_reversal(
 '20000000-0000-4000-8000-000000000081',current_setting('test.reversal_id')::uuid,
 '25000000-0000-4000-8000-000000000083','2026-12-31','Attempt generic reversal of depreciation reversal'
 )$revrev$,
 '22023','Only original posted entries can be reversed',
 'generic reversal of a module-specific depreciation reversal is rejected'
);
select is((select count(*)::integer from public.audit_events
 where entity_type='fixed_asset_depreciation_run'
  and entity_id=current_setting('test.run_id')::uuid
  and event_type='fixed_asset.depreciation_run_reversed'),
 1,'completed depreciation reversal writes one audit event');

select * from finish();
reset role;
rollback;
