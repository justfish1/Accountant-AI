begin;
select plan(14);

insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values
 ('00000000-0000-4000-8000-000000000071', 'authenticated', 'authenticated', 'reviewer@example.invalid', '', now(), now(), now()),
 ('00000000-0000-4000-8000-000000000072', 'authenticated', 'authenticated', 'review-outsider@example.invalid', '', now(), now(), now());

insert into public.organizations (id, name, default_locale)
values ('10000000-0000-4000-8000-000000000071', 'Synthetic Review Tenant', 'ar-EG');
insert into public.organization_members (organization_id, user_id, role)
values ('10000000-0000-4000-8000-000000000071', '00000000-0000-4000-8000-000000000071', 'accountant');
insert into public.companies (id, organization_id, legal_name, country_code, base_currency, fiscal_year_start_month)
values ('20000000-0000-4000-8000-000000000071', '10000000-0000-4000-8000-000000000071', 'Synthetic Review Company', 'EG', 'EGP', 1);
insert into public.source_documents (
 id, organization_id, company_id, uploaded_by, original_filename, declared_media_type,
 byte_size, category, status, storage_bucket, storage_path, sha256
) values (
 '30000000-0000-4000-8000-000000000071',
 '10000000-0000-4000-8000-000000000071',
 '20000000-0000-4000-8000-000000000071',
 '00000000-0000-4000-8000-000000000071',
 'review-invoice.pdf', 'application/pdf', 100, 'invoice', 'uploaded',
 'accounting-documents',
 '10000000-0000-4000-8000-000000000071/20000000-0000-4000-8000-000000000071/30000000-0000-4000-8000-000000000071/original',
 repeat('b', 64)
);

set local role service_role;
select set_config('request.jwt.claim.role', 'service_role', true);
insert into public.source_document_extractions (
 organization_id, company_id, source_document_id, provider_name,
 source_sha256, confidence, extraction_payload
) values (
 '10000000-0000-4000-8000-000000000071',
 '20000000-0000-4000-8000-000000000071',
 '30000000-0000-4000-8000-000000000071',
 'test-adapter', repeat('b', 64), 0.950,
 '{"status":"needs_review","invoice_number":"REV-1","currency":"EGP","confidence":0.950}'::jsonb
);
reset role;

set local role authenticated;
select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000071', true);

select * from public.submit_invoice_extraction_review(
 (select id from public.source_document_extractions
  where source_document_id = '30000000-0000-4000-8000-000000000071'),
 '30000000-0000-4000-8000-000000000071',
 'accepted',
 (select extraction_payload from public.source_document_extractions
  where source_document_id = '30000000-0000-4000-8000-000000000071'),
 'Checked against source invoice'
);

select is(
 (select count(*)::integer from public.audit_events
  where event_type = 'source_document.invoice_extraction_reviewed'
    and actor_user_id = '00000000-0000-4000-8000-000000000071'),
 1,
 'human review writes an audit event with the authenticated reviewer'
);

select is(
 (select reviewer_user_id from public.source_document_extraction_reviews
  where source_document_id = '30000000-0000-4000-8000-000000000071'),
 '00000000-0000-4000-8000-000000000071'::uuid,
 'reviewer identity is assigned by the database from auth.uid'
);

select * from public.submit_invoice_extraction_review(
 (select id from public.source_document_extractions
  where source_document_id = '30000000-0000-4000-8000-000000000071'),
 '30000000-0000-4000-8000-000000000071',
 'corrected',
 (select jsonb_set(extraction_payload, '{invoice_number}', '"REV-1-CORRECTED"')
    || '{"review_metadata":{"method":"human_correction","corrected_fields":["invoice_number"]}}'::jsonb
  from public.source_document_extractions
  where source_document_id = '30000000-0000-4000-8000-000000000071'),
 'Corrected invoice number after comparing the source'
);

select is(
 (select max(review_number) from public.source_document_extraction_reviews
  where source_document_id = '30000000-0000-4000-8000-000000000071'),
 2,
 'review numbers are assigned sequentially by the database'
);

select throws_ok(
 $sql$select * from public.submit_invoice_extraction_review(
  (select id from public.source_document_extractions
   where source_document_id = '30000000-0000-4000-8000-000000000071'),
  '30000000-0000-4000-8000-000000000099',
  'accepted',
  (select extraction_payload from public.source_document_extractions
   where source_document_id = '30000000-0000-4000-8000-000000000071'),
  'wrong source'
 )$sql$,
 'P0002',
 'Invoice extraction not found for this source document',
 'review RPC cannot attach an extraction to a different source document'
);

insert into public.source_document_extraction_reviews (
 organization_id, company_id, source_document_id, extraction_id,
 review_number, reviewer_user_id, outcome, reviewed_payload, created_at
) values (
 '10000000-0000-4000-8000-000000000071',
 '20000000-0000-4000-8000-000000000071',
 '30000000-0000-4000-8000-000000000071',
 (select id from public.source_document_extractions
  where source_document_id = '30000000-0000-4000-8000-000000000071'),
 999,
 '00000000-0000-4000-8000-000000000072',
 'accepted',
 (select extraction_payload from public.source_document_extractions
  where source_document_id = '30000000-0000-4000-8000-000000000071'),
 '2000-01-01 00:00:00+00'
);

