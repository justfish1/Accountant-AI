-- Approved monthly revenue/expense budgets with posted-ledger actuals.
create table public.financial_budgets (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  name text not null check (length(btrim(name)) between 1 and 160),
  starts_on date not null,
  ends_on date not null,
  status text not null default 'draft' check (status in ('draft','approved')),
  created_by uuid not null references auth.users(id) on delete restrict,
  approved_by uuid references auth.users(id) on delete restrict,
  approved_at timestamptz,
  created_at timestamptz not null default now(),
  unique (company_id,id),
  unique (company_id,name),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
  check (starts_on <= ends_on),
  check (date_trunc('month',starts_on::timestamp)::date=starts_on),
  check (ends_on=(date_trunc('month',ends_on::timestamp)+interval '1 month - 1 day')::date),
  check (((extract(year from ends_on)-extract(year from starts_on))*12
    + extract(month from ends_on)-extract(month from starts_on)+1) between 1 and 12),
  check ((status='draft' and approved_by is null and approved_at is null)
    or (status='approved' and approved_by is not null and approved_at is not null))
);
create table public.financial_budget_lines (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  budget_id uuid not null,
  account_id uuid not null,
  month_start date not null,
  budget_amount numeric(20,4) not null check (budget_amount>0),
  created_at timestamptz not null default now(),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,budget_id) references public.financial_budgets(company_id,id) on delete restrict,
  foreign key (company_id,account_id) references public.accounts(company_id,id) on delete restrict,
  check (date_trunc('month',month_start::timestamp)::date=month_start),
  unique (company_id,budget_id,account_id,month_start)
);
create index financial_budgets_company_status_idx on public.financial_budgets(company_id,status,starts_on);
create index financial_budget_lines_company_month_idx on public.financial_budget_lines(company_id,month_start,account_id);

alter table public.financial_budgets enable row level security;
alter table public.financial_budget_lines enable row level security;
create policy financial_budgets_member_read on public.financial_budgets for select to authenticated
using (exists(select 1 from public.organization_members m where m.organization_id=financial_budgets.organization_id and m.user_id=(select auth.uid())));
create policy financial_budget_lines_member_read on public.financial_budget_lines for select to authenticated
using (exists(select 1 from public.organization_members m where m.organization_id=financial_budget_lines.organization_id and m.user_id=(select auth.uid())));
revoke all on public.financial_budgets,public.financial_budget_lines from anon,authenticated;
grant select on public.financial_budgets,public.financial_budget_lines to authenticated;

create or replace view public.budget_vs_actual with (security_invoker=true) as
select b.organization_id,b.company_id,b.id as budget_id,b.name as budget_name,
  b.status as budget_status,l.id as budget_line_id,l.account_id,a.code as account_code,
  a.name as account_name,a.account_type,l.month_start,l.budget_amount,
  coalesce(sum(case when a.account_type='revenue' then jl.credit-jl.debit
                    else jl.debit-jl.credit end),0)::numeric(20,4) as actual_amount,
  (coalesce(sum(case when a.account_type='revenue' then jl.credit-jl.debit
                     else jl.debit-jl.credit end),0)-l.budget_amount)::numeric(20,4) as variance_amount
from public.financial_budgets b
join public.financial_budget_lines l on l.budget_id=b.id and l.company_id=b.company_id
join public.accounts a on a.id=l.account_id and a.company_id=l.company_id
left join public.journal_entries je on je.company_id=l.company_id and je.status='posted'
  and je.entry_date>=l.month_start and je.entry_date<(l.month_start+interval '1 month')::date
left join public.journal_entry_lines jl on jl.journal_entry_id=je.id and jl.company_id=je.company_id
  and jl.account_id=l.account_id
where b.status='approved'
group by b.organization_id,b.company_id,b.id,b.name,b.status,l.id,l.account_id,
  a.code,a.name,a.account_type,l.month_start,l.budget_amount;
grant select on public.budget_vs_actual to authenticated;

