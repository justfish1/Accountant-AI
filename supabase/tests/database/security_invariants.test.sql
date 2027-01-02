-- Guard rails that every future migration must keep.
begin;
select plan(5);
select is((select count(*)::int from pg_class c where c.relnamespace='public'::regnamespace and c.relkind in ('r','p') and not c.relrowsecurity),
  0,'every public table has row level security');
select is((select count(*)::int from pg_class c where c.relnamespace='public'::regnamespace and c.relkind='v'
  and not coalesce(c.reloptions::text,'') like '%security_invoker=true%'),0,'every public view runs with the caller rights');
select is((select count(*)::int from pg_proc p where p.pronamespace in ('public'::regnamespace,'private'::regnamespace)
  and has_function_privilege('anon',p.oid,'execute')
  and not exists(select 1 from pg_depend d where d.objid=p.oid and d.deptype='e')),0,'anonymous users can execute no application function');
select is((select count(*)::int from pg_proc p where p.prosecdef and p.pronamespace in ('public'::regnamespace,'private'::regnamespace)
  and not coalesce(p.proconfig::text,'') like '%search_path%'),0,'security definer functions pin their search path');
select is((select count(*)::int from information_schema.role_table_grants g where g.table_schema='public'
  and g.grantee in ('anon','authenticated') and g.privilege_type in ('INSERT','UPDATE','DELETE','TRUNCATE')
  and not (g.grantee='authenticated' and g.privilege_type='INSERT' and g.table_name='source_document_extraction_reviews')),
  0,'clients cannot write tables directly');
select * from finish();
rollback;