select ok(
 (select reviewer_user_id = '00000000-0000-4000-8000-000000000071'::uuid
    and review_number = 3
    and created_at > now() - interval '1 minute'
  from public.source_document_extraction_reviews
  where source_document_id = '30000000-0000-4000-8000-000000000071'
    and review_number = 3),
 'reviewer identity, sequence and timestamp are assigned by the database'
);

select throws_ok(
 $sql$select * from public.submit_invoice_extraction_review(
  (select id from public.source_document_extractions
   where source_document_id = '30000000-0000-4000-8000-000000000071'),
  '30000000-0000-4000-8000-000000000071',
  'corrected',
  (select jsonb_set(extraction_payload, '{invoice_number}', '"REV-1-CHANGED"')
    || '{"unexpected_field":"not allowed","review_metadata":{"method":"human_correction","corrected_fields":["invoice_number"]}}'::jsonb
   from public.source_document_extractions
   where source_document_id = '30000000-0000-4000-8000-000000000071'),
  'Reject unsupported review payload fields'
 )$sql$,
 '23514',
 'Corrected review payload contains unsupported fields',
 'database rejects unsupported corrected invoice fields even when the API is bypassed'
);

select throws_ok(
 $sql$select * from public.submit_invoice_extraction_review(
  (select id from public.source_document_extractions
   where source_document_id = '30000000-0000-4000-8000-000000000071'),
  '30000000-0000-4000-8000-000000000071',
  'accepted', '{"status":"needs_review","confidence":0.950,"tampered":true}'::jsonb, 'tampered'
)$sql$,
 '23514',
 'Accepted review must preserve the original extraction payload',
 'accepted review cannot silently change the original OCR result'
);

select throws_ok(
 $sql$select * from public.submit_invoice_extraction_review(
  (select id from public.source_document_extractions
   where source_document_id = '30000000-0000-4000-8000-000000000071'),
  '30000000-0000-4000-8000-000000000071',
  'corrected',
  (select jsonb_set(extraction_payload, '{invoice_number}', '"REV-1-NO-NOTE"')
    || '{"review_metadata":{"method":"human_correction","corrected_fields":["invoice_number"]}}'::jsonb
   from public.source_document_extractions
   where source_document_id = '30000000-0000-4000-8000-000000000071'),
  null
 )$sql$,
 '23514',
 'Correction or rejection requires reviewer notes',
 'corrected decisions require an audit explanation'
);

select throws_ok(
 $sql$select * from public.submit_invoice_extraction_review(
  (select id from public.source_document_extractions
   where source_document_id = '30000000-0000-4000-8000-000000000071'),
  '30000000-0000-4000-8000-000000000071',
  'corrected',
  (select jsonb_set(
    jsonb_set(extraction_payload, '{invoice_number}', '"REV-1-CHANGED"'),
    '{supplier_name}', '"Supplier changed"'
   ) || '{"review_metadata":{"method":"human_correction","corrected_fields":["invoice_number"]}}'::jsonb
   from public.source_document_extractions
   where source_document_id = '30000000-0000-4000-8000-000000000071'),
  'Corrected multiple fields'
 )$sql$,
 '23514',
 'Corrected review metadata must match changed fields',
 'correction provenance must list every changed field'
);

select throws_ok(
 $sql$select * from public.submit_invoice_extraction_review(
  (select id from public.source_document_extractions
   where source_document_id = '30000000-0000-4000-8000-000000000071'),
  '30000000-0000-4000-8000-000000000071',
  'corrected',
  (select jsonb_set(extraction_payload, '{invoice_number}', '"REV-1-CHANGED"')
     || '{"review_metadata":{"method":"human_correction","corrected_fields":["supplier_name"]}}'::jsonb
   from public.source_document_extractions
   where source_document_id = '30000000-0000-4000-8000-000000000071'),
  'Incorrect provenance'
 )$sql$,
 '23514',
 'Corrected review metadata must match changed fields',
 'correction provenance cannot claim fields that were not changed'
);

select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000072', true);

select is(
 (select count(*)::integer from public.source_document_extraction_reviews
  where source_document_id = '30000000-0000-4000-8000-000000000071'),
  3,
 'accounting members can read immutable invoice review history'
);

select throws_ok(
 $sql$select * from public.submit_invoice_extraction_review(
  (select id from public.source_document_extractions
   where source_document_id = '30000000-0000-4000-8000-000000000071'),
  '30000000-0000-4000-8000-000000000071',
  'accepted',
  (select extraction_payload from public.source_document_extractions
   where source_document_id = '30000000-0000-4000-8000-000000000071'),
  'unauthorized'
 )$sql$,
 'P0002',
 'Invoice extraction not found for this source document',
 'non-members cannot read or submit invoice reviews for another organization'
);

select is(
 (select count(*)::integer from public.source_document_extraction_reviews
  where source_document_id = '30000000-0000-4000-8000-000000000071'),
  0,
 'non-members cannot read another organization invoice review history'
);

select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000071', true);

reset role;

reset role;

select throws_ok(
 $sql$update public.source_document_extraction_reviews
 set reviewer_notes = 'changed'
 where source_document_id = '30000000-0000-4000-8000-000000000071'$sql$,
 '42501',
 'Invoice extraction review evidence is immutable',
 'review decisions are append-only'
);

reset role;
select * from finish();
rollback;
