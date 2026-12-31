begin;
select plan(9);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000061','authenticated','authenticated','eta-write-creator@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000062','authenticated','authenticated','eta-write-editor@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000063','authenticated','authenticated','eta-write-auditor@example.invalid','',now(),now(),now());
insert into public.organizations(id,name) values ('10000000-0000-4000-8000-000000000061','ETA write tenant');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-000000000061','00000000-0000-4000-8000-000000000061','admin'),
 ('10000000-0000-4000-8000-000000000061','00000000-0000-4000-8000-000000000062','accountant'),
 ('10000000-0000-4000-8000-000000000061','00000000-0000-4000-8000-000000000063','auditor');
insert into public.companies(id,organization_id,legal_name) values
 ('20000000-0000-4000-8000-000000000061','10000000-0000-4000-8000-000000000061','ETA write company');

select ok(has_function_privilege('authenticated','public.save_eta_master_data_mapping(uuid,text,jsonb,uuid)','EXECUTE'),
  'authenticated role can execute the guarded mapping RPC');
select ok(not has_table_privilege('authenticated','public.eta_company_profiles','INSERT'),
  'authenticated role cannot bypass the RPC with direct table writes');

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000061',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000061","role":"authenticated"}',true);

select is((select status from public.save_eta_master_data_mapping(
 '20000000-0000-4000-8000-000000000061','company_profile',
 '{"branch_code":"BR-01","issuer_type":"B","taxpayer_id":"123456789","legal_name":"Verified Taxpayer","taxpayer_activity_code":"6201","address":{"country":"EG","street":"Example"}}'::jsonb,null
)),'pending','authorized accountant/admin creates a pending mapping');
select is((select count(*)::integer from public.audit_events where event_type='eta.master_data_mapping.created'),1,
  'mapping creation is audited');

select is((select status from public.save_eta_master_data_mapping(
 '20000000-0000-4000-8000-000000000061','company_profile',
 '{"branch_code":"BR-01","issuer_type":"B","taxpayer_id":"123456789","legal_name":"Updated Taxpayer","taxpayer_activity_code":"6201","address":{"country":"EG","street":"Updated"}}'::jsonb,
 (select id from public.eta_company_profiles where company_id='20000000-0000-4000-8000-000000000061' and branch_code='BR-01')
)),'pending','creator can edit their own pending mapping');
select is((select legal_name from public.eta_company_profiles where company_id='20000000-0000-4000-8000-000000000061' and branch_code='BR-01'),
  'Updated Taxpayer','pending mapping edit persists changed values');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000062',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000062","role":"authenticated"}',true);
select throws_ok(
 $$select * from public.save_eta_master_data_mapping(
 '20000000-0000-4000-8000-000000000061','company_profile',
 '{"branch_code":"BR-01","issuer_type":"B","taxpayer_id":"123456789","legal_name":"Other","taxpayer_activity_code":"6201","address":{"country":"EG"}}'::jsonb,
 (select id from public.eta_company_profiles where company_id='20000000-0000-4000-8000-000000000061' and branch_code='BR-01')
 )$$,
 '42501','Only the mapping creator can edit a pending mapping','another accountant cannot edit someone else pending mapping');

select throws_ok(
 $$select * from public.save_eta_master_data_mapping(
 '20000000-0000-4000-8000-000000000061','company_profile',
 '{"branch_code":"BR-02","issuer_type":"B","taxpayer_id":"123456780","legal_name":"Bad Payload","taxpayer_activity_code":"6201","address":{"country":"EG"},"status":"approved"}'::jsonb,null
 )$$,
 '22023','Invalid company profile fields','client cannot set approval state or inject unknown fields');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000063',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000063","role":"authenticated"}',true);
select throws_ok(
 $$select * from public.save_eta_master_data_mapping(
 '20000000-0000-4000-8000-000000000061','company_profile',
 '{"branch_code":"BR-03","issuer_type":"B","taxpayer_id":"123456781","legal_name":"Auditor","taxpayer_activity_code":"6201","address":{"country":"EG"}}'::jsonb,null
 )$$,
 '42501','ETA mapping edit permission required','auditor cannot create mappings');

select * from finish();
reset role;
rollback;
