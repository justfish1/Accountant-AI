-- Posted-only financial statement read RPCs.
-- SECURITY INVOKER preserves membership-scoped RLS on the underlying tables.

create or replace function public.get_income_statement(
  p_company_id uuid,p_start_date date,p_end_date date
)
returns table(account_id uuid,account_code text,account_name text,account_type text,amount numeric)
language plpgsql
stable
security invoker
set search_path = ''
as $function$
begin
  if auth.uid() is null then raise exception using errcode='42501',message='Authentication required'; end if;
  if p_start_date is null or p_end_date is null or p_end_date<p_start_date then
    raise exception using errcode='22023',message='Invalid income statement date range';
  end if;
  return query
  select a.id,a.code,a.name,a.account_type,
    coalesce(sum(case when je.id is not null and a.account_type='revenue'
      then l.credit-l.debit
      when je.id is not null and a.account_type='expense'
      then l.debit-l.credit else 0 end),0)::numeric
  from public.accounts a
  left join public.journal_entry_lines l on l.account_id=a.id and l.company_id=a.company_id
  left join public.journal_entries je on je.id=l.journal_entry_id and je.company_id=l.company_id
    and je.status='posted' and je.entry_date between p_start_date and p_end_date
  where a.company_id=p_company_id and a.account_type in ('revenue','expense')
  group by a.id,a.code,a.name,a.account_type
  order by a.code;
end;
$function$;

create or replace function public.get_balance_sheet(p_company_id uuid,p_as_of_date date)
returns table(account_id uuid,account_code text,account_name text,account_type text,amount numeric)
language plpgsql
stable
security invoker
set search_path = ''
as $function$
begin
  if auth.uid() is null then raise exception using errcode='42501',message='Authentication required'; end if;
  if p_as_of_date is null then raise exception using errcode='22023',message='Balance sheet date is required'; end if;
  return query
  with balances as (
    select a.id,a.code,a.name,a.account_type,
      coalesce(sum(case when je.id is not null and a.account_type in ('asset','expense')
        then l.debit-l.credit
        when je.id is not null and a.account_type in ('liability','equity','revenue')
        then l.credit-l.debit else 0 end),0)::numeric as amount
    from public.accounts a
    left join public.journal_entry_lines l on l.account_id=a.id and l.company_id=a.company_id
    left join public.journal_entries je on je.id=l.journal_entry_id and je.company_id=l.company_id
      and je.status='posted' and je.entry_date<=p_as_of_date
    where a.company_id=p_company_id
    group by a.id,a.code,a.name,a.account_type
  ), current_earnings as (
    select coalesce(sum(
      case when a.account_type='revenue' then l.credit-l.debit
        when a.account_type='expense' then -(l.debit-l.credit) else 0 end
    ),0)::numeric as amount
    from public.accounts a
    join public.journal_entry_lines l
      on l.account_id=a.id and l.company_id=a.company_id
    join public.journal_entries je
      on je.id=l.journal_entry_id and je.company_id=l.company_id
    join public.companies c on c.id=a.company_id
    where a.company_id=p_company_id
      and a.account_type in ('revenue','expense')
      and je.status='posted'
      and je.entry_date between pg_catalog.make_date(
        extract(year from p_as_of_date)::integer
          - case when extract(month from p_as_of_date)::integer < c.fiscal_year_start_month then 1 else 0 end,
        c.fiscal_year_start_month,
        1
      ) and p_as_of_date
  ), prior_period_earnings as (
    select (
      coalesce(sum(case when balances.account_type='revenue' then balances.amount
        when balances.account_type='expense' then -balances.amount else 0 end),0)
      - current_earnings.amount
    )::numeric as amount
    from balances
    cross join current_earnings
  )
  select b.id,b.code,b.name,b.account_type,b.amount
    from balances b
    where b.account_type in ('asset','liability','equity') and b.amount<>0
  union all
  select null::uuid,'PRIOR_PERIOD_EARNINGS'::text,'Prior-period earnings (unclosed)'::text,'equity'::text,ppe.amount
    from prior_period_earnings ppe where ppe.amount<>0
  union all
  select null::uuid,'CURRENT_EARNINGS'::text,'Current earnings'::text,'equity'::text,ce.amount
    from current_earnings ce where ce.amount<>0
  order by 2;
end;
$function$;

revoke all on function public.get_income_statement(uuid,date,date) from public,anon,authenticated;
revoke all on function public.get_balance_sheet(uuid,date) from public,anon,authenticated;
grant execute on function public.get_income_statement(uuid,date,date) to authenticated;
grant execute on function public.get_balance_sheet(uuid,date) to authenticated;
