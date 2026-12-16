-- Only verified documents may be read through authenticated Storage requests.
-- The verification Edge Function uses the server-side secret key to inspect
-- pending objects; it does not grant pending-file reads to browser clients.

drop policy if exists accountant_documents_read_member_path on storage.objects;

create policy accountant_documents_read_member_path
on storage.objects for select to authenticated
using (
  bucket_id = 'accounting-documents'
  and exists (
    select 1
    from public.source_documents d
    join public.organization_members m
      on m.organization_id = d.organization_id
     and m.user_id = (select auth.uid())
    where d.storage_bucket = bucket_id
      and d.storage_path = name
      and d.status in ('uploaded', 'processing', 'processed', 'archived')
      and (
        d.category <> 'payroll_support'
        or m.role in ('owner', 'admin', 'accountant')
      )
  )
);
