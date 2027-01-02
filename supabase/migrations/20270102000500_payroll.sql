-- Monthly payroll. No statutory rate is built in: social insurance percentages, limits,
-- exemption and tax brackets are entered by the company and snapshotted on each run.
create table public.payroll_settings (
  company_id uuid primary key,
  organization_id uuid not null,
  employee_si_rate numeric(7,4) not null check (employee_si_rate between 0 and 100),
  employer_si_rate numeric(7,4) not null check (employer_si_rate between 0 and 100),
  si_min_base numeric(20,4) not null check (si_min_base>=0),
  si_max_base numeric(20,4) check (si_max_base>=si_min_base),
  annual_exemption numeric(20,4) not null check (annual_exemption>=0),
  tax_brackets jsonb not null,
  salary_expense_account_id uuid not null,
  employer_si_expense_account_id uuid not null,
  si_payable_account_id uuid not null,
  tax_payable_account_id uuid not null,
  salaries_payable_account_id uuid not null,
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict
);
create table public.employees (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  employee_code text not null check (employee_code=btrim(employee_code) and length(employee_code) between 1 and 30),
  full_name text not null check (length(btrim(full_name)) between 1 and 160),
  monthly_salary numeric(20,4) not null check (monthly_salary>0),
  insurable_salary numeric(20,4) check (insurable_salary>=0),
  is_active boolean not null default true,
  unique (company_id,employee_code),
  unique (company_id,id),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict
);
create table public.payroll_runs (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  payroll_month date not null check (extract(day from payroll_month)=1),
  status text not null default 'draft' check (status in ('draft','approved','journal_draft_created','void')),
  settings_snapshot jsonb not null,
  journal_entry_id uuid,
  created_by uuid not null,
  approved_by uuid,
  created_at timestamptz not null default now(),
  unique (company_id,id),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,journal_entry_id) references public.journal_entries(company_id,id) on delete restrict
);
create unique index payroll_runs_one_per_month on public.payroll_runs(company_id,payroll_month) where status<>'void';
create table public.payroll_run_lines (
  run_id uuid not null,
  company_id uuid not null,
  organization_id uuid not null,
  employee_id uuid not null,
  employee_code text not null,
  full_name text not null,
  gross numeric(20,4) not null,
  insurable_base numeric(20,4) not null,
  employee_si numeric(20,4) not null,
  employer_si numeric(20,4) not null,
  income_tax numeric(20,4) not null,
  net_pay numeric(20,4) not null,
  primary key (run_id,employee_id),
  foreign key (company_id,run_id) references public.payroll_runs(company_id,id) on delete restrict,
  foreign key (company_id,employee_id) references public.employees(company_id,id) on delete restrict
);

-- Salaries are sensitive: only finance roles can read them.
create or replace function private.can_read_payroll(p_org uuid)
returns boolean language sql stable security definer set search_path=''
as $function$
  select exists(select 1 from public.organization_members m where m.organization_id=p_org
    and m.user_id=auth.uid() and m.role in ('owner','admin','accountant','approver','auditor'));
$function$;
revoke all on function private.can_read_payroll(uuid) from public,anon,authenticated;
grant execute on function private.can_read_payroll(uuid) to authenticated;
do $rls$
declare t text;
begin
  foreach t in array array['payroll_settings','employees','payroll_runs','payroll_run_lines'] loop
    execute format('alter table public.%I enable row level security',t);
    execute format('revoke all on public.%I from anon,authenticated',t);
    execute format('grant select on public.%I to authenticated',t);
    execute format('create policy %I on public.%I for select to authenticated using (private.can_read_payroll(organization_id))',t||'_finance_read',t);
  end loop;
end $rls$;

create or replace function private.require_payroll_role(p_company_id uuid,p_roles text[])
returns uuid language plpgsql stable security definer set search_path=''
as $function$
declare v_org uuid;
begin
  select c.organization_id into v_org from public.companies c where c.id=p_company_id;
  if v_org is null or auth.uid() is null or not exists(select 1 from public.organization_members m
    where m.organization_id=v_org and m.user_id=auth.uid() and m.role=any(p_roles)) then
    raise exception using errcode='42501',message='Payroll permission required';
  end if;
  return v_org;
end;
$function$;
revoke all on function private.require_payroll_role(uuid,text[]) from public,anon,authenticated;

