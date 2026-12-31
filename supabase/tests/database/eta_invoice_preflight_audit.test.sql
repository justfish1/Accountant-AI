begin;
select plan(20);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000081','authenticated','authenticated','eta-preflight-admin@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000082','authenticated','authenticated','eta-preflight-approver@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000083','authenticated','authenticated','eta-preflight-outsider@example.invalid','',now(),now(),now());
insert into public.organizations(id,name)
values ('10000000-0000-4000-8000-000000000081','ETA preflight audit tenant');
insert into public.organization_members(organization_id,user_id,role)
values
 ('10000000-0000-4000-8000-000000000081','00000000-0000-4000-8000-000000000081','admin'),
 ('10000000-0000-4000-8000-000000000081','00000000-0000-4000-8000-000000000082','approver');
insert into public.companies(id,organization_id,legal_name)
values ('20000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081','ETA preflight audit company');

insert into public.accounts(id,organization_id,company_id,code,name,account_type)
values
 ('66000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081','4100','Revenue','revenue'),
 ('67000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081','2200','Output Tax','liability');

insert into public.company_tax_codes(
 id,organization_id,company_id,code,name,tax_type,tax_category,rate_percent,
 output_tax_account_id,effective_from,created_by,updated_by
) values (
 '64000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081',
 '20000000-0000-4000-8000-000000000081','VAT14','Configured VAT','output','standard',14,
 '67000000-0000-4000-8000-000000000081','2026-01-01',
 '00000000-0000-4000-8000-000000000081','00000000-0000-4000-8000-000000000081'
);
insert into public.inventory_items(id,organization_id,company_id,sku,name,unit_of_measure,created_by)
values (
 '62000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081',
 '20000000-0000-4000-8000-000000000081','SKU-1','Test item','EA',
 '00000000-0000-4000-8000-000000000081'
);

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

insert into public.commercial_invoice_lines(
 id,organization_id,company_id,invoice_id,line_number,account_id,description,quantity,unit_price,line_total,
 tax_code_id,tax_code_snapshot,tax_category_snapshot,tax_rate_percent,tax_amount,tax_account_id
) values (
 '68000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081',
 '20000000-0000-4000-8000-000000000081','30000000-0000-4000-8000-000000000081',
 1,'66000000-0000-4000-8000-000000000081','Test item',1,100,100,
 '64000000-0000-4000-8000-000000000081','VAT14','standard',14,14,
 '67000000-0000-4000-8000-000000000081'
);

insert into public.eta_company_profiles(
 id,organization_id,company_id,branch_code,issuer_type,taxpayer_id,legal_name,
 taxpayer_activity_code,address,status,created_by,approved_by,approved_at
) values (
 '60000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081',
 '20000000-0000-4000-8000-000000000081','BR-01','B','123456789','Example Issuer','6201',
 '{"country":"EG"}'::jsonb,'approved',
 '00000000-0000-4000-8000-000000000081','00000000-0000-4000-8000-000000000082',now()
);
insert into public.eta_partner_mappings(
 id,organization_id,company_id,partner_id,eta_party_type,eta_party_id,legal_name,address,
 status,created_by,approved_by,approved_at
) values (
 '61000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081',
 '20000000-0000-4000-8000-000000000081','40000000-0000-4000-8000-000000000081',
 'B','987654321','Example Receiver','{"country":"EG"}'::jsonb,'approved',
 '00000000-0000-4000-8000-000000000081','00000000-0000-4000-8000-000000000082',now()
);
insert into public.eta_item_mappings(
 id,organization_id,company_id,item_id,eta_item_type,eta_item_code,eta_unit_type,
 status,created_by,approved_by,approved_at
) values (
 '63000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081',
 '20000000-0000-4000-8000-000000000081','62000000-0000-4000-8000-000000000081',
 'EGS','EG-ITEM-1','EA','approved',
 '00000000-0000-4000-8000-000000000081','00000000-0000-4000-8000-000000000082',now()
);
insert into public.eta_tax_mappings(
 id,organization_id,company_id,tax_code_id,eta_tax_type,eta_sub_type,
 status,created_by,approved_by,approved_at
) values (
 '65000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081',
 '20000000-0000-4000-8000-000000000081','64000000-0000-4000-8000-000000000081',
 'T1','V001','approved',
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
select ok(not has_function_privilege('authenticated',
 'public.record_eta_invoice_preflight(uuid,uuid,uuid,text,timestamptz,text,text,jsonb,jsonb)','EXECUTE'),
 'authenticated users cannot forge preflight evidence directly');
select ok(not has_function_privilege('authenticated',
 'public.record_eta_invoice_preflight(uuid,uuid,uuid,text,timestamptz,text,text,jsonb,jsonb,uuid)','EXECUTE'),
 'authenticated users cannot invoke the trusted actor-parameterized RPC');
select ok(has_function_privilege('service_role','public.record_eta_invoice_preflight(uuid,uuid,uuid,text,timestamptz,text,text,jsonb,jsonb,uuid)','EXECUTE'),
  'trusted backend can execute the server-only evidence RPC');

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);
select throws_ok(
 $$select * from public.record_eta_invoice_preflight(null,null,null,null,null,null,null,null,null)$$,
 '42501',null,'authenticated accountant cannot directly forge a successful preflight row');
