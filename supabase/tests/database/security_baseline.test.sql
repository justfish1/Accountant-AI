begin;

select plan(15);

select ok(
  (
    select count(*) >= 15 and bool_and(c.relrowsecurity)
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'r'
  ),
  'all application tables including invitations have row-level security enabled'
);

select ok(
  (
    select bool_and(not has_table_privilege('anon', c.oid, 'select'))
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'r'
  ),
  'anonymous role cannot read application tables'
);

select ok(
  (
    select bool_and(has_table_privilege('authenticated', c.oid, 'select'))
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'r'
      and c.relname <> 'organization_invitations'
  ),
  'authenticated role has read access to application data tables subject to RLS; invitation records remain RPC-only'
);
select ok(
  not has_table_privilege('authenticated', 'public.organization_invitations', 'select'),
  'authenticated users cannot directly read invitation records'
);

select ok(
  not has_table_privilege('authenticated', 'public.organization_invitations', 'insert')
  and not has_table_privilege('authenticated', 'public.organization_invitations', 'update')
  and not has_table_privilege('authenticated', 'public.organization_invitations', 'delete'),
  'authenticated users cannot directly mutate invitation records'
);


select ok(
  (
    select bool_and(
      not has_table_privilege('authenticated', c.oid, 'insert')
      and not has_table_privilege('authenticated', c.oid, 'update')
      and not has_table_privilege('authenticated', c.oid, 'delete')
    )
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'r'
      and c.relname <> 'source_document_extraction_reviews'
  ),
  'authenticated role cannot directly mutate accounting tables outside the guarded invoice review workflow'
);

select ok(
  exists (
    select 1 from storage.buckets
    where id = 'accounting-documents'
      and public = false
      and file_size_limit = 15728640
  ),
  'accounting document bucket is private and capped at 15 MiB'
);

select ok(
  exists (
    select 1 from storage.buckets
    where id = 'accounting-documents'
      and cardinality(allowed_mime_types) = 3
      and allowed_mime_types @> array['application/pdf', 'image/jpeg', 'image/png']::text[]
  ),
  'accounting document bucket allows only PDF, JPEG, and PNG'
);

select ok(
  (
    select count(*) = 2
    from pg_policies
    where schemaname = 'storage'
      and tablename = 'objects'
      and policyname like 'accountant_documents_%'
  ),
  'document storage has only reserved-path upload and verified-member read policies'
);

select ok(
  exists (
    select 1 from pg_policies
    where schemaname = 'storage'
      and tablename = 'objects'
      and policyname = 'accountant_documents_read_member_path'
      and qual like '%uploaded%'
      and qual like '%processing%'
      and qual like '%archived%'
      and qual not like '%pending_upload%'
  ),
  'authenticated Storage reads exclude pending, rejected, and quarantined documents'
);

select ok(
  not has_function_privilege('authenticated', 'public.finalize_source_document_upload(uuid,uuid,text,text,text)', 'execute')
  and has_function_privilege('service_role', 'public.finalize_source_document_upload(uuid,uuid,text,text,text)', 'execute'),
  'only service_role can execute the public upload-finalization wrapper'
);

select ok(
  not has_function_privilege('authenticated', 'private.finalize_source_document_upload(uuid,uuid,text,text,text)', 'execute')
  and has_function_privilege('service_role', 'private.finalize_source_document_upload(uuid,uuid,text,text,text)', 'execute'),
  'only service_role can execute the private upload-finalization implementation'
);

select ok(
  has_table_privilege('authenticated', 'public.source_document_extraction_reviews', 'insert')
  and not has_table_privilege('anon', 'public.source_document_extraction_reviews', 'insert')
  and exists (
    select 1 from pg_policies
    where schemaname = 'public'
      and tablename = 'source_document_extraction_reviews'
      and policyname = 'accounting_members_insert_invoice_extraction_reviews'
      and cmd = 'INSERT'
  ),
  'only accounting members can insert invoice review evidence through row-level security'
);

select ok(
  has_function_privilege('authenticated', 'public.submit_invoice_extraction_review(uuid,uuid,text,jsonb,text)', 'execute')
  and not has_function_privilege('anon', 'public.submit_invoice_extraction_review(uuid,uuid,text,jsonb,text)', 'execute')
  and not (
    select prosecdef from pg_proc
    where oid = 'public.submit_invoice_extraction_review(uuid,uuid,text,jsonb,text)'::regprocedure
  ),
  'invoice review RPC is authenticated-only and executes with caller privileges'
);

select ok(
  (
    select count(*) = 2
      and bool_and('security_invoker=true' = any(c.reloptions))
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'
      and c.relkind = 'v'
      and c.relname in ('general_ledger', 'trial_balance')
  ),
  'accounting views run with caller privileges so underlying tenant RLS is enforced'
);

select * from finish();

rollback;