create or replace function private.payroll_audit(p_org uuid,p_company uuid,p_event text,p_id uuid)
returns void language sql security definer set search_path=''
as $function$
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id)
  values($1,$2,auth.uid(),$3,'payroll',$4);
$function$;
revoke all on function private.payroll_audit(uuid,uuid,text,uuid) from public,anon,authenticated;

create or replace function private.save_payroll_settings(
  p_company_id uuid,p_employee_rate numeric,p_employer_rate numeric,p_min_base numeric,p_max_base numeric,
  p_exemption numeric,p_brackets jsonb,p_salary_expense uuid,p_employer_expense uuid,p_si_payable uuid,
  p_tax_payable uuid,p_salaries_payable uuid
) returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_org uuid; v_bracket jsonb; v_previous numeric:=0; v_upto numeric; v_open boolean:=false;
begin
  v_org:=private.require_payroll_role(p_company_id,array['owner','admin']);
  if pg_catalog.jsonb_typeof(p_brackets)<>'array' or pg_catalog.jsonb_array_length(p_brackets) not between 1 and 20 then
    raise exception using errcode='22023',message='Invalid tax brackets';
  end if;
  for v_bracket in select value from pg_catalog.jsonb_array_elements(p_brackets) loop
    v_upto:=(v_bracket->>'up_to')::numeric;
    if v_open or (v_bracket->>'rate') is null or (v_bracket->>'rate')::numeric not between 0 and 100
      or (v_upto is not null and v_upto<=v_previous) then
      raise exception using errcode='22023',message='Invalid tax brackets';
    end if;
    if v_upto is null then v_open:=true; else v_previous:=v_upto; end if;
  end loop;
  if not v_open then raise exception using errcode='22023',message='Invalid tax brackets'; end if;
  if (select count(*) from (values (p_salary_expense,'expense'),(p_employer_expense,'expense'),
        (p_si_payable,'liability'),(p_tax_payable,'liability'),(p_salaries_payable,'liability')) w(id,kind)
      join public.accounts a on a.id=w.id and a.account_type=w.kind and a.company_id=p_company_id and a.is_active)<>5 then
    raise exception using errcode='22023',message='Payroll accounts must be active expense and liability accounts';
  end if;
  insert into public.payroll_settings values(p_company_id,v_org,p_employee_rate,p_employer_rate,p_min_base,p_max_base,
    p_exemption,p_brackets,p_salary_expense,p_employer_expense,p_si_payable,p_tax_payable,p_salaries_payable)
  on conflict (company_id) do update set employee_si_rate=excluded.employee_si_rate,
    employer_si_rate=excluded.employer_si_rate,si_min_base=excluded.si_min_base,si_max_base=excluded.si_max_base,
    annual_exemption=excluded.annual_exemption,tax_brackets=excluded.tax_brackets,
    salary_expense_account_id=excluded.salary_expense_account_id,
    employer_si_expense_account_id=excluded.employer_si_expense_account_id,
    si_payable_account_id=excluded.si_payable_account_id,tax_payable_account_id=excluded.tax_payable_account_id,
    salaries_payable_account_id=excluded.salaries_payable_account_id;
  perform private.payroll_audit(v_org,p_company_id,'payroll.settings_saved',p_company_id);
  return p_company_id;
end;
$function$;

-- Creates the employee, or updates the one with the same code.
create or replace function private.save_employee(p_company_id uuid,p_code text,p_name text,p_salary numeric,
  p_insurable numeric,p_active boolean)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_org uuid; v_id uuid;
begin
  v_org:=private.require_payroll_role(p_company_id,array['owner','admin','accountant']);
  insert into public.employees(organization_id,company_id,employee_code,full_name,monthly_salary,insurable_salary,is_active)
  values(v_org,p_company_id,btrim(p_code),btrim(p_name),p_salary,p_insurable,coalesce(p_active,true))
  on conflict (company_id,employee_code) do update set full_name=excluded.full_name,
    monthly_salary=excluded.monthly_salary,insurable_salary=excluded.insurable_salary,is_active=excluded.is_active
  returning id into v_id;
  perform private.payroll_audit(v_org,p_company_id,'payroll.employee_saved',v_id);
  return v_id;
end;
$function$;