reset role;
set local role service_role;

select is((select result_status from public.record_eta_invoice_preflight(
 '20000000-0000-4000-8000-000000000081',
 '30000000-0000-4000-8000-000000000081',
 '50000000-0000-4000-8000-000000000081',
 repeat('a',64),'2026-12-16T10:00:00Z','valid',repeat('b',64),
 jsonb_build_object(
   'issuer_profile_id','60000000-0000-4000-8000-000000000081',
   'partner_mapping_id','61000000-0000-4000-8000-000000000081',
   'line_mappings',jsonb_build_array(jsonb_build_object(
     'invoice_line_id','68000000-0000-4000-8000-000000000081',
     'inventory_item_id','62000000-0000-4000-8000-000000000081',
     'eta_item_mapping_id','63000000-0000-4000-8000-000000000081',
     'tax_code_id','64000000-0000-4000-8000-000000000081',
     'eta_tax_mapping_id','65000000-0000-4000-8000-000000000081'
   ))
 ),'[]'::jsonb,
 '00000000-0000-4000-8000-000000000081'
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
 jsonb_build_object(
   'issuer_profile_id','60000000-0000-4000-8000-000000000081',
   'partner_mapping_id','61000000-0000-4000-8000-000000000081',
   'line_mappings',jsonb_build_array(jsonb_build_object(
     'invoice_line_id','68000000-0000-4000-8000-000000000081',
     'inventory_item_id','62000000-0000-4000-8000-000000000081',
     'eta_item_mapping_id','63000000-0000-4000-8000-000000000081',
     'tax_code_id','64000000-0000-4000-8000-000000000081',
     'eta_tax_mapping_id','65000000-0000-4000-8000-000000000081'
   ))
 ),
 '[{"message":"synthetic schema mismatch"}]'::jsonb,
 '00000000-0000-4000-8000-000000000081'
)),'invalid','schema-invalid preflight result is also retained');

select throws_ok(
 $$select * from public.record_eta_invoice_preflight(
 '20000000-0000-4000-8000-000000000081','30000000-0000-4000-8000-000000000081',
 '50000000-0000-4000-8000-000000000081',repeat('a',64),'2026-12-16T10:00:00Z',
 'unknown',repeat('d',64),jsonb_build_object(
 'issuer_profile_id','60000000-0000-4000-8000-000000000081',
 'partner_mapping_id','61000000-0000-4000-8000-000000000081',
 'line_mappings',jsonb_build_array(jsonb_build_object(
 'invoice_line_id','68000000-0000-4000-8000-000000000081',
 'inventory_item_id','62000000-0000-4000-8000-000000000081',
 'eta_item_mapping_id','63000000-0000-4000-8000-000000000081',
 'tax_code_id','64000000-0000-4000-8000-000000000081',
 'eta_tax_mapping_id','65000000-0000-4000-8000-000000000081'))),'[]'::jsonb,'00000000-0000-4000-8000-000000000081')$$,
 '22023','Invalid ETA preflight evidence','unknown result status is rejected');

select throws_ok(
 $$select * from public.record_eta_invoice_preflight(
 '20000000-0000-4000-8000-000000000081','30000000-0000-4000-8000-000000000081',
 '50000000-0000-4000-8000-000000000081',repeat('a',64),'2026-12-15T10:00:00Z',
 'valid',repeat('d',64),'{}'::jsonb,'[]'::jsonb,'00000000-0000-4000-8000-000000000081')$$,
 '22023','Invoice is not eligible for ETA preflight','issue date must match invoice date');

select throws_ok(
 $$select * from public.record_eta_invoice_preflight(
 '20000000-0000-4000-8000-000000000081','30000000-0000-4000-8000-000000000081',
 '50000000-0000-4000-8000-000000000081',repeat('f',64),'2026-12-16T10:00:00Z',
 'valid',repeat('d',64),'{}'::jsonb,'[]'::jsonb,'00000000-0000-4000-8000-000000000081')$$,
 '22023','ETA schema is not active for this invoice issue time','schema hash must match active stored schema');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
select throws_ok(
 $$select * from public.record_eta_invoice_preflight(
 '20000000-0000-4000-8000-000000000081','30000000-0000-4000-8000-000000000081',
 '50000000-0000-4000-8000-000000000081',repeat('a',64),'2026-12-16T10:00:00Z',
 'valid',repeat('e',64),'{}'::jsonb,'[]'::jsonb,'00000000-0000-4000-8000-000000000082')$$,
 '42501','ETA invoice preflight permission required','auditors cannot create preflight evidence');

select is((select count(*)::integer from public.eta_invoice_preflight_runs),2,
 'failed authorization and invalid requests do not add evidence');

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000083',true);
reset role;
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000083","role":"authenticated"}',true);
select is((select count(*)::integer from public.eta_invoice_preflight_runs),0,
 'users outside the company organization cannot read preflight audit history');

select * from finish();
reset role;
rollback;
