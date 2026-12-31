begin;
select plan(24);
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at) values
('00000000-0000-4000-8000-000000000091','authenticated','authenticated','asset-admin@example.invalid','',now(),now(),now()),
('00000000-0000-4000-8000-000000000092','authenticated','authenticated','asset-approver@example.invalid','',now(),now(),now()),
('00000000-0000-4000-8000-000000000093','authenticated','authenticated','asset-outsider@example.invalid','',now(),now(),now());
insert into public.organizations(id,name) values
('10000000-0000-4000-8000-000000000091','Asset tenant A'),
('10000000-0000-4000-8000-000000000092','Asset tenant B');
insert into public.organization_members(organization_id,user_id,role) values
('10000000-0000-4000-8000-000000000091','00000000-0000-4000-8000-000000000091','admin'),
('10000000-0000-4000-8000-000000000091','00000000-0000-4000-8000-000000000092','approver'),
('10000000-0000-4000-8000-000000000092','00000000-0000-4000-8000-000000000093','owner');
insert into public.companies(id,organization_id,legal_name) values
('20000000-0000-4000-8000-000000000091','10000000-0000-4000-8000-000000000091','Asset company A'),
('20000000-0000-4000-8000-000000000092','10000000-0000-4000-8000-000000000092','Asset company B');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status) values
('25000000-0000-4000-8000-000000000091','10000000-0000-4000-8000-000000000091','20000000-0000-4000-8000-000000000091','FY 2026','2026-01-01','2026-12-31','open');
insert into public.accounts(id,organization_id,company_id,code,name,account_type) values
('30000000-0000-4000-8000-000000000091','10000000-0000-4000-8000-000000000091','20000000-0000-4000-8000-000000000091','1000','Cash','asset'),
('30000000-0000-4000-8000-000000000092','10000000-0000-4000-8000-000000000091','20000000-0000-4000-8000-000000000091','1500','Fixed assets','asset'),
('30000000-0000-4000-8000-000000000093','10000000-0000-4000-8000-000000000091','20000000-0000-4000-8000-000000000091','1590','Accumulated depreciation','asset'),
('30000000-0000-4000-8000-000000000094','10000000-0000-4000-8000-000000000091','20000000-0000-4000-8000-000000000091','6100','Depreciation expense','expense');
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000091',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000091","role":"authenticated"}',true);