create or replace function private.annual_income_tax(p_taxable numeric,p_brackets jsonb)
returns numeric language plpgsql immutable security definer set search_path=''
as $function$
declare v_bracket jsonb; v_floor numeric:=0; v_ceiling numeric; v_tax numeric:=0;
begin
  for v_bracket in select value from pg_catalog.jsonb_array_elements(p_brackets) loop
    exit when p_taxable<=v_floor;
    v_ceiling:=coalesce((v_bracket->>'up_to')::numeric,p_taxable);
    v_tax:=v_tax+(least(p_taxable,v_ceiling)-v_floor)*(v_bracket->>'rate')::numeric/100;
    v_floor:=v_ceiling;
  end loop;
  return v_tax;
end;
$function$;
revoke all on function private.annual_income_tax(numeric,jsonb) from public,anon,authenticated;

create or replace function private.create_payroll_run(p_company_id uuid,p_month date)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_org uuid; v_s public.payroll_settings%rowtype; v_run uuid;
begin
  v_org:=private.require_payroll_role(p_company_id,array['owner','admin','accountant']);
  if p_month is null or extract(day from p_month)<>1 then
    raise exception using errcode='22023',message='Payroll month must be the first day of a month';
  end if;
  select * into v_s from public.payroll_settings s where s.company_id=p_company_id;
  if v_s.company_id is null then
    raise exception using errcode='22023',message='Set up payroll settings first';
  end if;
  if not exists(select 1 from public.employees e where e.company_id=p_company_id and e.is_active) then
    raise exception using errcode='22023',message='No active employees';
  end if;
  if exists(select 1 from public.payroll_runs r where r.company_id=p_company_id and r.payroll_month=p_month and r.status<>'void') then
    raise exception using errcode='22023',message='A payroll run already exists for this month';
  end if;
  insert into public.payroll_runs(organization_id,company_id,payroll_month,settings_snapshot,created_by)
  values(v_org,p_company_id,p_month,pg_catalog.to_jsonb(v_s),auth.uid()) returning id into v_run;

  insert into public.payroll_run_lines
  select v_run,p_company_id,v_org,e.id,e.employee_code,e.full_name,e.monthly_salary,b.base,si.employee,si.employer,
    t.tax,e.monthly_salary-si.employee-t.tax
  from public.employees e
  cross join lateral (select case when coalesce(e.insurable_salary,e.monthly_salary)=0 then 0::numeric
    else least(greatest(coalesce(e.insurable_salary,e.monthly_salary),v_s.si_min_base),
      coalesce(v_s.si_max_base,greatest(coalesce(e.insurable_salary,e.monthly_salary),v_s.si_min_base))) end as base) b
  cross join lateral (select round(b.base*v_s.employee_si_rate/100,2) as employee,
    round(b.base*v_s.employer_si_rate/100,2) as employer) si
  cross join lateral (select round(private.annual_income_tax(
    greatest((e.monthly_salary-si.employee)*12-v_s.annual_exemption,0),v_s.tax_brackets)/12,2) as tax) t
  where e.company_id=p_company_id and e.is_active;

  if exists(select 1 from public.payroll_run_lines l where l.run_id=v_run and l.net_pay<0) then
    raise exception using errcode='22023',message='Deductions exceed the salary for an employee';
  end if;
  perform private.payroll_audit(v_org,p_company_id,'payroll.run_created',v_run);
  return v_run;
end;
$function$;

-- p_action: approve (another user), journal (draft journal), void (draft, or after the journal is reversed).
create or replace function private.advance_payroll_run(p_company_id uuid,p_run_id uuid,p_action text)
returns text language plpgsql security definer set search_path=''
as $function$
declare
  v_org uuid; v_r public.payroll_runs%rowtype; v_period uuid; v_journal uuid; v_lines jsonb; v_date date;
  v_status text;
