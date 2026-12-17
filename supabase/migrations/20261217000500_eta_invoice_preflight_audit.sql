-- Immutable, tenant-scoped evidence for completed ETA invoice preflight checks.
create unique index if not exists eta_document_schemas_company_id_id_key
  on public.eta_document_schemas(company_id,id);

-- Stores hashes and bounded validation messages, never the full taxpayer document.
create table public.eta_invoice_preflight_runs (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  invoice_id uuid not null,
  schema_id uuid not null,
  schema_sha256 text not null check (schema_sha256 ~ '^[a-f0-9]{64}$'),
  issue_time timestamptz not null,
  result_status text not null check (result_status in ('valid','invalid')),
  document_sha256 text not null check (document_sha256 ~ '^[a-f0-9]{64} jsonb not null default '[]'::jsonb
    check (jsonb_typeof(validation_errors)='array' and pg_catalog.jsonb_array_length(validation_errors)<=50),
  actor_user_id uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique(company_id,id),
  foreign key (organization_id,company_id)
    references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,invoice_id)
    references public.commercial_invoices(company_id,id) on delete restrict,
  foreign key (company_id,schema_id)
    references public.eta_document_schemas(company_id,id) on delete restrict,
  check (pg_catalog.octet_length(validation_errors::text)<=20000),
  check (pg_catalog.octet_length(mapping_snapshot::text)<=20000)
);

create index eta_invoice_preflight_runs_invoice_idx
  on public.eta_invoice_preflight_runs(company_id,invoice_id,created_at desc);

alter table public.eta_invoice_preflight_runs enable row level security;
create policy eta_invoice_preflight_runs_member_read
  on public.eta_invoice_preflight_runs for select to authenticated
  using (exists (
    select 1 from public.organization_members m
    where m.organization_id=eta_invoice_preflight_runs.organization_id
      and m.user_id=(select auth.uid())
  ));

revoke all on public.eta_invoice_preflight_runs from public,anon,authenticated;
grant select on public.eta_invoice_preflight_runs to authenticated;
grant all on public.eta_invoice_preflight_runs to service_role;

create or replace function private.record_eta_invoice_preflight(
  p_company_id uuid,
  p_invoice_id uuid,
  p_schema_id uuid,
  p_schema_sha256 text,
  p_issue_time timestamptz,
  p_result_status text,
  p_document_sha256 text,
  p_mapping_snapshot jsonb,
  p_validation_errors jsonb
) returns table(preflight_run_id uuid,result_status text,created_at timestamptz)
language plpgsql security definer set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_org uuid;
  v_role text;
  v_invoice public.commercial_invoices%rowtype;
  v_schema public.eta_document_schemas%rowtype;
  v_id uuid;
  v_created timestamptz;
begin
  if v_actor is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;

  select c.organization_id into v_org
    from public.companies c where c.id=p_company_id;
  if v_org is null then
    raise exception using errcode='42501',message='Company access denied';
  end if;

  select m.role into v_role from public.organization_members m
    where m.organization_id=v_org and m.user_id=v_actor;
  if v_role is null or v_role not in ('owner','admin','accountant') then
    raise exception using errcode='42501',message='ETA invoice preflight permission required';
  end if;

  select i.* into v_invoice from public.commercial_invoices i
    where i.id=p_invoice_id and i.company_id=p_company_id;
  if not found or v_invoice.document_type<>'sales_invoice'
    or v_invoice.currency<>'EGP'
    or v_invoice.status not in ('approved','journal_draft_created')
    or v_invoice.document_date<>(p_issue_time at time zone 'UTC')::date then
    raise exception using errcode='22023',message='Invoice is not eligible for ETA preflight';
  end if;

  select s.* into v_schema from public.eta_document_schemas s
    where s.id=p_schema_id and s.company_id=p_company_id
      and s.document_type='i' and s.schema_sha256=p_schema_sha256
      and (s.effective_from is null or s.effective_from<=p_issue_time)
      and (s.effective_to is null or s.effective_to>p_issue_time);
  if not found then
    raise exception using errcode='22023',message='ETA schema is not active for this invoice issue time';
  end if;

  if p_result_status not in ('valid','invalid')
    or p_document_sha256 is null or p_document_sha256 !~ '^[a-f0-9]{64}$'
    or p_mapping_snapshot is null or pg_catalog.jsonb_typeof(p_mapping_snapshot)<>'object'
    or pg_catalog.octet_length(p_mapping_snapshot::text)>20000
    or p_validation_errors is null
    or pg_catalog.jsonb_typeof(p_validation_errors)<>'array'
    or pg_catalog.jsonb_array_length(p_validation_errors)>50
    or pg_catalog.octet_length(p_validation_errors::text)>20000
    or (p_result_status='valid' and pg_catalog.jsonb_array_length(p_validation_errors)>0) then
    raise exception using errcode='22023',message='Invalid ETA preflight evidence';
  end if;

  insert into public.eta_invoice_preflight_runs(
    organization_id,company_id,invoice_id,schema_id,schema_sha256,issue_time,
    result_status,document_sha256,mapping_snapshot,validation_errors,actor_user_id
  ) values (
    v_org,p_company_id,p_invoice_id,p_schema_id,p_schema_sha256,p_issue_time,
    p_result_status,p_document_sha256,p_mapping_snapshot,p_validation_errors,v_actor
  ) returning id,created_at into v_id,v_created;

  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values (
    v_org,p_company_id,v_actor,'eta.invoice_preflight.completed',
    'eta_invoice_preflight_run',v_id,
    pg_catalog.jsonb_build_object(
      'invoice_id',p_invoice_id,'schema_id',p_schema_id,
      'schema_sha256',p_schema_sha256,'document_sha256',p_document_sha256,
      'result_status',p_result_status,'issue_time',p_issue_time,
      'mapping_snapshot_sha256',pg_catalog.encode(extensions.digest(pg_catalog.convert_to(p_mapping_snapshot::text,'UTF8'),'sha256'),'hex')
    )
  );

  return query select v_id,p_result_status,v_created;
