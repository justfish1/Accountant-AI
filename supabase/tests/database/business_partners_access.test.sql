begin;
select plan(8);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000011','authenticated','authenticated','bp-accountant@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000012','authenticated','authenticated','bp-auditor@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000013','authenticated','authenticated','bp-outsider@example.invalid','',now(),now(),now());

insert into public.organizations(id,name,default_locale)
values
 ('10000000-0000-4000-8000-000000000011','Business Partner Tenant A','ar-EG'),
 ('10000000-0000-4000-8000-000000000012','Business Partner Tenant B','ar-EG');
insert into public.organization_members(organization_id,user_id,role)
values
 ('10000000-0000-4000-8000-000000000011','00000000-0000-4000-8000-000000000011','accountant'),
 ('10000000-0000-4000-8000-000000000011','00000000-0000-4000-8000-000000000012','auditor'),
 ('10000000-0000-4000-8000-000000000012','00000000-0000-4000-8000-000000000013','owner');
insert into public.companies(id,organization_id,legal_name,country_code,base_currency,fiscal_year_start_month)
values
 ('20000000-0000-4000-8000-000000000011','10000000-0000-4000-8000-000000000011','BP Tenant A Co','EG','EGP',1),
 ('20000000-0000-4000-8000-000000000012','10000000-0000-4000-8000-000000000012','BP Tenant B Co','EG','EGP',1);

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000011',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000011","role":"authenticated"}',true);

select is(
 (select count(*)::integer from public.create_business_partner(
  '10000000-0000-4000-8000-000000000011','20000000-0000-4000-8000-000000000011',
  'C-001','customer','Synthetic Customer',null,null,'accounts@example.invalid',null,null,'EGP',30,5000
 )),
 1,'accounting member can create a valid customer through the RPC'
);
select is(
 (select count(*)::integer from public.business_partners where company_id='20000000-0000-4000-8000-000000000011'),
 1,'created partner is visible to its tenant'
);
select is(
 (select count(*)::integer from public.audit_events where organization_id='10000000-0000-4000-8000-000000000011' and event_type='business_partner.created'),
 1,'partner creation appends an audit event'
);
select is(
 (select count(*)::integer from public.business_partners where company_id='20000000-0000-4000-8000-000000000012'),
 0,'accountant cannot see another tenant partner records'
);
select throws_ok(
 $$select * from public.create_business_partner(
 '10000000-0000-4000-8000-000000000012','20000000-0000-4000-8000-000000000012',
 'C-X','customer','Cross Tenant Attempt',null,null,null,null,null,'EGP',0,0
 )$$,
 '42501','Accounting member access required',
 'tenant member cannot create partner in another organization'
);

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000012',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000012","role":"authenticated"}',true);
select throws_ok(
 $$select * from public.create_business_partner(
 '10000000-0000-4000-8000-000000000011','20000000-0000-4000-8000-000000000011',
 'S-001','supplier','Auditor Attempt',null,null,null,null,null,'EGP',0,0
 )$$,
 '42501','Accounting member access required',
 'auditor cannot create business partner master data'
);

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000011',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000011","role":"authenticated"}',true);
select throws_ok(
 $$select * from public.create_business_partner(
 '10000000-0000-4000-8000-000000000011','20000000-0000-4000-8000-000000000011',
 'C-001','customer','Duplicate Customer',null,null,null,null,null,'EGP',0,0
 )$$,
 '23505',
 'duplicate key value violates unique constraint "business_partners_company_id_partner_code_key"',
 'duplicate partner code within one company is rejected'
);
select throws_ok(
 $$select * from public.create_business_partner(
 '10000000-0000-4000-8000-000000000011','20000000-0000-4000-8000-000000000011',
 'C-002','customer','Invalid Credit',null,null,null,null,null,'EGP',0,-1
 )$$,
 '22023','Invalid credit limit',
 'negative credit limit is rejected before insertion'
);

select * from finish();
reset role;
rollback;