create or replace function private.create_financial_budget(
 p_organization_id uuid,p_company_id uuid,p_name text,p_starts_on date,p_ends_on date,p_lines jsonb
) returns table(budget_id uuid,status text,line_count integer)
language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid:=auth.uid(); v_id uuid; v_line jsonb; v_account uuid; v_month date; v_amount numeric; v_count integer:=0;
begin
 if v_actor is null or not exists(select 1 from public.organization_members m where m.organization_id=p_organization_id
   and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
  raise exception using errcode='42501',message='Budget management permission required';
 end if;
 if not exists(select 1 from public.companies c where c.id=p_company_id and c.organization_id=p_organization_id) then
  raise exception using errcode='22023',message='Company does not belong to organization';
 end if;
 if p_name is null or length(btrim(p_name)) not between 1 and 160 or p_starts_on is null or p_ends_on is null
   or p_starts_on>p_ends_on
   or date_trunc('month',p_starts_on::timestamp)::date<>p_starts_on
   or p_ends_on<>(date_trunc('month',p_ends_on::timestamp)+interval '1 month - 1 day')::date
   or ((extract(year from p_ends_on)-extract(year from p_starts_on))*12
     + extract(month from p_ends_on)-extract(month from p_starts_on)+1) not between 1 and 12 then
  raise exception using errcode='22023',message='Budget dates must cover one to twelve complete calendar months';
 end if;
 if p_lines is null or pg_catalog.jsonb_typeof(p_lines)<>'array' then
  raise exception using errcode='22023',message='Budget lines must be a JSON array';
 end if;
 if pg_catalog.jsonb_array_length(p_lines)<1 or pg_catalog.jsonb_array_length(p_lines)>1200 then
  raise exception using errcode='22023',message='Budget must contain between 1 and 1200 lines';
 end if;
 insert into public.financial_budgets(organization_id,company_id,name,starts_on,ends_on,created_by)
 values(p_organization_id,p_company_id,btrim(p_name),p_starts_on,p_ends_on,v_actor)
 returning id into v_id;
 for v_line in select value from pg_catalog.jsonb_array_elements(p_lines) loop
  begin
   v_account:=(v_line->>'account_id')::uuid;
   v_month:=(v_line->>'month_start')::date;
   v_amount:=(v_line->>'budget_amount')::numeric;
  exception when others then
   raise exception using errcode='22023',message='Invalid budget line';
  end;
  if v_account is null or v_month is null or v_amount is null or v_amount<=0
    or v_amount<>round(v_amount,4)
    or date_trunc('month',v_month::timestamp)::date<>v_month
    or v_month<p_starts_on or v_month>p_ends_on
    or not exists(select 1 from public.accounts a where a.id=v_account and a.company_id=p_company_id
      and a.organization_id=p_organization_id and a.is_active and a.account_type in ('revenue','expense')) then
   raise exception using errcode='22023',message='Budget lines require active same-company revenue or expense accounts and valid monthly amounts';
  end if;
  if exists(select 1 from public.financial_budget_lines l where l.budget_id=v_id
    and l.account_id=v_account and l.month_start=v_month) then
   raise exception using errcode='22023',message='A budget may contain each account only once per month';
  end if;
  insert into public.financial_budget_lines(organization_id,company_id,budget_id,account_id,month_start,budget_amount)
  values(p_organization_id,p_company_id,v_id,v_account,v_month,v_amount);
  v_count:=v_count+1;
 end loop;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(p_organization_id,p_company_id,v_actor,'financial_budget.draft_created','financial_budget',v_id,
  pg_catalog.jsonb_build_object('name',btrim(p_name),'starts_on',p_starts_on,'ends_on',p_ends_on,'line_count',v_count));
 return query select v_id,'draft'::text,v_count;
end;
$function$;
revoke all on function private.create_financial_budget(uuid,uuid,text,date,date,jsonb) from public,anon,authenticated;
grant execute on function private.create_financial_budget(uuid,uuid,text,date,date,jsonb) to authenticated;
create or replace function public.create_financial_budget(
 p_organization_id uuid,p_company_id uuid,p_name text,p_starts_on date,p_ends_on date,p_lines jsonb
) returns table(budget_id uuid,status text,line_count integer)
language sql security invoker set search_path=''
as $function$ select * from private.create_financial_budget($1,$2,$3,$4,$5,$6); $function$;
revoke all on function public.create_financial_budget(uuid,uuid,text,date,date,jsonb) from public,anon,authenticated;
grant execute on function public.create_financial_budget(uuid,uuid,text,date,date,jsonb) to authenticated;

create or replace function private.approve_financial_budget(p_company_id uuid,p_budget_id uuid)
returns table(budget_id uuid,status text,approved_by uuid,approved_at timestamptz)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_creator uuid;
begin
 select b.organization_id,b.created_by into v_org,v_creator from public.financial_budgets b
 where b.id=p_budget_id and b.company_id=p_company_id and b.status='draft' for update;
 if v_org is null then raise exception using errcode='22023',message='Draft financial budget not found'; end if;
 if not exists(select 1 from public.organization_members m where m.organization_id=v_org
   and m.user_id=v_actor and m.role in ('owner','admin','approver')) then
  raise exception using errcode='42501',message='Budget approval permission required';
 end if;
 if v_creator=v_actor then raise exception using errcode='42501',message='Budget creator cannot approve their own budget'; end if;
 update public.financial_budgets b set status='approved',approved_by=v_actor,approved_at=pg_catalog.now()
 where b.id=p_budget_id and b.company_id=p_company_id and b.status='draft';
 if not found then raise exception using errcode='40001',message='Budget state changed before approval'; end if;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id)
 values(v_org,p_company_id,v_actor,'financial_budget.approved','financial_budget',p_budget_id);
 return query select b.id,b.status,b.approved_by,b.approved_at from public.financial_budgets b where b.id=p_budget_id;
end;
$function$;
revoke all on function private.approve_financial_budget(uuid,uuid) from public,anon,authenticated;
grant execute on function private.approve_financial_budget(uuid,uuid) to authenticated;
create or replace function public.approve_financial_budget(p_company_id uuid,p_budget_id uuid)
returns table(budget_id uuid,status text,approved_by uuid,approved_at timestamptz)
language sql security invoker set search_path=''
as $function$ select * from private.approve_financial_budget($1,$2); $function$;
revoke all on function public.approve_financial_budget(uuid,uuid) from public,anon,authenticated;
grant execute on function public.approve_financial_budget(uuid,uuid) to authenticated;