end;
$function$;

revoke all on function private.record_eta_invoice_preflight(uuid,uuid,uuid,text,timestamptz,text,text,jsonb,jsonb)
  from public,anon,authenticated;
grant execute on function private.record_eta_invoice_preflight(uuid,uuid,uuid,text,timestamptz,text,text,jsonb)
  to authenticated;

create or replace function public.record_eta_invoice_preflight(
  p_company_id uuid,p_invoice_id uuid,p_schema_id uuid,p_schema_sha256 text,
  p_issue_time timestamptz,p_result_status text,p_document_sha256 text,p_mapping_snapshot jsonb,p_validation_errors jsonb
) returns table(preflight_run_id uuid,result_status text,created_at timestamptz)
language sql security invoker set search_path=''
as $function$
  select * from private.record_eta_invoice_preflight(
    p_company_id,p_invoice_id,p_schema_id,p_schema_sha256,p_issue_time,
    p_result_status,p_document_sha256,p_validation_errors
  );
$function$;

revoke all on function public.record_eta_invoice_preflight(uuid,uuid,uuid,text,timestamptz,text,text,jsonb,jsonb)
  from public,anon,authenticated;
grant execute on function public.record_eta_invoice_preflight(uuid,uuid,uuid,text,timestamptz,text,text,jsonb)
  to authenticated;
),
  mapping_snapshot jsonb not null check (jsonb_typeof(mapping_snapshot)='object'),
  validation_errors jsonb not null default '[]'::jsonb
    check (jsonb_typeof(validation_errors)='array' and pg_catalog.jsonb_array_length(validation_errors)<=50),
  actor_user_id uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique(company_id,id),
  foreign key (organization_id,company_id)
    references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,invoice_id)
    references public.commercial_invoices(company_id,id) on delete restrict,
  foreign key (company_id,schema_id)
    references public.eta_document_schemas(company_id,id) on delete restrict,
  check (pg_catalog.octet_length(validation_errors::text)<=20000)
);

create index eta_invoice_preflight_runs_invoice_idx
  on public.eta_invoice_preflight_runs(company_id,invoice_id,created_at desc);

alter table public.eta_invoice_preflight_runs enable row level security;
create policy eta_invoice_preflight_runs_member_read
  on public.eta_invoice_preflight_runs for select to authenticated
  using (exists (
    select 1 from public.organization_members m
    where m.organization_id=eta_invoice_preflight_runs.organization_id
      and m.user_id=(select auth.uid())
  ));

revoke all on public.eta_invoice_preflight_runs from public,anon,authenticated;
grant select on public.eta_invoice_preflight_runs to authenticated;
grant all on public.eta_invoice_preflight_runs to service_role;

