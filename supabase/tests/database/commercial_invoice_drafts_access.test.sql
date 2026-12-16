begin;
select plan(11);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000021','authenticated','authenticated','invoice-accountant@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000022','authenticated','authenticated','invoice-auditor@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000023','authenticated','authenticated','invoice-outsider@example.invalid','',now(),now(),now());

insert into public.organizations(id,name,default_locale)
values
 ('10000000-0000-4000-8000-000000000021','Invoice Tenant A','ar-EG'),
 ('10000000-0000-4000-8000-000000000022','Invoice Tenant B','ar-EG');
insert into public.organization_members(organization_id,user_id,role)
values
 ('10000000-0000-4000-8000-000000000021','00000000-0000-4000-8000-000000000021','accountant'),
 ('10000000-0000-4000-8000-000000000021','00000000-0000-4000-8000-000000000022','auditor'),
 ('10000000-0000-4000-8000-000000000022','00000000-0000-4000-8000-000000000023','owner');
insert into public.companies(id,organization_id,legal_name,country_code,base_currency,fiscal_year_start_month)
values
 ('20000000-0000-4000-8000-000000000021','10000000-0000-4000-8000-000000000021','Invoice Tenant A Co','EG','EGP',1),
 ('20000000-0000-4000-8000-000000000022','10000000-0000-4000-8000-000000000022','Invoice Tenant B Co','EG','EGP',1);

insert into public.accounts(id,organization_id,company_id,code,name,account_type)
values
 ('30000000-0000-4000-8000-000000000021','10000000-0000-4000-8000-000000000021','20000000-0000-4000-8000-000000000021','3100','Sales Revenue','revenue'),
 ('30000000-0000-4000-8000-000000000022','10000000-0000-4000-8000-000000000021','20000000-0000-4000-8000-000000000021','5100','Operating Expense','expense'),
 ('30000000-0000-4000-8000-000000000023','10000000-0000-4000-8000-000000000021','20000000-0000-4000-8000-000000000021','1500','Inventory Asset','asset');
insert into public.business_partners(
 id,organization_id,company_id,partner_code,partner_type,legal_name,currency
) values
 ('40000000-0000-4000-8000-000000000021','10000000-0000-4000-8000-000000000021','20000000-0000-4000-8000-000000000021','C-INV-1','customer','Synthetic Customer','EGP'),
 ('40000000-0000-4000-8000-000000000022','10000000-0000-4000-8000-000000000021','20000000-0000-4000-8000-000000000021','S-INV-1','supplier','Synthetic Supplier','EGP'),
 ('40000000-0000-4000-8000-000000000023','10000000-0000-4000-8000-000000000022','20000000-0000-4000-8000-000000000022','C-INV-2','customer','Other Tenant Customer','EGP');

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000021',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000021","role":"authenticated"}',true);

