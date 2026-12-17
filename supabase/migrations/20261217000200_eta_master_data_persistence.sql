-- Persist taxpayer-approved ETA master-data mappings and exact document schemas.
-- This migration stores configuration only: it does not sign, submit, or calculate tax.

create table public.eta_company_profiles (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  branch_code text not null check (length(btrim(branch_code)) between 1 and 40),
  issuer_type text not null check (length(btrim(issuer_type)) between 1 and 10),
  taxpayer_id text not null check (length(btrim(taxpayer_id)) between 1 and 80),
  legal_name text not null check (length(btrim(legal_name)) between 2 and 200),
  taxpayer_activity_code text not null check (length(btrim(taxpayer_activity_code)) between 1 and 20),
  address jsonb not null check (jsonb_typeof(address) = 'object'),
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  created_by uuid not null references auth.users(id) on delete restrict,
  approved_by uuid references auth.users(id) on delete restrict,
  approved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(company_id,id),
  unique(company_id,branch_code),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
  check ((status='approved' and approved_by is not null and approved_at is not null)
      or (status<>'approved' and approved_by is null and approved_at is null))
);

create table public.eta_partner_mappings (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  partner_id uuid not null,
  eta_party_type text not null check (length(btrim(eta_party_type)) between 1 and 10),
  eta_party_id text not null check (length(btrim(eta_party_id)) between 1 and 80),
  legal_name text not null check (length(btrim(legal_name)) between 2 and 200),
  address jsonb not null check (jsonb_typeof(address) = 'object'),
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  created_by uuid not null references auth.users(id) on delete restrict,
  approved_by uuid references auth.users(id) on delete restrict,
  approved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(company_id,id),
  unique(company_id,partner_id),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,partner_id) references public.business_partners(company_id,id) on delete restrict,
  check ((status='approved' and approved_by is not null and approved_at is not null)
      or (status<>'approved' and approved_by is null and approved_at is null))
);

create table public.eta_item_mappings (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  item_id uuid not null,
  eta_item_type text not null check (eta_item_type in ('GS1','EGS')),
  eta_item_code text not null check (length(btrim(eta_item_code)) between 1 and 100),
  eta_unit_type text not null check (length(btrim(eta_unit_type)) between 1 and 10),
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  created_by uuid not null references auth.users(id) on delete restrict,
  approved_by uuid references auth.users(id) on delete restrict,
  approved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(company_id,id),
  unique(company_id,item_id),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,item_id) references public.inventory_items(company_id,id) on delete restrict,
  check ((status='approved' and approved_by is not null and approved_at is not null)
      or (status<>'approved' and approved_by is null and approved_at is null))
);

-- Enable a tenant-preserving composite FK from ETA mappings to tax-code rows.
alter table public.company_tax_codes
  add constraint company_tax_codes_company_id_id_key unique (company_id,id);

create table public.eta_tax_mappings (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  tax_code_id uuid not null,
  eta_tax_type text not null check (length(btrim(eta_tax_type)) between 1 and 10),
  eta_sub_type text not null check (length(btrim(eta_sub_type)) between 1 and 10),
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  created_by uuid not null references auth.users(id) on delete restrict,
  approved_by uuid references auth.users(id) on delete restrict,
  approved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(company_id,id),
  unique(company_id,tax_code_id),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,tax_code_id) references public.company_tax_codes(company_id,id) on delete restrict,
  check ((status='approved' and approved_by is not null and approved_at is not null)
      or (status<>'approved' and approved_by is null and approved_at is null))
);

-- Persist the exact official schema payload and its digest per company/document version.
create table public.eta_document_schemas (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  document_type text not null check (length(btrim(document_type)) between 1 and 20),
  document_type_version text not null check (length(btrim(document_type_version)) between 1 and 20),
  schema_sha256 text not null check (schema_sha256 ~ '^[a-f0-9]{64}$'),
  schema_json jsonb not null check (jsonb_typeof(schema_json) = 'object'),
  effective_from timestamptz,
  effective_to timestamptz,
  retrieved_at timestamptz not null default now(),
  retrieved_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  unique(company_id,document_type,document_type_version,schema_sha256),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
  check (effective_to is null or effective_from is null or effective_to >= effective_from)
);

create index eta_partner_mappings_company_status_idx on public.eta_partner_mappings(company_id,status);
create index eta_item_mappings_company_status_idx on public.eta_item_mappings(company_id,status);
create index eta_tax_mappings_company_status_idx on public.eta_tax_mappings(company_id,status);
create index eta_document_schemas_company_type_idx on public.eta_document_schemas(company_id,document_type,document_type_version,retrieved_at desc);

alter table public.eta_company_profiles enable row level security;
alter table public.eta_partner_mappings enable row level security;
alter table public.eta_item_mappings enable row level security;
alter table public.eta_tax_mappings enable row level security;
alter table public.eta_document_schemas enable row level security;

