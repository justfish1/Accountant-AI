-- ACCOUNTANT AI initial relational schema (design baseline).
-- Apply only after a Supabase project is provisioned and reviewed.
-- No browser-facing grants are issued here. The application API owns writes.
-- All exposed public tables have RLS enabled; tenant reads require membership.

create table if not exists public.organizations (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) > 0),
  default_locale text not null default 'ar-EG',
  created_at timestamptz not null default now()
);

create table if not exists public.organization_members (
  organization_id uuid not null references public.organizations(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null check (role in ('owner', 'admin', 'accountant', 'approver', 'auditor')),
  created_at timestamptz not null default now(),
  primary key (organization_id, user_id)
);
create index if not exists organization_members_user_idx
  on public.organization_members(user_id, organization_id);

create table if not exists public.companies (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  legal_name text not null check (length(btrim(legal_name)) > 0),
  country_code char(2) not null default 'EG',
  base_currency char(3) not null default 'EGP',
  fiscal_year_start_month smallint not null default 1
    check (fiscal_year_start_month between 1 and 12),
  created_at timestamptz not null default now(),
  unique (organization_id, id),
  unique (organization_id, legal_name)
);
create index if not exists companies_org_idx on public.companies(organization_id);

create table if not exists public.branches (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  company_id uuid not null,
  name text not null check (length(btrim(name)) > 0),
  created_at timestamptz not null default now(),
  unique (company_id, id),
  unique (company_id, name),
  foreign key (organization_id, company_id)
    references public.companies(organization_id, id) on delete restrict
);
create index if not exists branches_org_company_idx
  on public.branches(organization_id, company_id);

create table if not exists public.accounting_periods (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  company_id uuid not null,
  name text not null,
  starts_on date not null,
  ends_on date not null,
  status text not null default 'open' check (status in ('open', 'closed')),
  created_at timestamptz not null default now(),
  unique (company_id, id),
  check (ends_on >= starts_on),
  foreign key (organization_id, company_id)
    references public.companies(organization_id, id) on delete restrict
);
create index if not exists accounting_periods_company_dates_idx
  on public.accounting_periods(company_id, starts_on, ends_on);

create table if not exists public.accounts (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  company_id uuid not null,
  code text not null check (length(btrim(code)) > 0),
  name text not null check (length(btrim(name)) > 0),
  account_type text not null check (
    account_type in ('asset', 'liability', 'equity', 'revenue', 'expense')
  ),
  parent_account_id uuid,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (company_id, id),
  unique (company_id, code),
  foreign key (organization_id, company_id)
    references public.companies(organization_id, id) on delete restrict,
  foreign key (company_id, parent_account_id)
    references public.accounts(company_id, id) on delete restrict
);
create index if not exists accounts_org_company_idx on public.accounts(organization_id, company_id);

create table if not exists public.journal_entries (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  company_id uuid not null,
  period_id uuid not null,
  entry_number bigint,
  entry_date date not null,
  description text not null check (length(btrim(description)) > 0),
  status text not null default 'draft'
    check (status in ('draft', 'approved', 'posted', 'reversed')),
  source_document_id uuid,
  created_by uuid references auth.users(id) on delete set null,
  approved_by uuid references auth.users(id) on delete set null,
  posted_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  approved_at timestamptz,
  posted_at timestamptz,
  reversal_of_entry_id uuid,
  unique (company_id, id),
  unique (company_id, entry_number),
  foreign key (organization_id, company_id)
    references public.companies(organization_id, id) on delete restrict,
  foreign key (company_id, period_id)
    references public.accounting_periods(company_id, id) on delete restrict,
  foreign key (company_id, reversal_of_entry_id)
    references public.journal_entries(company_id, id) on delete restrict,
  check (reversal_of_entry_id is null or reversal_of_entry_id <> id),
  check (
    (status <> 'posted') or
    (posted_by is not null and posted_at is not null and entry_number is not null)
  )
);
create index if not exists journal_entries_company_date_idx
  on public.journal_entries(company_id, entry_date desc);
create index if not exists journal_entries_org_status_idx
  on public.journal_entries(organization_id, status);

create table if not exists public.journal_entry_lines (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  company_id uuid not null,
  journal_entry_id uuid not null,
  line_number integer not null check (line_number > 0),
  account_id uuid not null,
  description text,
  debit numeric(20, 4) not null default 0 check (debit >= 0),
  credit numeric(20, 4) not null default 0 check (credit >= 0),
  created_at timestamptz not null default now(),
  unique (journal_entry_id, line_number),
  foreign key (organization_id, company_id)
    references public.companies(organization_id, id) on delete restrict,
  foreign key (company_id, journal_entry_id)
    references public.journal_entries(company_id, id) on delete restrict,
  foreign key (company_id, account_id)
    references public.accounts(company_id, id) on delete restrict,
  check ((debit > 0 and credit = 0) or (credit > 0 and debit = 0))
);
create index if not exists journal_lines_entry_idx
  on public.journal_entry_lines(company_id, journal_entry_id);
create index if not exists journal_lines_account_idx
  on public.journal_entry_lines(company_id, account_id);

create table if not exists public.audit_events (
  id bigint generated always as identity primary key,
  organization_id uuid not null references public.organizations(id) on delete restrict,
  company_id uuid,
  actor_user_id uuid references auth.users(id) on delete set null,
  event_type text not null,
  entity_type text not null,
  entity_id uuid,
  details jsonb not null default '{}'::jsonb,
  occurred_at timestamptz not null default now(),
  foreign key (organization_id, company_id)
    references public.companies(organization_id, id) on delete restrict
);
create index if not exists audit_events_org_time_idx
  on public.audit_events(organization_id, occurred_at desc);
create index if not exists audit_events_entity_idx
  on public.audit_events(entity_type, entity_id);

-- RLS is enabled on every public table. The API will perform writes using
-- a server-side database role and must still enforce authorization explicitly.
alter table public.organizations enable row level security;
alter table public.organization_members enable row level security;
alter table public.companies enable row level security;
alter table public.branches enable row level security;
alter table public.accounting_periods enable row level security;
alter table public.accounts enable row level security;
alter table public.journal_entries enable row level security;
alter table public.journal_entry_lines enable row level security;
alter table public.audit_events enable row level security;

-- Members can inspect their own membership rows; no client-side membership
-- creation or role changes are allowed in this first schema baseline.
create policy "members_read_own_memberships"
  on public.organization_members for select to authenticated
  using ((select auth.uid()) = user_id);

create policy "members_read_their_organizations"
  on public.organizations for select to authenticated
  using (exists (
    select 1 from public.organization_members m
    where m.organization_id = organizations.id
      and m.user_id = (select auth.uid())
  ));

create policy "members_read_their_companies"
  on public.companies for select to authenticated
  using (exists (
    select 1 from public.organization_members m
    where m.organization_id = companies.organization_id
      and m.user_id = (select auth.uid())
  ));

create policy "members_read_their_branches"
  on public.branches for select to authenticated
  using (exists (
    select 1 from public.organization_members m
    where m.organization_id = branches.organization_id
      and m.user_id = (select auth.uid())
  ));

create policy "members_read_their_periods"
  on public.accounting_periods for select to authenticated
  using (exists (
    select 1 from public.organization_members m
    where m.organization_id = accounting_periods.organization_id
      and m.user_id = (select auth.uid())
  ));

create policy "members_read_their_accounts"
  on public.accounts for select to authenticated
  using (exists (
    select 1 from public.organization_members m
    where m.organization_id = accounts.organization_id
      and m.user_id = (select auth.uid())
  ));

create policy "members_read_their_journal_entries"
  on public.journal_entries for select to authenticated
  using (exists (
    select 1 from public.organization_members m
    where m.organization_id = journal_entries.organization_id
      and m.user_id = (select auth.uid())
  ));

create policy "members_read_their_journal_lines"
  on public.journal_entry_lines for select to authenticated
  using (exists (
    select 1 from public.organization_members m
    where m.organization_id = journal_entry_lines.organization_id
      and m.user_id = (select auth.uid())
  ));

create policy "members_read_their_audit_events"
  on public.audit_events for select to authenticated
  using (exists (
    select 1 from public.organization_members m
    where m.organization_id = audit_events.organization_id
      and m.user_id = (select auth.uid())
  ));

-- Deliberately no INSERT/UPDATE/DELETE policies for authenticated users.
-- Posted-entry immutability and balanced posting are enforced by the API
-- transaction/domain service in addition to database constraints.

-- Covering indexes for foreign keys (added after database advisor review).
create index if not exists accounting_periods_org_company_fk_idx on public.accounting_periods(organization_id, company_id);
create index if not exists accounting_periods_org_fk_idx on public.accounting_periods(organization_id);
create index if not exists accounts_company_parent_fk_idx on public.accounts(company_id, parent_account_id);
create index if not exists audit_events_actor_fk_idx on public.audit_events(actor_user_id);
create index if not exists audit_events_org_company_fk_idx on public.audit_events(organization_id, company_id);
create index if not exists journal_entries_approved_by_fk_idx on public.journal_entries(approved_by);
create index if not exists journal_entries_company_period_fk_idx on public.journal_entries(company_id, period_id);
create index if not exists journal_entries_company_reversal_fk_idx on public.journal_entries(company_id, reversal_of_entry_id);
create index if not exists journal_entries_created_by_fk_idx on public.journal_entries(created_by);
create index if not exists journal_entries_org_company_fk_idx on public.journal_entries(organization_id, company_id);
create index if not exists journal_entries_posted_by_fk_idx on public.journal_entries(posted_by);
create index if not exists journal_lines_org_company_fk_idx on public.journal_entry_lines(organization_id, company_id);
create index if not exists journal_lines_org_fk_idx on public.journal_entry_lines(organization_id);

-- Restrict Data API privileges in addition to RLS. Authenticated users may
-- read only through membership-scoped policies; writes stay server-side.
revoke all privileges on all tables in schema public from anon, authenticated;
grant select on all tables in schema public to authenticated;
revoke all privileges on all sequences in schema public from anon, authenticated;
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke all on sequences from anon, authenticated;

-- Atomic self-service organization onboarding. The SECURITY DEFINER
-- implementation lives in a non-exposed schema. The public RPC wrapper is
-- SECURITY INVOKER and can only execute for authenticated users.
create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

create or replace function private.create_organization(
  p_name text,
  p_default_locale text default 'ar-EG'
)
returns table (
  organization_id uuid,
  organization_name text,
  member_role text
)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid;
  v_organization_id uuid;
  v_name text;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception using errcode = '42501', message = 'Authentication required';
  end if;

  v_name := pg_catalog.btrim(p_name);
  if v_name is null or pg_catalog.length(v_name) < 2 or pg_catalog.length(v_name) > 160 then
    raise exception using errcode = '22023', message = 'Organization name must be between 2 and 160 characters';
  end if;

  if p_default_locale is null or p_default_locale not in ('ar-EG', 'en-US') then
    raise exception using errcode = '22023', message = 'Unsupported organization locale';
  end if;

  insert into public.organizations(name, default_locale)
  values (v_name, p_default_locale)
  returning id into v_organization_id;

  insert into public.organization_members(organization_id, user_id, role)
  values (v_organization_id, v_user_id, 'owner');

  return query select v_organization_id, v_name, 'owner'::text;
end;
$function$;

revoke all on function private.create_organization(text, text) from public, anon, authenticated;
grant execute on function private.create_organization(text, text) to authenticated;

create or replace function public.create_organization(
  p_name text,
  p_default_locale text default 'ar-EG'
)
returns table (
  organization_id uuid,
  organization_name text,
  member_role text
)
language sql
security invoker
set search_path = ''
as $function$
  select * from private.create_organization(p_name, p_default_locale);
$function$;

revoke all on function public.create_organization(text, text) from public, anon, authenticated;
grant execute on function public.create_organization(text, text) to authenticated;

-- Company creation is restricted to organization owners/admins and is
-- performed atomically by a private SECURITY DEFINER implementation.
create or replace function private.create_company(
  p_organization_id uuid,
  p_legal_name text,
  p_country_code text default 'EG',
  p_base_currency text default 'EGP',
  p_fiscal_year_start_month integer default 1
)
returns table (
  company_id uuid,
  organization_id uuid,
  legal_name text,
  country_code text,
  base_currency text
)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid;
  v_company_id uuid;
  v_legal_name text;
  v_country_code text;
  v_currency text;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception using errcode = '42501', message = 'Authentication required';
  end if;

  if not exists (
    select 1 from public.organization_members m
    where m.organization_id = p_organization_id
      and m.user_id = v_user_id
      and m.role in ('owner', 'admin')
  ) then
    raise exception using errcode = '42501', message = 'Organization administrator access required';
  end if;

  v_legal_name := pg_catalog.btrim(p_legal_name);
  v_country_code := pg_catalog.upper(pg_catalog.btrim(p_country_code));
  v_currency := pg_catalog.upper(pg_catalog.btrim(p_base_currency));

  if v_legal_name is null or pg_catalog.length(v_legal_name) < 2 or pg_catalog.length(v_legal_name) > 200 then
    raise exception using errcode = '22023', message = 'Company name must be between 2 and 200 characters';
  end if;
  if v_country_code !~ '^[A-Z]{2}$' then
    raise exception using errcode = '22023', message = 'Country code must contain two letters';
  end if;
  if v_currency !~ '^[A-Z]{3}$' then
    raise exception using errcode = '22023', message = 'Currency must contain three letters';
  end if;
  if p_fiscal_year_start_month < 1 or p_fiscal_year_start_month > 12 then
    raise exception using errcode = '22023', message = 'Fiscal year start month must be between 1 and 12';
  end if;

  insert into public.companies(
    organization_id, legal_name, country_code, base_currency, fiscal_year_start_month
  )
  values (
    p_organization_id, v_legal_name, v_country_code, v_currency, p_fiscal_year_start_month
  )
  returning id into v_company_id;

  return query select v_company_id, p_organization_id, v_legal_name, v_country_code, v_currency;
end;
$function$;

revoke all on function private.create_company(uuid, text, text, text, integer) from public, anon, authenticated;
grant execute on function private.create_company(uuid, text, text, text, integer) to authenticated;

create or replace function public.create_company(
  p_organization_id uuid,
  p_legal_name text,
  p_country_code text default 'EG',
  p_base_currency text default 'EGP',
  p_fiscal_year_start_month integer default 1
)
returns table (
  company_id uuid,
  organization_id uuid,
  legal_name text,
  country_code text,
  base_currency text
)
language sql
security invoker
set search_path = ''
as $function$
  select * from private.create_company(
    p_organization_id, p_legal_name, p_country_code, p_base_currency, p_fiscal_year_start_month
  );
$function$;

revoke all on function public.create_company(uuid, text, text, text, integer) from public, anon, authenticated;
grant execute on function public.create_company(uuid, text, text, text, integer) to authenticated;



-- Server-side creation APIs for chart-of-accounts and accounting periods.
-- Implementations are isolated in the non-exposed private schema. Public
-- wrappers run as invoker; writes require a verified organization member.
create or replace function private.create_account(
  p_organization_id uuid,p_company_id uuid,p_code text,p_name text,
  p_account_type text,p_parent_account_id uuid default null
)
returns table(account_id uuid,company_id uuid,code text,name text,account_type text,parent_account_id uuid,is_active boolean)
language plpgsql security definer set search_path=''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_code text := pg_catalog.btrim(p_code);
  v_name text := pg_catalog.btrim(p_name);
  v_account_id uuid;
begin
  if v_user_id is null then raise exception using errcode='42501',message='Authentication required'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=p_organization_id
    and m.user_id=v_user_id and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;
  if not exists(select 1 from public.companies c where c.id=p_company_id and c.organization_id=p_organization_id) then
    raise exception using errcode='22023',message='Company does not belong to organization';
  end if;
  if v_code is null or pg_catalog.length(v_code) not between 1 and 40
     or v_name is null or pg_catalog.length(v_name) not between 1 and 160 then
    raise exception using errcode='22023',message='Invalid account code or name';
  end if;
  if p_account_type not in ('asset','liability','equity','revenue','expense') then
    raise exception using errcode='22023',message='Unsupported account type';
  end if;
  if p_parent_account_id is not null and not exists(select 1 from public.accounts a
    where a.id=p_parent_account_id and a.company_id=p_company_id
      and a.organization_id=p_organization_id and a.account_type=p_account_type) then
    raise exception using errcode='22023',message='Parent account must exist in this company and have the same type';
  end if;
  insert into public.accounts(organization_id,company_id,code,name,account_type,parent_account_id)
  values(p_organization_id,p_company_id,v_code,v_name,p_account_type,p_parent_account_id)
  returning id into v_account_id;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(p_organization_id,p_company_id,v_user_id,'account.created','account',v_account_id,
    pg_catalog.jsonb_build_object('code',v_code,'account_type',p_account_type));
  return query select a.id,a.company_id,a.code,a.name,a.account_type,a.parent_account_id,a.is_active
    from public.accounts a where a.id=v_account_id;
end;
$function$;
revoke all on function private.create_account(uuid,uuid,text,text,text,uuid) from public,anon,authenticated;
grant execute on function private.create_account(uuid,uuid,text,text,text,uuid) to authenticated;

create or replace function public.create_account(
  p_organization_id uuid,p_company_id uuid,p_code text,p_name text,
  p_account_type text,p_parent_account_id uuid default null
)
returns table(account_id uuid,company_id uuid,code text,name text,account_type text,parent_account_id uuid,is_active boolean)
language sql security invoker set search_path=''
as $function$ select * from private.create_account(p_organization_id,p_company_id,p_code,p_name,p_account_type,p_parent_account_id); $function$;
revoke all on function public.create_account(uuid,uuid,text,text,text,uuid) from public,anon,authenticated;
grant execute on function public.create_account(uuid,uuid,text,text,text,uuid) to authenticated;


create or replace function private.create_accounting_period(
  p_organization_id uuid,p_company_id uuid,p_name text,p_starts_on date,p_ends_on date
)
returns table(period_id uuid,company_id uuid,name text,starts_on date,ends_on date,status text)
language plpgsql security definer set search_path=''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_name text := pg_catalog.btrim(p_name);
  v_period_id uuid;
begin
  if v_user_id is null then raise exception using errcode='42501',message='Authentication required'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=p_organization_id
    and m.user_id=v_user_id and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;
  if not exists(select 1 from public.companies c where c.id=p_company_id and c.organization_id=p_organization_id) then
    raise exception using errcode='22023',message='Company does not belong to organization';
  end if;
  if v_name is null or pg_catalog.length(v_name) not between 1 and 100
     or p_starts_on is null or p_ends_on is null or p_ends_on<p_starts_on then
    raise exception using errcode='22023',message='Invalid accounting period details';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_company_id::text,0));
  if exists(select 1 from public.accounting_periods ap where ap.company_id=p_company_id
    and pg_catalog.daterange(ap.starts_on,ap.ends_on,'[]') &&
        pg_catalog.daterange(p_starts_on,p_ends_on,'[]')) then
    raise exception using errcode='23P01',message='Accounting period overlaps an existing period';
  end if;
  insert into public.accounting_periods(organization_id,company_id,name,starts_on,ends_on)
  values(p_organization_id,p_company_id,v_name,p_starts_on,p_ends_on) returning id into v_period_id;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(p_organization_id,p_company_id,v_user_id,'accounting_period.created','accounting_period',v_period_id,
    pg_catalog.jsonb_build_object('starts_on',p_starts_on,'ends_on',p_ends_on));
  return query select ap.id,ap.company_id,ap.name,ap.starts_on,ap.ends_on,ap.status
    from public.accounting_periods ap where ap.id=v_period_id;