select is(
 (select count(*)::integer from public.create_commercial_invoice_draft(
  '10000000-0000-4000-8000-000000000021','20000000-0000-4000-8000-000000000021',
  '40000000-0000-4000-8000-000000000021','sales_invoice','INV-001','2026-12-01','2026-12-31','EGP',
  '[{"account_id":"30000000-0000-4000-8000-000000000021","description":"Consulting","quantity":"1.2345","unit_price":"10.1111","line_total":"12.4822"}]'::jsonb
 )),1,'accountant can create a valid customer sales invoice draft'
);
select is(
 (select total_amount from public.commercial_invoices where document_number='INV-001'),
 12.4822::numeric,'invoice total is calculated from rounded line totals'
);
select is(
 (select line_total from public.commercial_invoice_lines l join public.commercial_invoices i on i.id=l.invoice_id where i.document_number='INV-001'),
 12.4822::numeric,'invoice line total is persisted at four decimal places'
);
select is(
 (select count(*)::integer from public.audit_events where event_type='commercial_invoice.draft_created'),
 1,'invoice draft creation appends an audit event'
);
select is(
 (select count(*)::integer from public.create_commercial_invoice_draft(
  '10000000-0000-4000-8000-000000000021','20000000-0000-4000-8000-000000000021',
  '40000000-0000-4000-8000-000000000022','purchase_bill','BILL-001','2026-12-02',null,'EGP',
  '[{"account_id":"30000000-0000-4000-8000-000000000022","description":"Office supplies","quantity":"2","unit_price":"25","line_total":"50"}]'::jsonb
 )),1,'accountant can create a valid supplier purchase bill draft'
);
select throws_ok(
 $$select * from public.create_commercial_invoice_draft(
 '10000000-0000-4000-8000-000000000021','20000000-0000-4000-8000-000000000021',
 '40000000-0000-4000-8000-000000000021','purchase_bill','BILL-BAD-PARTNER','2026-12-03',null,'EGP',
 '[{"account_id":"30000000-0000-4000-8000-000000000022","description":"Supplies","quantity":"1","unit_price":"10","line_total":"10"}]'::jsonb
 )$$,'22023','Partner type does not match document type',
 'customer cannot be used as a purchase supplier'
);
select throws_ok(
 $$select * from public.create_commercial_invoice_draft(
 '10000000-0000-4000-8000-000000000021','20000000-0000-4000-8000-000000000021',
 '40000000-0000-4000-8000-000000000021','sales_invoice','INV-BAD-ACCOUNT','2026-12-03',null,'EGP',
 '[{"account_id":"30000000-0000-4000-8000-000000000022","description":"Wrong account type","quantity":"1","unit_price":"10","line_total":"10"}]'::jsonb
 )$$,'22023','Line account type does not match document type',
 'sales invoice cannot use an expense account'
);

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000022',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000022","role":"authenticated"}',true);
select throws_ok(
 $$select * from public.create_commercial_invoice_draft(
 '10000000-0000-4000-8000-000000000021','20000000-0000-4000-8000-000000000021',
 '40000000-0000-4000-8000-000000000021','sales_invoice','INV-AUDITOR','2026-12-03',null,'EGP',
 '[{"account_id":"30000000-0000-4000-8000-000000000021","description":"Not allowed","quantity":"1","unit_price":"10","line_total":"10"}]'::jsonb
 )$$,'42501','Accounting member access required',
 'auditor cannot create commercial invoice drafts'
);

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000021',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000021","role":"authenticated"}',true);
select throws_ok(
 $$select * from public.create_commercial_invoice_draft(
 '10000000-0000-4000-8000-000000000021','20000000-0000-4000-8000-000000000021',
 '40000000-0000-4000-8000-000000000023','sales_invoice','INV-CROSS-TENANT','2026-12-03',null,'EGP',
 '[{"account_id":"30000000-0000-4000-8000-000000000021","description":"Cross tenant","quantity":"1","unit_price":"10","line_total":"10"}]'::jsonb
 )$$,'22023','Active business partner is unavailable',
 'cross-tenant partner cannot be used in an invoice'
);
select throws_ok(
 $$select * from public.create_commercial_invoice_draft(
 '10000000-0000-4000-8000-000000000021','20000000-0000-4000-8000-000000000021',
 '40000000-0000-4000-8000-000000000021','sales_invoice','INV-001','2026-12-04',null,'EGP',
 '[{"account_id":"30000000-0000-4000-8000-000000000021","description":"Duplicate number","quantity":"1","unit_price":"10","line_total":"10"}]'::jsonb
 )$$,'23505','duplicate key value violates unique constraint "commercial_invoices_company_id_document_type_document_number_key"',
 'duplicate invoice number within a company and document type is rejected'
);
select is(
 (select count(*)::integer from public.commercial_invoices where company_id='20000000-0000-4000-8000-000000000021'),
 2,'only the two valid invoice drafts were persisted'
);

select * from finish();
reset role;
rollback;