begin
  v_org:=private.require_payroll_role(p_company_id,
    case when p_action='approve' then array['owner','admin','approver'] else array['owner','admin','accountant'] end);
  select * into v_r from public.payroll_runs r where r.id=p_run_id and r.company_id=p_company_id for update;
  if v_r.id is null or p_action is null or p_action not in ('approve','journal','void') then
    raise exception using errcode='22023',message='Payroll run action is not allowed';
  end if;
  if p_action='approve' and v_r.status='draft' then
    if v_r.created_by=auth.uid() then
      raise exception using errcode='42501',message='Creator cannot approve their own payroll run';
    end if;
    update public.payroll_runs set status='approved',approved_by=auth.uid() where id=v_r.id;
    v_status:='approved';
  elsif p_action='journal' and v_r.status='approved' then
    v_date:=(v_r.payroll_month+interval '1 month'-interval '1 day')::date;
    select ap.id into v_period from public.accounting_periods ap where ap.company_id=p_company_id
      and ap.status='open' and v_date between ap.starts_on and ap.ends_on order by ap.starts_on desc limit 1;
    if v_period is null then
      raise exception using errcode='22023',message='Entry date must be inside an open accounting period';
    end if;
    with s as (select v_r.settings_snapshot as j),
    t as (select sum(gross) gross,sum(employee_si) employee_si,sum(employer_si) employer_si,
      sum(income_tax) tax,sum(net_pay) net from public.payroll_run_lines where run_id=v_r.id)
    select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('account_id',v.account,'description',v.label,
        'debit',v.debit,'credit',v.credit) order by v.n) into v_lines
    from s,t cross join lateral (values
      (1,s.j->>'salary_expense_account_id','Gross salaries',t.gross,0::numeric),
      (2,s.j->>'employer_si_expense_account_id','Employer social insurance',t.employer_si,0),
      (3,s.j->>'si_payable_account_id','Social insurance payable',0,t.employee_si+t.employer_si),
      (4,s.j->>'tax_payable_account_id','Salary tax payable',0,t.tax),
      (5,s.j->>'salaries_payable_account_id','Net salaries payable',0,t.net)
    ) v(n,account,label,debit,credit)
    where v.debit+v.credit>0;
    select d.entry_id into v_journal from private.create_journal_draft(v_org,p_company_id,v_period,v_date,
      'Payroll '||pg_catalog.to_char(v_r.payroll_month,'YYYY-MM'),v_lines) d;
    update public.payroll_runs set status='journal_draft_created',journal_entry_id=v_journal where id=v_r.id;
    v_status:='journal_draft_created';
  elsif p_action='void' and (v_r.status in ('draft','approved') or (v_r.status='journal_draft_created'
      and exists(select 1 from public.journal_entries e where e.company_id=p_company_id
        and e.reversal_of_entry_id=v_r.journal_entry_id and e.status='posted'))) then
    update public.payroll_runs set status='void' where id=v_r.id;
    v_status:='void';
  else
    raise exception using errcode='22023',message='Payroll run action is not allowed';
  end if;
  perform private.payroll_audit(v_org,p_company_id,'payroll.run_'||v_status,v_r.id);
  return v_status;
end;
$function$;

create or replace function public.save_payroll_settings(
  p_company_id uuid,p_employee_rate numeric,p_employer_rate numeric,p_min_base numeric,p_max_base numeric,
  p_exemption numeric,p_brackets jsonb,p_salary_expense uuid,p_employer_expense uuid,p_si_payable uuid,
  p_tax_payable uuid,p_salaries_payable uuid
) returns uuid language sql security invoker set search_path=''
as $function$ select private.save_payroll_settings($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12); $function$;
create or replace function public.save_employee(p_company_id uuid,p_code text,p_name text,p_salary numeric,
  p_insurable numeric,p_active boolean)
returns uuid language sql security invoker set search_path=''
as $function$ select private.save_employee($1,$2,$3,$4,$5,$6); $function$;
create or replace function public.create_payroll_run(p_company_id uuid,p_month date)
returns uuid language sql security invoker set search_path=''
as $function$ select private.create_payroll_run($1,$2); $function$;
create or replace function public.advance_payroll_run(p_company_id uuid,p_run_id uuid,p_action text)
returns text language sql security invoker set search_path=''
as $function$ select private.advance_payroll_run($1,$2,$3); $function$;

do $grants$
declare f text; s text;
begin
  foreach f in array array[
    'save_payroll_settings(uuid,numeric,numeric,numeric,numeric,numeric,jsonb,uuid,uuid,uuid,uuid,uuid)',
    'save_employee(uuid,text,text,numeric,numeric,boolean)','create_payroll_run(uuid,date)',
    'advance_payroll_run(uuid,uuid,text)'] loop
    foreach s in array array['private','public'] loop
      execute 'revoke all on function '||s||'.'||f||' from public,anon,authenticated';
      execute 'grant execute on function '||s||'.'||f||' to authenticated';
    end loop;
  end loop;
end $grants$;
