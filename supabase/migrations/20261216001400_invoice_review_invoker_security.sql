-- Keep the authenticated review endpoint under caller privileges.
-- RLS authorizes accounting members; the narrow BEFORE INSERT trigger validates
-- immutable evidence and assigns reviewer identity/sequence under its owner.

drop policy if exists accounting_members_insert_invoice_extraction_reviews
  on public.source_document_extraction_reviews;
create policy accounting_members_insert_invoice_extraction_reviews
  on public.source_document_extraction_reviews for insert to authenticated
  with check (
    exists (
      select 1
      from public.organization_members m
      where m.organization_id = source_document_extraction_reviews.organization_id
        and m.user_id = (select auth.uid())
        and m.role in ('owner', 'admin', 'accountant')
    )
  );

grant insert on table public.source_document_extraction_reviews to authenticated;

create or replace function public.submit_invoice_extraction_review(
  p_extraction_id uuid,
  p_source_document_id uuid,
  p_outcome text,
  p_reviewed_payload jsonb,
  p_reviewer_notes text default null
)
returns setof public.source_document_extraction_reviews
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  v_extraction record;
begin
  if auth.uid() is null then
    raise exception using errcode = '42501', message = 'Authenticated reviewer is required';
  end if;

  select e.organization_id, e.company_id, e.source_document_id
    into v_extraction
  from public.source_document_extractions e
  where e.id = p_extraction_id;

  if not found or v_extraction.source_document_id is distinct from p_source_document_id then
    raise exception using errcode = 'P0002', message = 'Invoice extraction not found for this source document';
  end if;

  return query
    insert into public.source_document_extraction_reviews (
      organization_id, company_id, source_document_id, extraction_id,
      review_number, reviewer_user_id, outcome, reviewed_payload, reviewer_notes
    )
    values (
      v_extraction.organization_id, v_extraction.company_id, v_extraction.source_document_id,
      p_extraction_id, 1, auth.uid(), p_outcome, p_reviewed_payload, p_reviewer_notes
    )
    returning *;
end;
$function$;

revoke all on function public.submit_invoice_extraction_review(uuid, uuid, text, jsonb, text)
  from public, anon, authenticated;
grant execute on function public.submit_invoice_extraction_review(uuid, uuid, text, jsonb, text)
  to authenticated;
