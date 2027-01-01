-- Customer credit limit is enforced at sales invoice approval.
begin;
select plan(5);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
select ('00000000-0000-4000-8000-00000000d00'||n)::uuid,'authenticated','authenticated',
       'limit-'||n||'@example.invalid','',now(),now(),now()
from generate_series(1,4) n;
insert into public.organizations(id,name) values
 ('10000000-0000-4000-8000-00000000d001','Limit tenant'),
 ('10000000-0000-4000-8000-00000000d002','Limit other tenant');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-00000000d001','00000000-0000-4000-8000-00000000d001','admin'),
 ('10000000-0000-4000-8000-00000000d001','00000000-0000-4000-8000-00000000d002','approver'),
 ('10000000-0000-4000-8000-00000000d001','00000000-0000-4000-8000-00000000d003','accountant'),
 ('10000000-0000-4000-8000-00000000d002','00000000-0000-4000-8000-00000000d004','owner');
insert into public.companies(id,organization_id,legal_name) values
 ('20000000-0000-4000-8000-00000000d001','10000000-0000-4000-8000-00000000d001','Limit company');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status) values
 ('25000000-0000-4000-8000-00000000d001','10000000-0000-4000-8000-00000000d001','20000000-0000-4000-8000-00000000d001','FY 2026','2026-01-01','2026-12-31','open');
insert into public.accounts(id,organization_id,company_id,code,name,account_type)
select ('30000000-0000-4000-8000-00000000d00'||n)::uuid,'10000000-0000-4000-8000-00000000d001','20000000-0000-4000-8000-00000000d001',code,name,type
from (values (1,'1100','Receivable','asset'),(2,'4100','Sales','revenue'),(3,'2200','Output VAT','liability'),(4,'1300','Input VAT','asset')) v(n,code,name,type);
insert into public.business_partners(id,organization_id,company_id,partner_code,partner_type,legal_name,currency) values
 ('40000000-0000-4000-8000-00000000d001','10000000-0000-4000-8000-00000000d001','20000000-0000-4000-8000-00000000d001','C-1','customer','Limit customer','EGP');

create function pg_temp.act_as(n int) returns text language sql as $$
 select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-00000000d00'||n,true);
 select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-00000000d00'||n||'","role":"authenticated"}',true);
$$;
update public.business_partners set credit_limit=1000 where id='40000000-0000-4000-8000-00000000d001';
create function pg_temp.draft(num text, amount text) returns text language sql as $$
 select invoice_id::text from public.create_commercial_invoice_draft('10000000-0000-4000-8000-00000000d001','20000000-0000-4000-8000-00000000d001',
  '40000000-0000-4000-8000-00000000d001','sales_invoice',num,'2026-06-01',null,'EGP',
  jsonb_build_array(jsonb_build_object('account_id','30000000-0000-4000-8000-00000000d002','description','Goods','quantity','1','unit_price',amount,'line_total',amount)));
$$;
create function pg_temp.approve(num text) returns text language sql as $$
 select status from public.approve_commercial_invoice('20000000-0000-4000-8000-00000000d001',
  (select id from public.commercial_invoices where document_number=num));
$$;
set local role authenticated;
select set_config('request.jwt.claim.role','authenticated',true);
select pg_temp.act_as(1);
select pg_temp.draft('L-1','600'), pg_temp.draft('L-2','400'), pg_temp.draft('L-3','0.0001'), pg_temp.draft('L-4','5000');

select pg_temp.act_as(2);
select is(pg_temp.approve('L-1'),'approved','an invoice inside the limit is approved');
select is(pg_temp.approve('L-2'),'approved','reaching the limit exactly is allowed');
select throws_ok($$select pg_temp.approve('L-3')$$,'22023','Customer credit limit exceeded','exceeding the limit by the smallest unit is blocked');
select is((select status from public.commercial_invoices where document_number='L-3'),'draft','a blocked invoice stays a draft');

reset role;
update public.business_partners set credit_limit=0 where id='40000000-0000-4000-8000-00000000d001';
set local role authenticated;
select is(pg_temp.approve('L-4'),'approved','a zero limit means no limit');

select * from finish();
rollback;
