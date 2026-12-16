begin;
select plan(15);
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at) values
('00000000-0000-4000-8000-000000000101','authenticated','authenticated','cash-admin@example.invalid','',now(),now(),now()),
('00000000-0000-4000-8000-000000000102','authenticated','authenticated','cash-approver@example.invalid','',now(),now(),now()),
('00000000-0000-4000-8000-000000000103','authenticated','authenticated','cash-outsider@example.invalid','',now(),now(),now());
insert into public.organizations(id,name) values
('10000000-0000-4000-8000-000000000101','Cash tenant A'),
('10000000-0000-4000-8000-000000000102','Cash tenant B');
insert into public.organization_members(organization_id,user_id,role) values
('10000000-0000-4000-8000-000000000101','00000000-0000-4000-8000-000000000101','admin'),
('10000000-0000-4000-8000-000000000101','00000000-0000-4000-8000-000000000102','approver'),
('10000000-0000-4000-8000-000000000102','00000000-0000-4000-8000-000000000103','owner');
insert into public.companies(id,organization_id,legal_name) values
('20000000-0000-4000-8000-000000000101','10000000-0000-4000-8000-000000000101','Cash company A'),
('20000000-0000-4000-8000-000000000102','10000000-0000-4000-8000-000000000102','Cash company B');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status) values
('25000000-0000-4000-8000-000000000101','10000000-0000-4000-8000-000000000101','20000000-0000-4000-8000-000000000101','FY 2026','2026-01-01','2026-12-31','open');
insert into public.accounts(id,organization_id,company_id,code,name,account_type) values
('30000000-0000-4000-8000-000000000101','10000000-0000-4000-8000-000000000101','20000000-0000-4000-8000-000000000101','1000','Cash at bank','asset'),
('30000000-0000-4000-8000-000000000102','10000000-0000-4000-8000-000000000101','20000000-0000-4000-8000-000000000101','1010','Cash on hand','asset'),
('30000000-0000-4000-8000-000000000103','10000000-0000-4000-8000-000000000101','20000000-0000-4000-8000-000000000101','4000','Sales revenue','revenue'),
('30000000-0000-4000-8000-000000000104','10000000-0000-4000-8000-000000000101','20000000-0000-4000-8000-000000000101','5000','Operating expense','expense'),
('30000000-0000-4000-8000-000000000105','10000000-0000-4000-8000-000000000101','20000000-0000-4000-8000-000000000101','1500','Equipment','asset'),
('30000000-0000-4000-8000-000000000106','10000000-0000-4000-8000-000000000101','20000000-0000-4000-8000-000000000101','2000','Loan payable','liability'),
('30000000-0000-4000-8000-000000000107','10000000-0000-4000-8000-000000000101','20000000-0000-4000-8000-000000000101','5090','Unclassified cost','expense');
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000101',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000101","role":"authenticated"}',true);
select * from public.set_cash_flow_account_mapping('10000000-0000-4000-8000-000000000101','20000000-0000-4000-8000-000000000101','30000000-0000-4000-8000-000000000101','cash');
select * from public.set_cash_flow_account_mapping('10000000-0000-4000-8000-000000000101','20000000-0000-4000-8000-000000000101','30000000-0000-4000-8000-000000000102','cash');
select * from public.set_cash_flow_account_mapping('10000000-0000-4000-8000-000000000101','20000000-0000-4000-8000-000000000101','30000000-0000-4000-8000-000000000103','operating');
select * from public.set_cash_flow_account_mapping('10000000-0000-4000-8000-000000000101','20000000-0000-4000-8000-000000000101','30000000-0000-4000-8000-000000000104','operating');
select * from public.set_cash_flow_account_mapping('10000000-0000-4000-8000-000000000101','20000000-0000-4000-8000-000000000101','30000000-0000-4000-8000-000000000105','investing');
select * from public.set_cash_flow_account_mapping('10000000-0000-4000-8000-000000000101','20000000-0000-4000-8000-000000000101','30000000-0000-4000-8000-000000000106','financing');
select is((select count(*)::integer from public.cash_flow_account_mappings),6,'cash and counterpart accounts can be classified');
select throws_ok(
 $$select * from public.set_cash_flow_account_mapping('10000000-0000-4000-8000-000000000101','20000000-0000-4000-8000-000000000101','30000000-0000-4000-8000-000000000103','cash')$$,
 '22023','Cash flow accounts must be asset accounts','only asset accounts can be mapped as cash');
