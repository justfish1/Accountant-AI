-- Recurring journal templates. Generation only ever creates a DRAFT journal;
-- approval and posting stay separate, human actions.
create table public.recurring_journal_templates (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  company_id uuid not null references public.companies(id) on delete cascade,
  name text not null check (length(btrim(name)) between 1 and 120),
  description text not null check (length(btrim(description)) between 1 and 500),
  frequency text not null check (frequency in ('monthly','quarterly','yearly')),
  start_date date not null,
  end_date date check (end_date is null or end_date>=start_date),
  runs_count integer not null default 0 check (runs_count>=0),
  next_run_date date not null,
  lines jsonb not null,
  is_active boolean not null default true,
  created_by uuid not null,
  created_at timestamptz not null default now(),
  unique (company_id,name)
);
create table public.recurring_journal_runs (
  template_id uuid not null references public.recurring_journal_templates(id) on delete cascade,
  run_date date not null,
  organization_id uuid not null references public.organizations(id) on delete cascade,
  company_id uuid not null references public.companies(id) on delete cascade,
  journal_entry_id uuid not null unique references public.journal_entries(id),
  created_by uuid not null,
  created_at timestamptz not null default now(),
  primary key (template_id,run_date)
);
alter table public.recurring_journal_templates enable row level security;
alter table public.recurring_journal_runs enable row level security;
revoke all on public.recurring_journal_templates, public.recurring_journal_runs from anon, authenticated;
grant select on public.recurring_journal_templates, public.recurring_journal_runs to authenticated;
create policy recurring_templates_member_read on public.recurring_journal_templates for select to authenticated
  using (exists(select 1 from public.organization_members m
    where m.organization_id=recurring_journal_templates.organization_id and m.user_id=(select auth.uid())));
create policy recurring_runs_member_read on public.recurring_journal_runs for select to authenticated
  using (exists(select 1 from public.organization_members m
    where m.organization_id=recurring_journal_runs.organization_id and m.user_id=(select auth.uid())));

create or replace function private.create_recurring_journal(
  p_organization_id uuid,p_company_id uuid,p_name text,p_description text,
  p_frequency text,p_start_date date,p_end_date date,p_lines jsonb
)
returns uuid
language plpgsql security definer set search_path=''
as $function$
declare
  v_user uuid:=auth.uid(); v_id uuid; v_line jsonb; v_account uuid;
  v_debit numeric; v_credit numeric; v_total_debit numeric:=0; v_total_credit numeric:=0;
begin
  if v_user is null or not exists(select 1 from public.organization_members m
    where m.organization_id=p_organization_id and m.user_id=v_user
      and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;
  if not exists(select 1 from public.companies c where c.id=p_company_id and c.organization_id=p_organization_id) then
    raise exception using errcode='22023',message='Company does not belong to organization';
  end if;
  if p_start_date is null or p_frequency is null or p_lines is null
    or pg_catalog.jsonb_typeof(p_lines)<>'array'
    or pg_catalog.jsonb_array_length(p_lines) not between 2 and 500 then
    raise exception using errcode='22023',message='Start date, frequency and 2 to 500 lines are required';
  end if;
  for v_line in select value from pg_catalog.jsonb_array_elements(p_lines)
  loop
    begin
      v_account:=(v_line->>'account_id')::uuid;
      v_debit:=coalesce((v_line->>'debit')::numeric,0);
      v_credit:=coalesce((v_line->>'credit')::numeric,0);
    exception when others then
      raise exception using errcode='22023',message='Invalid journal line data';
    end;
    if v_debit<0 or v_credit<0 or (v_debit>0)=(v_credit>0)
      or v_debit<>round(v_debit,4) or v_credit<>round(v_credit,4) then
      raise exception using errcode='22023',message='Each journal line must have one positive debit or credit with at most 4 decimals';
    end if;
    if not exists(select 1 from public.accounts a where a.id=v_account and a.company_id=p_company_id
      and a.organization_id=p_organization_id and a.is_active) then
      raise exception using errcode='22023',message='Journal line account is unavailable or inactive';
    end if;
    v_total_debit:=v_total_debit+v_debit; v_total_credit:=v_total_credit+v_credit;
  end loop;
  if v_total_debit<>v_total_credit then
    raise exception using errcode='22023',message='Journal entry must be balanced and non-zero';
  end if;

  insert into public.recurring_journal_templates(
    organization_id,company_id,name,description,frequency,start_date,end_date,next_run_date,lines,created_by)
  values(p_organization_id,p_company_id,pg_catalog.btrim(p_name),pg_catalog.btrim(p_description),
    p_frequency,p_start_date,p_end_date,p_start_date,p_lines,v_user)
  returning id into v_id;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id)
  values(p_organization_id,p_company_id,v_user,'recurring_journal.created','recurring_journal_template',v_id);
  return v_id;
