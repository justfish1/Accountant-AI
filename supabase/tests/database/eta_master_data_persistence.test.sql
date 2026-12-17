begin;
select plan(17);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000041','authenticated','authenticated','eta-map-creator@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000042','authenticated','authenticated','eta-map-approver@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000043','authenticated','authenticated','eta-map-accountant@example.invalid','',now(),now(),now());
insert into public.organizations(id,name) values ('10000000-0000-4000-8000-000000000041','ETA mapping tenant');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-000000000041','00000000-0000-4000-8000-000000000041','admin'),
 ('10000000-0000-4000-8000-000000000041','00000000-0000-4000-8000-000000000042','approver'),
 ('10000000-0000-4000-8000-000000000041','00000000-0000-4000-8000-000000000043','accountant');
insert into public.companies(id,organization_id,legal_name) values
 ('20000000-0000-4000-8000-000000000041','10000000-0000-4000-8000-000000000041','ETA mapping company');

select has_table('public','eta_company_profiles','ETA company profiles table exists');
select has_table('public','eta_partner_mappings','ETA partner mappings table exists');
select has_table('public','eta_item_mappings','ETA item mappings table exists');
select has_table('public','eta_tax_mappings','ETA tax mappings table exists');
select has_table('public','eta_document_schemas','ETA schema version persistence table exists');
select ok((select relrowsecurity from pg_class where oid='public.eta_company_profiles'::regclass),'ETA profile table has RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.eta_partner_mappings'::regclass),'ETA partner mapping table has RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.eta_item_mappings'::regclass),'ETA item mapping table has RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.eta_tax_mappings'::regclass),'ETA tax mapping table has RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.eta_document_schemas'::regclass),'ETA schema table has RLS enabled');
select ok(has_table_privilege('authenticated','public.eta_company_profiles','SELECT'),'authenticated members can read profile rows through RLS');
select ok(not has_table_privilege('authenticated','public.eta_company_profiles','INSERT'),'authenticated users cannot write profiles directly');

insert into public.eta_company_profiles(
 id,organization_id,company_id,branch_code,issuer_type,taxpayer_id,legal_name,taxpayer_activity_code,address,created_by
) values (
 '50000000-0000-4000-8000-000000000041','10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 'BR-01','B','123456789','Example Taxpayer','6201',
 '{"country":"EG","governate":"Cairo","regionCity":"Nasr City","street":"Example St","buildingNumber":"1"}'::jsonb,
 '00000000-0000-4000-8000-000000000041'
);

insert into public.eta_company_profiles(
 id,organization_id,company_id,branch_code,issuer_type,taxpayer_id,legal_name,taxpayer_activity_code,address,created_by
) values (
 '50000000-0000-4000-8000-000000000042','10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 'BR-02','B','123456780','Second Taxpayer','6201','{"country":"EG"}'::jsonb,
 '00000000-0000-4000-8000-000000000041'
);

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000042',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000042","role":"authenticated"}',true);
select is((select status from public.approve_eta_master_data_mapping(
 '20000000-0000-4000-8000-000000000041','company_profile','50000000-0000-4000-8000-000000000041'
)),'approved','independent approver can approve a pending company profile');
select is((select count(*)::integer from public.audit_events where event_type='eta.master_data_mapping.approved'),1,'approval creates an audit event');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000041',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000041","role":"authenticated"}',true);
insert into public.eta_company_profiles(
 id,organization_id,company_id,branch_code,issuer_type,taxpayer_id,legal_name,taxpayer_activity_code,address,created_by
) values (
 '50000000-0000-4000-8000-000000000042','10000000-0000-4000-8000-000000000041','20000000-0000-4000-8000-000000000041',
 'BR-02','B','123456780','Second Taxpayer','6201','{"country":"EG"}'::jsonb,
 '00000000-0000-4000-8000-000000000041'
);
select throws_ok(
 $$select * from public.approve_eta_master_data_mapping('20000000-0000-4000-8000-000000000041','company_profile','50000000-0000-4000-8000-000000000042')$$,
 '42501','Mapping creator cannot approve their own mapping','creator cannot self-approve');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000043',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000043","role":"authenticated"}',true);
select throws_ok(
 $$select * from public.approve_eta_master_data_mapping('20000000-0000-4000-8000-000000000041','company_profile','50000000-0000-4000-8000-000000000042')$$,
 '42501','ETA mapping approval permission required','accountant cannot approve ETA mappings');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000042',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000042","role":"authenticated"}',true);
select throws_ok(
 $$select * from public.approve_eta_master_data_mapping('20000000-0000-4000-8000-000000000041','unknown','50000000-0000-4000-8000-000000000042')$$,
 '22023','Unsupported ETA mapping kind','unknown mapping kind is rejected');

select * from finish();
reset role;
rollback;