select set_config('test.journal_id',(select entry_id::text from public.create_journal_draft(
 '10000000-0000-4000-8000-000000000101','20000000-0000-4000-8000-000000000101',
 '25000000-0000-4000-8000-000000000101','2026-01-15','Mixed cash flow activity',
 pg_catalog.jsonb_build_array(
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000101','debit','1000','credit','0','description','Sales receipt'),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000103','debit','0','credit','1000','description','Sales'),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000104','debit','250','credit','0','description','Operating expense'),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000101','debit','0','credit','250','description','Expense payment'),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000105','debit','500','credit','0','description','Equipment purchase'),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000101','debit','0','credit','500','description','Equipment payment'),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000101','debit','800','credit','0','description','Loan proceeds'),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000106','debit','0','credit','800','description','Loan payable'),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000102','debit','100','credit','0','description','Cash transfer in'),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000101','debit','0','credit','100','description','Cash transfer out'),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000101','debit','50','credit','0','description','Unclassified receipt'),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000107','debit','0','credit','50','description','Unclassified counterpart')))),true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000102',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000102","role":"authenticated"}',true);
select * from public.approve_journal_entry('20000000-0000-4000-8000-000000000101',current_setting('test.journal_id')::uuid);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000101',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000101","role":"authenticated"}',true);
select * from public.post_journal_entry('20000000-0000-4000-8000-000000000101',current_setting('test.journal_id')::uuid);
select set_config('test.offsetting_journal_id',(select entry_id::text from public.create_journal_draft(
 '10000000-0000-4000-8000-000000000101','20000000-0000-4000-8000-000000000101',
 '25000000-0000-4000-8000-000000000101','2026-01-16','Offsetting financing and investing flows',
 pg_catalog.jsonb_build_array(
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000101','debit','500','credit','0','description','Loan proceeds'),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000106','debit','0','credit','500','description','Loan payable'),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000105','debit','500','credit','0','description','Equipment purchase'),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000101','debit','0','credit','500','description','Equipment payment')))),true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000102',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000102","role":"authenticated"}',true);
select * from public.approve_journal_entry('20000000-0000-4000-8000-000000000101',current_setting('test.offsetting_journal_id')::uuid);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000101',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000101","role":"authenticated"}',true);
select * from public.post_journal_entry('20000000-0000-4000-8000-000000000101',current_setting('test.offsetting_journal_id')::uuid);
select is((select count(*)::integer from public.cash_flow_statement),4,'zero-net cash journal still contributes offsetting activity categories');
select set_config('test.unposted_journal_id',(select entry_id::text from public.create_journal_draft(
 '10000000-0000-4000-8000-000000000101','20000000-0000-4000-8000-000000000101',
 '25000000-0000-4000-8000-000000000101','2026-01-20','Approved but unposted cash receipt',
 pg_catalog.jsonb_build_array(
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000101','debit','300','credit','0','description','Unposted receipt'),
  pg_catalog.jsonb_build_object('account_id','30000000-0000-4000-8000-000000000103','debit','0','credit','300','description','Unposted sales')))),true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000102',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000102","role":"authenticated"}',true);
select * from public.approve_journal_entry('20000000-0000-4000-8000-000000000101',current_setting('test.unposted_journal_id')::uuid);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000101',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000101","role":"authenticated"}',true);
select is((select cash_inflows from public.cash_flow_statement where activity='operating'),1000::numeric,'operating cash inflows use posted journals only');
select is((select cash_outflows from public.cash_flow_statement where activity='operating'),250::numeric,'operating cash outflows are classified');
select is((select net_cash_flow from public.cash_flow_statement where activity='operating'),750::numeric,'operating net cash flow equals inflows less outflows');
select is((select net_cash_flow from public.cash_flow_statement where activity='investing'),-1000::numeric,'investing cash flow reflects equipment purchase');
select is((select net_cash_flow from public.cash_flow_statement where activity='financing'),1300::numeric,'financing cash flow reflects loan proceeds');
select is((select net_cash_flow from public.cash_flow_statement where activity='unclassified'),50::numeric,'unmapped counterpart activity remains visible');
select is((select sum(net_cash_flow) from public.cash_flow_statement),1100::numeric,'activity categories reconcile to net cash movement');
select is((select journal_count from public.cash_flow_statement where activity='operating'),1,'approved but unposted journals are excluded');
select is((select journal_count from public.cash_flow_statement where activity='investing'),2,'zero-net journals still contribute to activity counts');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000103',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000103","role":"authenticated"}',true);
select is((select count(*)::integer from public.cash_flow_account_mappings),0,'other tenant cannot read cash flow mappings');
select is((select count(*)::integer from public.cash_flow_statement),0,'other tenant cannot read cash flow report');
select throws_ok(
 $$select * from public.set_cash_flow_account_mapping('10000000-0000-4000-8000-000000000101','20000000-0000-4000-8000-000000000101','30000000-0000-4000-8000-000000000101','cash')$$,
 '42501','Cash flow mapping permission required','other tenant cannot modify cash flow mappings');
select * from finish();
reset role;
rollback;
