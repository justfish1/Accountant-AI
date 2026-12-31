begin;
select plan(10);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000071','authenticated','authenticated','eta-schema-admin@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000072','authenticated','authenticated','eta-schema-auditor@example.invalid','',now(),now(),now());
insert into public.organizations(id,name) values ('10000000-0000-4000-8000-000000000071','ETA schema tenant');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-000000000071','00000000-0000-4000-8000-000000000071','admin'),
 ('10000000-0000-4000-8000-000000000071','00000000-0000-4000-8000-000000000072','auditor');
insert into public.companies(id,organization_id,legal_name) values
 ('20000000-0000-4000-8000-000000000071','10000000-0000-4000-8000-000000000071','ETA schema company');

select ok(not has_function_privilege('authenticated','public.store_eta_document_schema(uuid,text,text,text,jsonb,text,timestamptz,timestamptz)','EXECUTE'),
  'authenticated role cannot directly assert ETA schema provenance');
select ok(not has_function_privilege('authenticated','public.store_eta_document_schema(uuid,text,text,text,jsonb,text,timestamptz,timestamptz,uuid)','EXECUTE'),
  'authenticated role cannot call the actor-parameterized trusted RPC');
select ok(not has_table_privilege('authenticated','public.eta_document_schemas','INSERT'),
  'authenticated role cannot write schema rows directly');
select ok(has_function_privilege('service_role','public.store_eta_document_schema(uuid,text,text,text,jsonb,text,timestamptz,timestamptz,uuid)','EXECUTE'),
  'trusted backend can execute the server-only evidence RPC');

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000071',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000071","role":"authenticated"}',true);
select throws_ok(
 $case$select * from public.store_eta_document_schema(
 '20000000-0000-4000-8000-000000000071','i','1.0',
 'b1d7d51f459e411d3ee5b61a48e2e18277a4680741a8f9bfefc0228446e4e421',
 '{"type":"object","properties":{"id":{"type":"string"}}}'::jsonb,
 'eyJ0eXBlIjoib2JqZWN0IiwicHJvcGVydGllcyI6eyJpZCI6eyJ0eXBlIjoic3RyaW5nIn19fQ==','2026-01-01T00:00:00Z',null
 )$case$,'42501',null,'authenticated admin cannot forge ETA schema provenance');

reset role;
set local role service_role;
select set_config('request.jwt.claim.role','service_role',true);
select is((select inserted::text from public.store_eta_document_schema(
 '20000000-0000-4000-8000-000000000071','i','1.0',
 'b1d7d51f459e411d3ee5b61a48e2e18277a4680741a8f9bfefc0228446e4e421',
 '{"type":"object","properties":{"id":{"type":"string"}}}'::jsonb,
 'eyJ0eXBlIjoib2JqZWN0IiwicHJvcGVydGllcyI6eyJpZCI6eyJ0eXBlIjoic3RyaW5nIn19fQ==','2026-01-01T00:00:00Z',null,
 '00000000-0000-4000-8000-000000000071'
)),'true','trusted backend persists an ETA schema for a verified authorized actor');
select is((select schema_json_base64 from public.eta_document_schemas where company_id='20000000-0000-4000-8000-000000000071'),
 'eyJ0eXBlIjoib2JqZWN0IiwicHJvcGVydGllcyI6eyJpZCI6eyJ0eXBlIjoic3RyaW5nIn19fQ==','original base64 schema payload is preserved');
select is((select inserted::text from public.store_eta_document_schema(
 '20000000-0000-4000-8000-000000000071','i','1.0',
 'b1d7d51f459e411d3ee5b61a48e2e18277a4680741a8f9bfefc0228446e4e421',
 '{"type":"object","properties":{"id":{"type":"string"}}}'::jsonb,
 'eyJ0eXBlIjoib2JqZWN0IiwicHJvcGVydGllcyI6eyJpZCI6eyJ0eXBlIjoic3RyaW5nIn19fQ==','2026-01-01T00:00:00Z',null,
 '00000000-0000-4000-8000-000000000071'
)),'false','repeated schema sync is idempotent');

select throws_ok(
 $case$select * from public.store_eta_document_schema(
 '20000000-0000-4000-8000-000000000071','i','1.0',
 'b1d7d51f459e411d3ee5b61a48e2e18277a4680741a8f9bfefc0228446e4e421',
 '{"type":"object"}'::jsonb,'eyJ0eXBlIjoib2JqZWN0IiwicHJvcGVydGllcyI6eyJpZCI6eyJ0eXBlIjoic3RyaW5nIn19fQ==','2026-01-01T00:00:00Z',null,
 '00000000-0000-4000-8000-000000000072'
 )$case$,'42501','ETA schema sync permission required','trusted backend cannot persist for an auditor');
select throws_ok(
 $case$select * from public.store_eta_document_schema(
 '20000000-0000-4000-8000-000000000071','i','1.0','not-a-digest',
 '{"type":"object"}'::jsonb,'eyJ0eXBlIjoib2JqZWN0In0=','2026-01-01T00:00:00Z',null,
 '00000000-0000-4000-8000-000000000071'
 )$case$,'22023','Invalid ETA document schema payload','malformed schema digest is rejected');

select * from finish();
reset role;
rollback;