select set_config('test.acquisition_journal_id',(select entry_id::text from public.create_journal_draft(
 '10000000-0000-4000-8000-000000000091','20000000-0000-4000-8000-000000000091',
 '25000000-0000-4000-8000-000000000091','2026-01-10','Fixed asset acquisition',
 pg_catalog.jsonb_build_array(
 pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000092','debit','1000','credit','0','description','Machine acquisition'),
 pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000091','debit','0','credit','1000','description','Cash payment')))),true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000092',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000092","role":"authenticated"}',true);
select * from public.approve_journal_entry('20000000-0000-4000-8000-000000000091',current_setting('test.acquisition_journal_id')::uuid);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000091',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000091","role":"authenticated"}',true);
select * from public.post_journal_entry('20000000-0000-4000-8000-000000000091',current_setting('test.acquisition_journal_id')::uuid);
select is((select status from public.journal_entries where id=current_setting('test.acquisition_journal_id')::uuid),'posted','acquisition journal must be posted first');

select set_config('test.asset_id',(select asset_id::text from public.create_fixed_asset(
 '10000000-0000-4000-8000-000000000091','20000000-0000-4000-8000-000000000091',
 'FA-001','Production machine','2026-01-10','2026-01-15',1000,100,10,
 '30000000-0000-4000-8000-000000000092','30000000-0000-4000-8000-000000000093',
 '30000000-0000-4000-8000-000000000094',current_setting('test.acquisition_journal_id')::uuid)),true);
select is((select status from public.fixed_assets where id=current_setting('test.asset_id')::uuid),'active','asset is registered');
select is((select net_book_value from public.fixed_asset_balances where asset_id=current_setting('test.asset_id')::uuid),1000::numeric,'initial net book value equals acquisition cost');
select throws_ok(
 $$select * from public.create_journal_reversal(
 '20000000-0000-4000-8000-000000000091',current_setting('test.acquisition_journal_id')::uuid,
 '25000000-0000-4000-8000-000000000091','2026-02-01','Attempt to reverse fixed asset acquisition')$$,
 '55000','Journal is linked to the fixed-asset subledger; use a controlled disposal or correction workflow',
 'fixed asset acquisition journal cannot be reversed behind the asset register');

select throws_ok(
 $$select * from public.create_fixed_asset_depreciation_run('20000000-0000-4000-8000-000000000091','2026-01-01')$$,
 '22023','No fixed assets are eligible for depreciation in this month','depreciation starts after placed-in-service month');
select throws_ok(
 $$select * from public.create_fixed_asset(
 '10000000-0000-4000-8000-000000000091','20000000-0000-4000-8000-000000000091',
 'FA-OVER','Duplicate source value','2026-01-10','2026-01-15',1,0,10,
 '30000000-0000-4000-8000-000000000092','30000000-0000-4000-8000-000000000093',
 '30000000-0000-4000-8000-000000000094',current_setting('test.acquisition_journal_id')::uuid)$$,
 '22023','Registered asset cost cannot exceed the posted acquisition journal debit','asset cost cannot overrun its source journal');

select set_config('test.run_id',(select run_id::text from public.create_fixed_asset_depreciation_run(
 '20000000-0000-4000-8000-000000000091','2026-02-01')),true);
select set_config('test.depreciation_journal_id',(select journal_entry_id::text from public.fixed_asset_depreciation_runs where id=current_setting('test.run_id')::uuid),true);
select is((select status from public.fixed_asset_depreciation_runs where id=current_setting('test.run_id')::uuid),'draft','depreciation run is draft');
select is((select depreciation_amount from public.fixed_asset_depreciation_lines where run_id=current_setting('test.run_id')::uuid and asset_id=current_setting('test.asset_id')::uuid),90::numeric,'straight-line monthly depreciation is 90');
select is((select sum(debit) from public.journal_entry_lines where journal_entry_id=current_setting('test.depreciation_journal_id')::uuid and account_id='30000000-0000-4000-8000-000000000094'),90::numeric,'depreciation journal debits expense');
select is((select sum(credit) from public.journal_entry_lines where journal_entry_id=current_setting('test.depreciation_journal_id')::uuid and account_id='30000000-0000-4000-8000-000000000093'),90::numeric,'depreciation journal credits accumulated depreciation');
select is((select accumulated_depreciation from public.fixed_asset_balances where asset_id=current_setting('test.asset_id')::uuid),0::numeric,'draft run does not update asset balances');
select throws_ok(
 $$select * from public.post_fixed_asset_depreciation_run('20000000-0000-4000-8000-000000000091',current_setting('test.run_id')::uuid)$$,
 '22023','Linked depreciation journal must be posted before asset balances update','depreciation subledger waits for posted journal');
select throws_ok(
 $$select * from public.create_fixed_asset_depreciation_run('20000000-0000-4000-8000-000000000091','2026-03-01')$$,
 '55000','Post the existing depreciation run before creating another run','pending depreciation run serializes later months');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000092',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000092","role":"authenticated"}',true);
select * from public.approve_journal_entry('20000000-0000-4000-8000-000000000091',current_setting('test.depreciation_journal_id')::uuid);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000091',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000091","role":"authenticated"}',true);
select * from public.post_journal_entry('20000000-0000-4000-8000-000000000091',current_setting('test.depreciation_journal_id')::uuid);
select is((select status from public.post_fixed_asset_depreciation_run('20000000-0000-4000-8000-000000000091',current_setting('test.run_id')::uuid)),'posted','run posts after journal posting');
select is((select accumulated_depreciation from public.fixed_asset_balances where asset_id=current_setting('test.asset_id')::uuid),90::numeric,'posted depreciation updates accumulated depreciation');
select is((select net_book_value from public.fixed_asset_balances where asset_id=current_setting('test.asset_id')::uuid),910::numeric,'posted depreciation reduces net book value');
select is((select remaining_depreciable_base from public.fixed_asset_balances where asset_id=current_setting('test.asset_id')::uuid),810::numeric,'depreciation preserves residual value floor');
select throws_ok(
 $$select * from public.create_journal_reversal(
 '20000000-0000-4000-8000-000000000091',current_setting('test.depreciation_journal_id')::uuid,
 '25000000-0000-4000-8000-000000000091','2026-03-01','Attempt to reverse depreciation')$$,
 '55000','Journal is linked to the fixed-asset subledger; use a controlled disposal or correction workflow',
 'posted depreciation journal cannot be reversed without a subledger correction');

select set_config('test.second_run_id',(select run_id::text from public.create_fixed_asset_depreciation_run(
 '20000000-0000-4000-8000-000000000091','2026-03-01')),true);
select set_config('test.second_journal_id',(select journal_entry_id::text from public.fixed_asset_depreciation_runs where id=current_setting('test.second_run_id')::uuid),true);
select is((select depreciation_amount from public.fixed_asset_depreciation_lines where run_id=current_setting('test.second_run_id')::uuid and asset_id=current_setting('test.asset_id')::uuid),90::numeric,'next month depreciation continues on schedule');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000092',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000092","role":"authenticated"}',true);
select * from public.approve_journal_entry('20000000-0000-4000-8000-000000000091',current_setting('test.second_journal_id')::uuid);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000091',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000091","role":"authenticated"}',true);
select * from public.post_journal_entry('20000000-0000-4000-8000-000000000091',current_setting('test.second_journal_id')::uuid);
select * from public.post_fixed_asset_depreciation_run('20000000-0000-4000-8000-000000000091',current_setting('test.second_run_id')::uuid);
select is((select accumulated_depreciation from public.fixed_asset_balances where asset_id=current_setting('test.asset_id')::uuid),180::numeric,'second month increases accumulated depreciation');
select is((select net_book_value from public.fixed_asset_balances where asset_id=current_setting('test.asset_id')::uuid),820::numeric,'second month reduces net book value');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000093',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000093","role":"authenticated"}',true);
select is((select count(*)::integer from public.fixed_assets),0,'other tenant cannot read fixed assets');
select is((select count(*)::integer from public.fixed_asset_balances),0,'other tenant cannot read fixed asset balances');
select throws_ok(
 $$select * from public.create_fixed_asset(
 '10000000-0000-4000-8000-000000000091','20000000-0000-4000-8000-000000000091',
 'FA-X','Cross tenant','2026-01-10','2026-01-15',100,0,10,
 '30000000-0000-4000-8000-000000000092','30000000-0000-4000-8000-000000000093',
 '30000000-0000-4000-8000-000000000094',current_setting('test.acquisition_journal_id')::uuid)$$,
 '42501','Fixed asset management permission required','other tenant cannot register fixed assets');
select * from finish();
reset role;
rollback;
