begin;
select plan(11);
select has_table('public','company_tax_codes','company tax code configuration table exists');
select has_column('public','company_tax_codes','tax_category','tax code stores an explicit tax category');
select has_column('public','company_tax_codes','rate_percent','tax rate is configurable as a percentage');
select has_column('public','company_tax_codes','effective_from','tax codes have an effective start date');
select ok((select relrowsecurity from pg_class where oid='public.company_tax_codes'::regclass),'company tax codes have RLS enabled');
select ok(has_table_privilege('authenticated','public.company_tax_codes','select')
 and not has_table_privilege('authenticated','public.company_tax_codes','insert')
 and not has_table_privilege('authenticated','public.company_tax_codes','update')
 and not has_table_privilege('authenticated','public.company_tax_codes','delete'),
 'authenticated users cannot directly mutate tax codes');
select ok(not has_table_privilege('anon','public.company_tax_codes','select'),
 'anonymous users cannot read tax codes');
select ok(exists(select 1 from pg_policies where schemaname='public'
 and tablename='company_tax_codes' and policyname='company_tax_codes_member_read' and cmd='SELECT'),
 'tax code reads are organization-member scoped');
select ok(exists(select 1 from pg_indexes where schemaname='public'
 and indexname='company_tax_codes_company_active_idx'),'company tax code lookup is indexed');
select ok(has_function_privilege('authenticated',
 'public.set_company_tax_code(uuid,uuid,uuid,text,text,text,text,numeric,uuid,uuid,date,date,boolean)','execute')
 and not (select prosecdef from pg_proc where oid=
 'public.set_company_tax_code(uuid,uuid,uuid,text,text,text,text,numeric,uuid,uuid,date,date,boolean)'::regprocedure),
 'public tax code RPC is a security-invoker wrapper');
select ok(has_function_privilege('authenticated',
 'private.set_company_tax_code(uuid,uuid,uuid,text,text,text,text,numeric,uuid,uuid,date,date,boolean)','execute')
 and (select prosecdef from pg_proc where oid=
 'private.set_company_tax_code(uuid,uuid,uuid,text,text,text,text,numeric,uuid,uuid,date,date,boolean)'::regprocedure),
 'private tax code implementation is security definer');
select * from finish();
rollback;
