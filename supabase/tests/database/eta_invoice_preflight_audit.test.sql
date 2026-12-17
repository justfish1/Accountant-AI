begin;
select plan(16);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000081','authenticated','authenticated','eta-preflight-admin@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000082','authenticated','authenticated','eta-preflight-auditor@example.invalid','',now(),now(),now());
insert into public.organizations(id,name)
values ('10000000-0000-4000-8000-000000000081','ETA preflight audit tenant');
insert into public.organization_members(organization_id,user_id,role)
values
 ('10000000-0000-4000-8000-000000000081','00000000-0000-4000-8000-000000000081','admin'),
 ('10000000-0000-4000-8000-000000000081','00000000-0000-4000-8000-000000000082','auditor');
insert into public.companies(id,organization_id,legal_name)
values ('20000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081','ETA preflight audit company');
insert into public.business_partners(id,organization_id,company_id,partner_code,partner_type,legal_name,currency)
values ('40000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081',
 '20000000-0000-4000-8000-000000000081','C-ETA-1','customer','ETA preflight customer','EGP');
insert into public.commercial_invoices(
 id,organization_id,company_id,partner_id,document_type,document_number,document_date,currency,
 status,total_amount,subtotal_amount,tax_total_amount,tax_calculated_at,created_by,approved_by,approved_at
) values (
 '30000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081',
 '20000000-0000-4000-8000-000000000081','40000000-0000-4000-8000-000000000081',
 'sales_invoice','ETA-PREFLIGHT-1','2026-12-16','EGP','approved',114,100,14,now(),
 '00000000-0000-4000-8000-000000000081','00000000-0000-4000-8000-000000000082',now()
);
insert into public.eta_document_schemas(
 id,organization_id,company_id,document_type,document_type_version,schema_sha256,schema_json,
 schema_json_base64,effective_from,effective_to
) values (
 '50000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081',
 '20000000-0000-4000-8000-000000000081','i','1.0',
 repeat('a',64),'{"type":"object"}'::jsonb,'eyJ0eXBlIjoib2JqZWN0In0=',
 '2026-01-01T00:00:00Z',null
);

select has_table('public','eta_invoice_preflight_runs','preflight evidence table exists');
select ok((select relrowsecurity from pg_class where oid='public.eta_invoice_preflight_runs'::regclass),
 'preflight evidence table has RLS enabled');
select ok(has_table_privilege('authenticated','public.eta_invoice_preflight_runs','SELECT'),
 'authenticated members can read preflight evidence through RLS');
select ok(not has_table_privilege('authenticated','public.eta_invoice_preflight_runs','INSERT'),
 'authenticated users cannot insert evidence directly');
select ok(not has_table_privilege('authenticated','public.eta_invoice_preflight_runs','UPDATE'),
 'authenticated users cannot alter preflight evidence');
select ok(has_function_privilege('authenticated',
 'public.record_eta_invoice_preflight(uuid,uuid,uuid,text,timestamptz,text,text,jsonb,jsonb)','EXECUTE'),
 'authenticated users can call the guarded evidence RPC');

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);

select is((select result_status from public.record_eta_invoice_preflight(
 '20000000-0000-4000-8000-000000000081',
 '30000000-0000-4000-8000-000000000081',
 '50000000-0000-4000-8000-000000000081',
 repeat('a',64),'2026-12-16T10:00:00Z','valid',repeat('b',64),'{"issuer_profile_id":"60000000-0000-4000-8000-000000000081","line_mappings":[]}'::jsonb,'[]'::jsonb
)),'valid','authorized accountant records a valid preflight result');
select is((select count(*)::integer from public.audit_events
 where event_type='eta.invoice_preflight.completed'),1,'preflight completion creates an audit event');
select is((select count(*)::integer from public.eta_invoice_preflight_runs),1,
 'preflight evidence row is persisted');
select is((select mapping_snapshot->>'issuer_profile_id' from public.eta_invoice_preflight_runs limit 1),
 '60000000-0000-4000-8000-000000000081','preflight evidence retains explicit approved mapping references');

select is((select result_status from public.record_eta_invoice_preflight(
 '20000000-0000-4000-8000-000000000081',
 '30000000-0000-4000-8000-000000000081',
 '50000000-0000-4000-8000-000000000081',
 repeat('a',64),'2026-12-16T10:00:00Z','invalid',repeat('c',64),
 '{"issuer_profile_id":"60000000-0000-4000-8000-000000000081","line_mappings":[]}'::jsonb,
 '[{"message":"synthetic schema mismatch"}]'::jsonb
)),'invalid','schema-invalid preflight result is also retained');

select throws_ok(
 $$select * from public.record_eta_invoice_preflight(
 '20000000-0000-4000-8000-000000000081','30000000-0000-4000-8000-000000000081',
 '50000000-0000-4000-8000-000000000081',repeat('a',64),'2026-12-16T10:00:00Z',
 'unknown',repeat('d',64),'{}'::jsonb,'[]'::jsonb)$$,
 '22023','Invalid ETA preflight evidence','unknown result status is rejected');

select throws_ok(
 $$select * from public.record_eta_invoice_preflight(
 '20000000-0000-4000-8000-000000000081','30000000-0000-4000-8000-000000000081',
 '50000000-0000-4000-8000-000000000081',repeat('a',64),'2026-12-15T10:00:00Z',
 'valid',repeat('d',64),'{}'::jsonb,'[]'::jsonb)$$,
 '22023','Invoice is not eligible for ETA preflight','issue date must match invoice date');

select throws_ok(
 $$select * from public.record_eta_invoice_preflight(
 '20000000-0000-4000-8000-000000000081','30000000-0000-4000-8000-000000000081',
 '50000000-0000-4000-8000-000000000081',repeat('f',64),'2026-12-16T10:00:00Z',
 'valid',repeat('d',64),'{}'::jsonb,'[]'::jsonb)$$,
 '22023','ETA schema is not active for this invoice issue time','schema hash must match active stored schema');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
select throws_ok(
 $$select * from public.record_eta_invoice_preflight(
 '20000000-0000-4000-8000-000000000081','30000000-0000-4000-8000-000000000081',
 '50000000-0000-4000-8000-000000000081',repeat('a',64),'2026-12-16T10:00:00Z',
 'valid',repeat('e',64),'{}'::jsonb,'[]'::jsonb)$$,
 '42501','ETA invoice preflight permission required','auditors cannot create preflight evidence');

select is((select count(*)::integer from public.eta_invoice_preflight_runs),2,
 'failed authorization and invalid requests do not add evidence');

select * from finish();
reset role;
rollback;
