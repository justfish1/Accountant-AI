-- Persist only ETA schemas fetched from the authenticated PreProd API.
-- Direct authenticated table writes remain disabled; the RPC checks tenant role.
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
alter table public.eta_document_schemas
  add column schema_json_base64 text
  check (schema_json_base64 is null or length(schema_json_base64) between 1 and 2000000);

create or replace function private.store_eta_document_schema(
  p_company_id uuid,
  p_document_type text,
  p_document_type_version text,
  p_schema_sha256 text,
  p_schema_json jsonb,
  p_schema_json_base64 text,
  p_effective_from timestamptz,
  p_effective_to timestamptz
) returns table(schema_id uuid,schema_sha256 text,inserted boolean)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_org uuid;
  v_role text;
  v_id uuid;
  v_inserted boolean := false;
begin
  if v_actor is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;
  select c.organization_id into v_org from public.companies c where c.id=p_company_id;
  if v_org is null then
    raise exception using errcode='42501',message='Company access denied';
  end if;
  select m.role into v_role from public.organization_members m
    where m.organization_id=v_org and m.user_id=v_actor;
  if v_role is null or v_role not in ('owner','admin','accountant') then
    raise exception using errcode='42501',message='ETA schema sync permission required';
  end if;
  if p_document_type is null or length(btrim(p_document_type)) not between 1 and 20
    or p_document_type_version is null or length(btrim(p_document_type_version)) not between 1 and 20
    or p_schema_sha256 is null or p_schema_sha256 !~ '^[a-f0-9]{64}

  insert into public.eta_document_schemas(
    organization_id,company_id,document_type,document_type_version,schema_sha256,
    schema_json,schema_json_base64,effective_from,effective_to,retrieved_by
  ) values (
    v_org,p_company_id,btrim(p_document_type),btrim(p_document_type_version),p_schema_sha256,
    p_schema_json,p_schema_json_base64,p_effective_from,p_effective_to,v_actor
  )
  on conflict do nothing
  returning id into v_id;

  v_inserted := v_id is not null;
  if v_id is null then
    select s.id into v_id from public.eta_document_schemas s
      where s.company_id=p_company_id and s.document_type=btrim(p_document_type)
        and s.document_type_version=btrim(p_document_type_version) and s.schema_sha256=p_schema_sha256;
  end if;

  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_org,p_company_id,v_actor,'eta.document_schema.synced','eta_document_schema',v_id,
    pg_catalog.jsonb_build_object('document_type',p_document_type,'version',p_document_type_version,
      'schema_sha256',p_schema_sha256,'inserted',v_inserted));

  return query select v_id,p_schema_sha256,v_inserted;
end;
$function$;

revoke all on function private.store_eta_document_schema(uuid,text,text,text,jsonb,text,timestamptz,timestamptz)
  from public,anon,authenticated;
grant execute on function private.store_eta_document_schema(uuid,text,text,text,jsonb,text,timestamptz,timestamptz)
  to authenticated;

create or replace function public.store_eta_document_schema(
  p_company_id uuid,p_document_type text,p_document_type_version text,p_schema_sha256 text,
  p_schema_json jsonb,p_schema_json_base64 text,p_effective_from timestamptz,p_effective_to timestamptz
) returns table(schema_id uuid,schema_sha256 text,inserted boolean)
language sql
security invoker
set search_path = ''
as $function$
  select * from private.store_eta_document_schema(
    p_company_id,p_document_type,p_document_type_version,p_schema_sha256,
    p_schema_json,p_schema_json_base64,p_effective_from,p_effective_to
  );
$function$;

revoke all on function public.store_eta_document_schema(uuid,text,text,text,jsonb,text,timestamptz,timestamptz)
  from public,anon,authenticated;
grant execute on function public.store_eta_document_schema(uuid,text,text,text,jsonb,text,timestamptz,timestamptz)
  to authenticated;

    or p_schema_json is null or pg_catalog.jsonb_typeof(p_schema_json)<>'object'
    or p_schema_json_base64 is null or length(p_schema_json_base64) not between 1 and 2000000
    or (p_effective_to is not null and p_effective_from is not null and p_effective_to < p_effective_from) then
    raise exception using errcode='22023',message='Invalid ETA document schema payload';
  end if;

  begin
    if pg_catalog.convert_from(pg_catalog.decode(p_schema_json_base64,'base64'),'UTF8')::jsonb
         is distinct from p_schema_json
      or pg_catalog.encode(extensions.digest(pg_catalog.decode(p_schema_json_base64,'base64'),'sha256'),'hex')
         <> p_schema_sha256 then
      raise exception using errcode='22023',message='ETA schema payload integrity check failed';
    end if;
  exception when others then
    if sqlstate='22023' then raise; end if;
    raise exception using errcode='22023',message='Invalid ETA schema encoding or integrity digest';
  end;

  insert into public.eta_document_schemas(
    organization_id,company_id,document_type,document_type_version,schema_sha256,
    schema_json,schema_json_base64,effective_from,effective_to,retrieved_by
  ) values (
    v_org,p_company_id,btrim(p_document_type),btrim(p_document_type_version),p_schema_sha256,
    p_schema_json,p_schema_json_base64,p_effective_from,p_effective_to,v_actor
  )
  on conflict do nothing
  returning id into v_id;

  v_inserted := v_id is not null;
  if v_id is null then
    select s.id into v_id from public.eta_document_schemas s
      where s.company_id=p_company_id and s.document_type=btrim(p_document_type)
        and s.document_type_version=btrim(p_document_type_version) and s.schema_sha256=p_schema_sha256;
  end if;

  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_org,p_company_id,v_actor,'eta.document_schema.synced','eta_document_schema',v_id,
    pg_catalog.jsonb_build_object('document_type',p_document_type,'version',p_document_type_version,
      'schema_sha256',p_schema_sha256,'inserted',v_inserted));

  return query select v_id,p_schema_sha256,v_inserted;
end;
$function$;

revoke all on function private.store_eta_document_schema(uuid,text,text,text,jsonb,text,timestamptz,timestamptz)
  from public,anon,authenticated;
grant execute on function private.store_eta_document_schema(uuid,text,text,text,jsonb,text,timestamptz,timestamptz)
  to authenticated;

create or replace function public.store_eta_document_schema(
  p_company_id uuid,p_document_type text,p_document_type_version text,p_schema_sha256 text,
  p_schema_json jsonb,p_schema_json_base64 text,p_effective_from timestamptz,p_effective_to timestamptz
) returns table(schema_id uuid,schema_sha256 text,inserted boolean)
language sql
security invoker
set search_path = ''
as $function$
  select * from private.store_eta_document_schema(
    p_company_id,p_document_type,p_document_type_version,p_schema_sha256,
    p_schema_json,p_schema_json_base64,p_effective_from,p_effective_to
  );
$function$;

revoke all on function public.store_eta_document_schema(uuid,text,text,text,jsonb,text,timestamptz,timestamptz)
  from public,anon,authenticated;
grant execute on function public.store_eta_document_schema(uuid,text,text,text,jsonb,text,timestamptz,timestamptz)
  to authenticated;