end;
$function$;
revoke all on function private.create_accounting_period(uuid,uuid,text,date,date) from public,anon,authenticated;
grant execute on function private.create_accounting_period(uuid,uuid,text,date,date) to authenticated;

create or replace function public.create_accounting_period(
  p_organization_id uuid,p_company_id uuid,p_name text,p_starts_on date,p_ends_on date
)
returns table(period_id uuid,company_id uuid,name text,starts_on date,ends_on date,status text)
language sql security invoker set search_path=''
as $function$ select * from private.create_accounting_period(p_organization_id,p_company_id,p_name,p_starts_on,p_ends_on); $function$;
revoke all on function public.create_accounting_period(uuid,uuid,text,date,date) from public,anon,authenticated;
grant execute on function public.create_accounting_period(uuid,uuid,text,date,date) to authenticated;



-- Posted-only trial balance read model. SECURITY INVOKER is required so the
-- underlying membership-scoped RLS policies are evaluated for the caller.
create or replace view public.trial_balance
with (security_invoker=true)
as
select
  a.organization_id,
  a.company_id,
  a.id as account_id,
  a.code as account_code,
  a.name as account_name,
  a.account_type,
  coalesce(sum(case when je.status='posted' then l.debit else 0 end),0)::numeric(20,4) as total_debit,
  coalesce(sum(case when je.status='posted' then l.credit else 0 end),0)::numeric(20,4) as total_credit,
  greatest(coalesce(sum(case when je.status='posted' then l.debit else 0 end),0) -
           coalesce(sum(case when je.status='posted' then l.credit else 0 end),0),0)::numeric(20,4) as debit_balance,
  greatest(coalesce(sum(case when je.status='posted' then l.credit else 0 end),0) -
           coalesce(sum(case when je.status='posted' then l.debit else 0 end),0),0)::numeric(20,4) as credit_balance
from public.accounts a
left join public.journal_entry_lines l on l.account_id=a.id and l.company_id=a.company_id
left join public.journal_entries je on je.id=l.journal_entry_id and je.company_id=l.company_id
group by a.organization_id,a.company_id,a.id,a.code,a.name,a.account_type;

revoke all on public.trial_balance from anon,authenticated;
grant select on public.trial_balance to authenticated;


-- Posted-only general ledger read model; invoker security preserves base-table RLS.
create or replace view public.general_ledger
with (security_invoker=true)
as
select je.organization_id,je.company_id,je.id as journal_entry_id,je.entry_number,
  je.entry_date,je.description as entry_description,je.status,
  l.id as line_id,l.line_number,l.account_id,a.code as account_code,a.name as account_name,
  l.description as line_description,l.debit,l.credit
from public.journal_entries je
join public.journal_entry_lines l on l.journal_entry_id=je.id and l.company_id=je.company_id
join public.accounts a on a.id=l.account_id and a.company_id=l.company_id
where je.status='posted';

revoke all on public.general_ledger from anon,authenticated;
grant select on public.general_ledger to authenticated;
