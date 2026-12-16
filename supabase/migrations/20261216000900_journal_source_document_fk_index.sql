create index if not exists journal_entries_source_document_tenant_fk_idx
on public.journal_entries (organization_id, company_id, source_document_id);