create policy eta_company_profiles_member_read on public.eta_company_profiles for select to authenticated
using (exists(select 1 from public.organization_members m where m.organization_id=eta_company_profiles.organization_id and m.user_id=(select auth.uid())));
create policy eta_partner_mappings_member_read on public.eta_partner_mappings for select to authenticated
using (exists(select 1 from public.organization_members m where m.organization_id=eta_partner_mappings.organization_id and m.user_id=(select auth.uid())));
create policy eta_item_mappings_member_read on public.eta_item_mappings for select to authenticated
using (exists(select 1 from public.organization_members m where m.organization_id=eta_item_mappings.organization_id and m.user_id=(select auth.uid())));
create policy eta_tax_mappings_member_read on public.eta_tax_mappings for select to authenticated
using (exists(select 1 from public.organization_members m where m.organization_id=eta_tax_mappings.organization_id and m.user_id=(select auth.uid())));
create policy eta_document_schemas_member_read on public.eta_document_schemas for select to authenticated
using (exists(select 1 from public.organization_members m where m.organization_id=eta_document_schemas.organization_id and m.user_id=(select auth.uid())));

revoke all on public.eta_company_profiles,public.eta_partner_mappings,public.eta_item_mappings,public.eta_tax_mappings,public.eta_document_schemas from public,anon,authenticated;
grant select on public.eta_company_profiles,public.eta_partner_mappings,public.eta_item_mappings,public.eta_tax_mappings,public.eta_document_schemas to authenticated;
grant all on public.eta_company_profiles,public.eta_partner_mappings,public.eta_item_mappings,public.eta_tax_mappings,public.eta_document_schemas to service_role;

create or replace function private.approve_eta_master_data_mapping(
  p_company_id uuid,p_mapping_kind text,p_mapping_id uuid
) returns table(mapping_kind text,mapping_id uuid,status text,approved_by uuid)
language plpgsql security definer set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_org uuid;
  v_creator uuid;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;

  if p_mapping_kind='company_profile' then
    select x.organization_id,x.created_by into v_org,v_creator from public.eta_company_profiles x
      where x.id=p_mapping_id and x.company_id=p_company_id and x.status='pending' for update;
  elsif p_mapping_kind='partner' then
    select x.organization_id,x.created_by into v_org,v_creator from public.eta_partner_mappings x
      where x.id=p_mapping_id and x.company_id=p_company_id and x.status='pending' for update;
  elsif p_mapping_kind='item' then
    select x.organization_id,x.created_by into v_org,v_creator from public.eta_item_mappings x
      where x.id=p_mapping_id and x.company_id=p_company_id and x.status='pending' for update;
  elsif p_mapping_kind='tax' then
    select x.organization_id,x.created_by into v_org,v_creator from public.eta_tax_mappings x
      where x.id=p_mapping_id and x.company_id=p_company_id and x.status='pending' for update;
  else
    raise exception using errcode='22023',message='Unsupported ETA mapping kind';
  end if;

  if v_org is null then raise exception using errcode='P0002',message='Pending ETA mapping not found'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=v_org
    and m.user_id=v_actor and m.role in ('owner','admin','approver')) then
    raise exception using errcode='42501',message='ETA mapping approval permission required';
  end if;
  if v_creator=v_actor then raise exception using errcode='42501',message='Mapping creator cannot approve their own mapping'; end if;

  if p_mapping_kind='company_profile' then
    update public.eta_company_profiles as target set status='approved',approved_by=v_actor,approved_at=pg_catalog.now(),updated_at=pg_catalog.now()
      where target.id=p_mapping_id and target.company_id=p_company_id and target.status='pending';
  elsif p_mapping_kind='partner' then
    update public.eta_partner_mappings as target set status='approved',approved_by=v_actor,approved_at=pg_catalog.now(),updated_at=pg_catalog.now()
      where target.id=p_mapping_id and target.company_id=p_company_id and target.status='pending';
  elsif p_mapping_kind='item' then
    update public.eta_item_mappings as target set status='approved',approved_by=v_actor,approved_at=pg_catalog.now(),updated_at=pg_catalog.now()
      where target.id=p_mapping_id and target.company_id=p_company_id and target.status='pending';
  else
    update public.eta_tax_mappings as target set status='approved',approved_by=v_actor,approved_at=pg_catalog.now(),updated_at=pg_catalog.now()
      where target.id=p_mapping_id and target.company_id=p_company_id and target.status='pending';
  end if;

  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_org,p_company_id,v_actor,'eta.master_data_mapping.approved','eta_'||p_mapping_kind||'_mapping',p_mapping_id,
    pg_catalog.jsonb_build_object('mapping_kind',p_mapping_kind,'created_by',v_creator));

  return query select p_mapping_kind,p_mapping_id,'approved'::text,v_actor;
end;
$function$;

revoke all on function private.approve_eta_master_data_mapping(uuid,text,uuid) from public,anon,authenticated;
grant execute on function private.approve_eta_master_data_mapping(uuid,text,uuid) to authenticated;

create or replace function public.approve_eta_master_data_mapping(
  p_company_id uuid,p_mapping_kind text,p_mapping_id uuid
) returns table(mapping_kind text,mapping_id uuid,status text,approved_by uuid)
language sql security invoker set search_path=''
as $function$ select * from private.approve_eta_master_data_mapping(p_company_id,p_mapping_kind,p_mapping_id); $function$;

revoke all on function public.approve_eta_master_data_mapping(uuid,text,uuid) from public,anon,authenticated;
grant execute on function public.approve_eta_master_data_mapping(uuid,text,uuid) to authenticated;
