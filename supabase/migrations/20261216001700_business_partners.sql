-- Tenant-scoped customer/supplier master data foundation.
create table if not exists public.business_partners (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id) on delete restrict,
 company_id uuid not null,
 partner_code text not null check (length(btrim(partner_code)) between 1 and 40),
 partner_type text not null check (partner_type in ('customer','supplier','both')),
 legal_name text not null check (length(btrim(legal_name)) between 2 and 200),
 display_name text,
 tax_registration_number text,
 email text,
 phone text,
 address text,
 currency char(3) not null default 'EGP' check (currency ~ '^[A-Z]{3}$'),
 payment_terms_days smallint not null default 0 check (payment_terms_days between 0 and 365),
 credit_limit numeric(20,4) not null default 0 check (credit_limit >= 0),
 is_active boolean not null default true,
 created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(company_id,id), unique(company_id,partner_code),
 foreign key(organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
 check (display_name is null or length(btrim(display_name)) between 1 and 200),
 check (tax_registration_number is null or length(btrim(tax_registration_number)) between 1 and 80),
 check (email is null or (length(email)<=254 and email=btrim(email) and email ~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$')),
 check (phone is null or (length(phone)<=40 and phone=btrim(phone))),
 check (address is null or length(address)<=1000)
);
create index if not exists business_partners_org_company_type_idx
 on public.business_partners(organization_id,company_id,partner_type,is_active);
create index if not exists business_partners_company_name_idx
 on public.business_partners(company_id,legal_name);
alter table public.business_partners enable row level security;
create policy "members_read_their_business_partners" on public.business_partners
 for select to authenticated using (exists (
  select 1 from public.organization_members m
  where m.organization_id=business_partners.organization_id and m.user_id=(select auth.uid())
 ));
revoke all privileges on public.business_partners from anon,authenticated;
grant select on public.business_partners to authenticated;

create or replace function private.create_business_partner(
 p_organization_id uuid,p_company_id uuid,p_partner_code text,p_partner_type text,
 p_legal_name text,p_display_name text default null,p_tax_registration_number text default null,
 p_email text default null,p_phone text default null,p_address text default null,
 p_currency text default 'EGP',p_payment_terms_days integer default 0,p_credit_limit numeric default 0
) returns table(partner_id uuid,company_id uuid,partner_code text,partner_type text,legal_name text)
language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid:=auth.uid(); v_role text; v_id uuid;
 v_code text:=pg_catalog.upper(pg_catalog.btrim(p_partner_code));
 v_name text:=pg_catalog.btrim(p_legal_name);
 v_currency text:=pg_catalog.upper(pg_catalog.btrim(p_currency));
begin
 if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
 select m.role into v_role from public.organization_members m
  where m.organization_id=p_organization_id and m.user_id=v_actor;
 if v_role is null or v_role not in ('owner','admin','accountant') then
  raise exception using errcode='42501',message='Accounting member access required';
 end if;
 if not exists(select 1 from public.companies c where c.id=p_company_id and c.organization_id=p_organization_id) then
  raise exception using errcode='42501',message='Company does not belong to organization';
 end if;
 if v_code is null or length(v_code) not between 1 and 40 or v_name is null or length(v_name) not between 2 and 200 then
  raise exception using errcode='22023',message='Invalid business partner code or legal name';
 end if;
 if p_partner_type not in ('customer','supplier','both') then
  raise exception using errcode='22023',message='Unsupported business partner type';
 end if;
 if v_currency !~ '^[A-Z]{3}$' then raise exception using errcode='22023',message='Currency must contain three letters'; end if;
 if p_payment_terms_days is null or p_payment_terms_days not between 0 and 365 then
  raise exception using errcode='22023',message='Payment terms must be between 0 and 365 days';
 end if;
 if p_credit_limit is null or p_credit_limit<0 or p_credit_limit>9999999999999999.9999 then
  raise exception using errcode='22023',message='Invalid credit limit';
 end if;
 insert into public.business_partners(organization_id,company_id,partner_code,partner_type,legal_name,
  display_name,tax_registration_number,email,phone,address,currency,payment_terms_days,credit_limit,created_by)
 values(p_organization_id,p_company_id,v_code,p_partner_type,v_name,
  nullif(btrim(p_display_name),''),nullif(btrim(p_tax_registration_number),''),p_email,p_phone,p_address,
  v_currency,p_payment_terms_days,p_credit_limit,v_actor) returning id into v_id;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(p_organization_id,p_company_id,v_actor,'business_partner.created','business_partner',v_id,
  pg_catalog.jsonb_build_object('partner_code',v_code,'partner_type',p_partner_type));
 return query select v_id,p_company_id,v_code,p_partner_type,v_name;
end;
$function$;
revoke all on function private.create_business_partner(uuid,uuid,text,text,text,text,text,text,text,text,text,integer,numeric) from public,anon,authenticated;
grant execute on function private.create_business_partner(uuid,uuid,text,text,text,text,text,text,text,text,text,integer,numeric) to authenticated;
create or replace function public.create_business_partner(
 p_organization_id uuid,p_company_id uuid,p_partner_code text,p_partner_type text,
 p_legal_name text,p_display_name text default null,p_tax_registration_number text default null,
 p_email text default null,p_phone text default null,p_address text default null,
 p_currency text default 'EGP',p_payment_terms_days integer default 0,p_credit_limit numeric default 0
) returns table(partner_id uuid,company_id uuid,partner_code text,partner_type text,legal_name text)
language sql security invoker set search_path=''
as $function$ select * from private.create_business_partner(
 p_organization_id,p_company_id,p_partner_code,p_partner_type,p_legal_name,p_display_name,
 p_tax_registration_number,p_email,p_phone,p_address,p_currency,p_payment_terms_days,p_credit_limit
); $function$;
revoke all on function public.create_business_partner(uuid,uuid,text,text,text,text,text,text,text,text,text,integer,numeric) from public,anon,authenticated;
grant execute on function public.create_business_partner(uuid,uuid,text,text,text,text,text,text,text,text,text,integer,numeric) to authenticated;
