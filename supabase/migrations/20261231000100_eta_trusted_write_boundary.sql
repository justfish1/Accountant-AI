-- Move ETA provenance and preflight evidence writes behind the trusted backend.
-- The caller identity is supplied only by the backend after JWT verification; the
-- existing private routines re-check that identity's current tenant membership.
revoke all on function public.store_eta_document_schema(uuid,text,text,text,jsonb,text,timestamptz,timestamptz)
  from public, anon, authenticated;
revoke all on function private.store_eta_document_schema(uuid,text,text,text,jsonb,text,timestamptz,timestamptz)
  from public, anon, authenticated;
grant execute on function private.store_eta_document_schema(uuid,text,text,text,jsonb,text,timestamptz,timestamptz)
  to service_role;

create or replace function public.store_eta_document_schema(
  p_company_id uuid,
  p_document_type text,
  p_document_type_version text,
  p_schema_sha256 text,
  p_schema_json jsonb,
  p_schema_json_base64 text,
  p_effective_from timestamptz,
  p_effective_to timestamptz,
  p_actor_user_id uuid
) returns table(schema_id uuid, schema_sha256 text, inserted boolean)
language plpgsql security definer set search_path=''
as $function$
begin
  if p_actor_user_id is null then
    raise exception using errcode='42501',message='Verified actor is required';
  end if;
  perform pg_catalog.set_config('request.jwt.claim.sub',p_actor_user_id::text,true);
  perform pg_catalog.set_config('request.jwt.claims',pg_catalog.jsonb_build_object('sub',p_actor_user_id,'role','authenticated')::text,true);
  return query select * from private.store_eta_document_schema(
    p_company_id,p_document_type,p_document_type_version,p_schema_sha256,
    p_schema_json,p_schema_json_base64,p_effective_from,p_effective_to
  );
end;
$function$;
revoke all on function public.store_eta_document_schema(uuid,text,text,text,jsonb,text,timestamptz,timestamptz,uuid)
  from public, anon, authenticated;
grant execute on function public.store_eta_document_schema(uuid,text,text,text,jsonb,text,timestamptz,timestamptz,uuid)
  to service_role;

revoke all on function public.record_eta_invoice_preflight(uuid,uuid,uuid,text,timestamptz,text,text,jsonb,jsonb)
  from public, anon, authenticated;
revoke all on function private.record_eta_invoice_preflight(uuid,uuid,uuid,text,timestamptz,text,text,jsonb,jsonb)
  from public, anon, authenticated;
grant execute on function private.record_eta_invoice_preflight(uuid,uuid,uuid,text,timestamptz,text,text,jsonb,jsonb)
  to service_role;

create or replace function public.record_eta_invoice_preflight(
  p_company_id uuid,
  p_invoice_id uuid,
  p_schema_id uuid,
  p_schema_sha256 text,
  p_issue_time timestamptz,
  p_result_status text,
  p_document_sha256 text,
  p_mapping_snapshot jsonb,
  p_validation_errors jsonb,
  p_actor_user_id uuid
) returns table(preflight_run_id uuid,result_status text,created_at timestamptz)
language plpgsql security definer set search_path=''
as $function$
begin
  if p_actor_user_id is null then
    raise exception using errcode='42501',message='Verified actor is required';
  end if;
  perform pg_catalog.set_config('request.jwt.claim.sub',p_actor_user_id::text,true);
  perform pg_catalog.set_config('request.jwt.claims',pg_catalog.jsonb_build_object('sub',p_actor_user_id,'role','authenticated')::text,true);
  return query select * from private.record_eta_invoice_preflight(
    p_company_id,p_invoice_id,p_schema_id,p_schema_sha256,p_issue_time,
    p_result_status,p_document_sha256,p_mapping_snapshot,p_validation_errors
  );
end;
$function$;
revoke all on function public.record_eta_invoice_preflight(uuid,uuid,uuid,text,timestamptz,text,text,jsonb,jsonb,uuid)
  from public, anon, authenticated;
grant execute on function public.record_eta_invoice_preflight(uuid,uuid,uuid,text,timestamptz,text,text,jsonb,jsonb,uuid)
  to service_role;