end;
$function$;

create or replace function private.generate_recurring_journal(p_company_id uuid,p_template_id uuid)
returns table(entry_id uuid,run_date date,next_run_date date)
language plpgsql security definer set search_path=''
as $function$
declare
  v_user uuid:=auth.uid(); v_t public.recurring_journal_templates%rowtype;
  v_period uuid; v_entry uuid; v_next date; v_step integer;
begin
  -- The row lock makes a double click produce one draft per due date.
  select * into v_t from public.recurring_journal_templates t
    where t.id=p_template_id and t.company_id=p_company_id for update;
  if not found or v_user is null or not exists(select 1 from public.organization_members m
    where m.organization_id=v_t.organization_id and m.user_id=v_user
      and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;
  if not v_t.is_active then
    raise exception using errcode='22023',message='Recurring journal is paused';
  end if;
  if v_t.next_run_date>current_date then
    raise exception using errcode='22023',message='Recurring journal is not due yet';
  end if;
  if v_t.end_date is not null and v_t.next_run_date>v_t.end_date then
    raise exception using errcode='22023',message='Recurring journal has ended';
  end if;
  select ap.id into v_period from public.accounting_periods ap
    where ap.company_id=p_company_id and ap.status='open'
      and v_t.next_run_date between ap.starts_on and ap.ends_on
    order by ap.starts_on limit 1;
  if v_period is null then
    raise exception using errcode='22023',message='Entry date must be inside an open accounting period';
  end if;

  select d.entry_id into v_entry from private.create_journal_draft(
    v_t.organization_id,p_company_id,v_period,v_t.next_run_date,v_t.description,v_t.lines) d;
  insert into public.recurring_journal_runs(template_id,run_date,organization_id,company_id,journal_entry_id,created_by)
  values(v_t.id,v_t.next_run_date,v_t.organization_id,p_company_id,v_entry,v_user);

  v_step:=case v_t.frequency when 'monthly' then 1 when 'quarterly' then 3 else 12 end;
  -- Counted from start_date so that month-end schedules do not drift (31 Jan, 28 Feb, 31 Mar).
  v_next:=(v_t.start_date+pg_catalog.make_interval(months=>v_step*(v_t.runs_count+1)))::date;
  update public.recurring_journal_templates t
    set runs_count=t.runs_count+1,next_run_date=v_next where t.id=v_t.id;
  return query select v_entry,v_t.next_run_date,v_next;
end;
$function$;

create or replace function private.set_recurring_journal_active(p_company_id uuid,p_template_id uuid,p_is_active boolean)
returns boolean
language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_org uuid;
begin
  select t.organization_id into v_org from public.recurring_journal_templates t
    where t.id=p_template_id and t.company_id=p_company_id for update;
  if v_org is null or v_user is null or p_is_active is null
    or not exists(select 1 from public.organization_members m where m.organization_id=v_org
      and m.user_id=v_user and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;
  update public.recurring_journal_templates t set is_active=p_is_active where t.id=p_template_id;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id)
  values(v_org,p_company_id,v_user,
    case when p_is_active then 'recurring_journal.resumed' else 'recurring_journal.paused' end,
    'recurring_journal_template',p_template_id);
  return p_is_active;
end;
$function$;

create or replace function public.create_recurring_journal(
  p_organization_id uuid,p_company_id uuid,p_name text,p_description text,
  p_frequency text,p_start_date date,p_end_date date,p_lines jsonb)
returns uuid language sql security invoker set search_path=''
as $function$ select private.create_recurring_journal(p_organization_id,p_company_id,p_name,p_description,p_frequency,p_start_date,p_end_date,p_lines); $function$;
create or replace function public.generate_recurring_journal(p_company_id uuid,p_template_id uuid)
returns table(entry_id uuid,run_date date,next_run_date date) language sql security invoker set search_path=''
as $function$ select * from private.generate_recurring_journal(p_company_id,p_template_id); $function$;
create or replace function public.set_recurring_journal_active(p_company_id uuid,p_template_id uuid,p_is_active boolean)
returns boolean language sql security invoker set search_path=''
as $function$ select private.set_recurring_journal_active(p_company_id,p_template_id,p_is_active); $function$;

do $grants$
declare f text;
begin
  foreach f in array array[
    'create_recurring_journal(uuid,uuid,text,text,text,date,date,jsonb)',
    'generate_recurring_journal(uuid,uuid)',
    'set_recurring_journal_active(uuid,uuid,boolean)']
  loop
    execute pg_catalog.format('revoke all on function public.%s from public,anon,authenticated',f);
    execute pg_catalog.format('revoke all on function private.%s from public,anon,authenticated',f);
    execute pg_catalog.format('grant execute on function public.%s to authenticated',f);
    execute pg_catalog.format('grant execute on function private.%s to authenticated',f);
  end loop;
end;
$grants$;
