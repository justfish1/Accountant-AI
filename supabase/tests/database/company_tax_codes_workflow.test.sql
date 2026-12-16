begin;
select plan(7);
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at) values
 ('00000000-0000-4000-8000-000000000201','authenticated','authenticated','tax-admin@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000202','authenticated','authenticated','tax-outsider@example.invalid','',now(),now(),now());
insert into public.organizations(id,name) values
 ('10000000-0000-4000-8000-000000000201','Tax tenant A'),
 ('10000000-0000-4000-8000-000000000202','Tax tenant B');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-000000000201','00000000-0000-4000-8000-000000000201','admin'),
 ('10000000-0000-4000-8000-000000000202','00000000-0000-4000-8000-000000000202','owner');
insert into public.companies(id,organization_id,legal_name) values
 ('20000000-0000-4000-8000-000000000201','10000000-0000-4000-8000-000000000201','Tax company A'),
 ('20000000-0000-4000-8000-000000000202','10000000-0000-4000-8000-000000000202','Tax company B');
insert into public.accounts(id,organization_id,company_id,code,name,account_type) values
 ('30000000-0000-4000-8000-000000000201','10000000-0000-4000-8000-000000000201','20000000-0000-4000-8000-000000000201','2200','Output VAT payable','liability'),
 ('30000000-0000-4000-8000-000000000202','10000000-0000-4000-8000-000000000201','20000000-0000-4000-8000-000000000201','1300','Input VAT recoverable','asset'),
 ('30000000-0000-4000-8000-000000000203','10000000-0000-4000-8000-000000000201','20000000-0000-4000-8000-000000000201','4000','Sales','revenue');
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000201',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000201","role":"authenticated"}',true);
select * from public.set_company_tax_code(
 '10000000-0000-4000-8000-000000000201','20000000-0000-4000-8000-000000000201',null,
 'vat_std','Standard VAT','both','standard',14,
 '30000000-0000-4000-8000-000000000201','30000000-0000-4000-8000-000000000202',
 '2026-01-01',null,true);
select is((select count(*)::integer from public.company_tax_codes),1,'accountant can create a company tax code');
select is((select code from public.company_tax_codes limit 1),'VAT_STD','tax code is normalized to uppercase');
select throws_ok(
 $$select * from public.set_company_tax_code(
 '10000000-0000-4000-8000-000000000201','20000000-0000-4000-8000-000000000201',null,
 'VAT_STD','Overlapping Standard VAT','both','standard',14,
 '30000000-0000-4000-8000-000000000201','30000000-0000-4000-8000-000000000202',
 '2026-06-01',null,true)$$,
 '23505','Tax code effective dates cannot overlap','overlapping effective periods for the same code are rejected');
select throws_ok(
 $$select * from public.set_company_tax_code(
 '10000000-0000-4000-8000-000000000201','20000000-0000-4000-8000-000000000201',null,
 'VAT_BAD','Wrong account type','output','standard',14,
 '30000000-0000-4000-8000-000000000202',null,'2026-01-01',null,true)$$,
 '22023','Output tax requires an active same-company liability account','output tax requires a liability account');
select throws_ok(
 $$select * from public.set_company_tax_code(
 '10000000-0000-4000-8000-000000000201','20000000-0000-4000-8000-000000000201',null,
 'VAT_ZERO','Invalid zero rate','both','zero_rated',14,
 '30000000-0000-4000-8000-000000000201','30000000-0000-4000-8000-000000000202',
 '2026-01-01',null,true)$$,
 '22023','Invalid tax code configuration','zero-rated categories cannot have a nonzero rate');
select is((select count(*)::integer from public.audit_events where event_type='tax.tax_code_created'),1,
 'tax code creation is audit logged');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000202',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000202","role":"authenticated"}',true);
select is((select count(*)::integer from public.company_tax_codes),0,'other organization cannot read company tax codes');
select * from finish();
rollback;