create or replace function private.record_eta_invoice_preflight(
  p_company_id uuid,
  p_invoice_id uuid,
  p_schema_id uuid,
  p_schema_sha256 text,
  p_issue_time timestamptz,
  p_result_status text,
  p_document_sha256 text,
  p_validation_errors jsonb
) returns table(preflight_run_id uuid,result_status text,created_at timestamptz)
language plpgsql security definer set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_org uuid;
  v_role text;
  v_invoice public.commercial_invoices%rowtype;
  v_schema public.eta_document_schemas%rowtype;
  v_id uuid;
  v_created timestamptz;
begin
  if v_actor is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;

  select c.organization_id into v_org
    from public.companies c where c.id=p_company_id;
  if v_org is null then
    raise exception using errcode='42501',message='Company access denied';
  end if;

  select m.role into v_role from public.organization_members m
    where m.organization_id=v_org and m.user_id=v_actor;
  if v_role is null or v_role not in ('owner','admin','accountant') then
    raise exception using errcode='42501',message='ETA invoice preflight permission required';
  end if;

  select i.* into v_invoice from public.commercial_invoices i
    where i.id=p_invoice_id and i.company_id=p_company_id;
  if not found or v_invoice.document_type<>'sales_invoice'
    or v_invoice.currency<>'EGP'
    or v_invoice.status not in ('approved','journal_draft_created')
    or v_invoice.document_date<>(p_issue_time at time zone 'UTC')::date then
    raise exception using errcode='22023',message='Invoice is not eligible for ETA preflight';
  end if;

  select s.* into v_schema from public.eta_document_schemas s
    where s.id=p_schema_id and s.company_id=p_company_id
      and s.document_type='i' and s.schema_sha256=p_schema_sha256
      and (s.effective_from is null or s.effective_from<=p_issue_time)
      and (s.effective_to is null or s.effective_to>p_issue_time);
  if not found then
    raise exception using errcode='22023',message='ETA schema is not active for this invoice issue time';
  end if;

  if p_result_status not in ('valid','invalid')
    or p_document_sha256 is null or p_document_sha256 !~ '^[a-f0-9]{64}$'
    or p_validation_errors is null
    or pg_catalog.jsonb_typeof(p_validation_errors)<>'array'
    or pg_catalog.jsonb_array_length(p_validation_errors)>50
    or pg_catalog.octet_length(p_validation_errors::text)>20000
    or (p_result_status='valid' and pg_catalog.jsonb_array_length(p_validation_errors)>0) then
    raise exception using errcode='22023',message='Invalid ETA preflight evidence';
  end if;

  insert into public.eta_invoice_preflight_runs(
    organization_id,company_id,invoice_id,schema_id,schema_sha256,issue_time,
    result_status,document_sha256,validation_errors,actor_user_id
  ) values (
    v_org,p_company_id,p_invoice_id,p_schema_id,p_schema_sha256,p_issue_time,
    p_result_status,p_document_sha256,p_validation_errors,v_actor
  ) returning id,created_at into v_id,v_created;

  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values (
    v_org,p_company_id,v_actor,'eta.invoice_preflight.completed',
    'eta_invoice_preflight_run',v_id,
    pg_catalog.jsonb_build_object(
      'invoice_id',p_invoice_id,'schema_id',p_schema_id,
      'schema_sha256',p_schema_sha256,'document_sha256',p_document_sha256,
      'result_status',p_result_status,'issue_time',p_issue_time
    )
  );

  return query select v_id,p_result_status,v_created;
end;
$function$;

revoke all on function private.record_eta_invoice_preflight(uuid,uuid,uuid,text,timestamptz,text,text,jsonb)
  from public,anon,authenticated;
grant execute on function private.record_eta_invoice_preflight(uuid,uuid,uuid,text,timestamptz,text,text,jsonb)
  to authenticated;

create or replace function public.record_eta_invoice_preflight(
  p_company_id uuid,p_invoice_id uuid,p_schema_id uuid,p_schema_sha256 text,
  p_issue_time timestamptz,p_result_status text,p_document_sha256 text,p_validation_errors jsonb
) returns table(preflight_run_id uuid,result_status text,created_at timestamptz)
language sql security invoker set search_path=''
as $function$
  select * from private.record_eta_invoice_preflight(
    p_company_id,p_invoice_id,p_schema_id,p_schema_sha256,p_issue_time,
    p_result_status,p_document_sha256,p_validation_errors
  );
$function$;

revoke all on function public.record_eta_invoice_preflight(uuid,uuid,uuid,text,timestamptz,text,text,jsonb)
  from public,anon,authenticated;
grant execute on function public.record_eta_invoice_preflight(uuid,uuid,uuid,text,timestamptz,text,text,jsonb)
  to authenticated;
