begin;
select plan(13);
select has_table('public','commercial_invoices','commercial invoice draft header table exists');
select has_table('public','commercial_invoice_lines','commercial invoice draft lines table exists');
select ok((select relrowsecurity from pg_class where oid='public.commercial_invoices'::regclass),'invoice headers have RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.commercial_invoice_lines'::regclass),'invoice lines have RLS enabled');
select ok(has_table_privilege('authenticated','public.commercial_invoices','select')
  and not has_table_privilege('authenticated','public.commercial_invoices','insert')
  and not has_table_privilege('authenticated','public.commercial_invoices','update')
  and not has_table_privilege('authenticated','public.commercial_invoices','delete'),'authenticated users cannot directly mutate invoice headers');
select ok(has_table_privilege('authenticated','public.commercial_invoice_lines','select')
  and not has_table_privilege('authenticated','public.commercial_invoice_lines','insert')
  and not has_table_privilege('authenticated','public.commercial_invoice_lines','update')
  and not has_table_privilege('authenticated','public.commercial_invoice_lines','delete'),'authenticated users cannot directly mutate invoice lines');
select ok(not has_table_privilege('anon','public.commercial_invoices','select')
  and not has_table_privilege('anon','public.commercial_invoice_lines','select'),'anonymous users cannot read commercial invoices');
select ok(exists(select 1 from pg_policies where schemaname='public' and tablename='commercial_invoices' and policyname='members_read_commercial_invoices' and cmd='SELECT'),'invoice headers are membership scoped');
select ok(exists(select 1 from pg_policies where schemaname='public' and tablename='commercial_invoice_lines' and policyname='members_read_commercial_invoice_lines' and cmd='SELECT'),'invoice lines are membership scoped');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='commercial_invoices_company_date_idx'),'invoice date lookup is indexed');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='commercial_invoice_lines_invoice_idx'),'invoice lines lookup is indexed');
select ok(has_function_privilege('authenticated','public.create_commercial_invoice_draft(uuid,uuid,uuid,text,text,date,date,text,jsonb,text,text)','execute')
  and not (select prosecdef from pg_proc where oid='public.create_commercial_invoice_draft(uuid,uuid,uuid,text,text,date,date,text,jsonb,text,text)'::regprocedure),'public invoice creation RPC is an invoker wrapper');
select ok(has_function_privilege('authenticated','private.create_commercial_invoice_draft(uuid,uuid,uuid,text,text,date,date,text,jsonb,text,text)','execute')
  and (select prosecdef from pg_proc where oid='private.create_commercial_invoice_draft(uuid,uuid,uuid,text,text,date,date,text,jsonb,text,text)'::regprocedure),'private invoice creation implementation is security definer');
select * from finish();
rollback;
