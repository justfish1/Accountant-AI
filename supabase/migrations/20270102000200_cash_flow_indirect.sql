-- Statement of cash flows, indirect method (EAS 4). Cash accounts and activity
-- classification come from cash_flow_account_mappings. Depends on fixed asset
-- disposals to separate sale proceeds from the gain or loss.
create or replace function public.get_cash_flow_statement_indirect(p_company_id uuid,p_from date,p_to date)
returns table(section text,line_key text,account_code text,account_name text,amount numeric)
language plpgsql stable security invoker set search_path=''
as $function$
begin
  if p_from is null or p_to is null or p_from>p_to then
    raise exception using errcode='22023',message='Invalid cash flow period';
  end if;
  if not exists(select 1 from public.cash_flow_account_mappings m
    where m.company_id=p_company_id and m.activity='cash') then
    raise exception using errcode='22023',message='Classify at least one cash account first';
  end if;

  return query
  with lines as (
    select e.entry_date,a.code,a.name,a.account_type,
      coalesce(m.activity,'unclassified') as activity,(l.credit-l.debit) as amt,
      case
        when exists(select 1 from public.fixed_asset_depreciation_runs r where r.company_id=e.company_id
          and e.id in (r.journal_entry_id,r.reversal_journal_entry_id)) then 'depreciation'
        when exists(select 1 from public.fixed_asset_disposals d where d.company_id=e.company_id
          and d.journal_entry_id=e.id) then 'disposal'
      end as kind
    from public.journal_entries e
    join public.journal_entry_lines l on l.company_id=e.company_id and l.journal_entry_id=e.id
    join public.accounts a on a.company_id=l.company_id and a.id=l.account_id
    left join public.cash_flow_account_mappings m on m.company_id=l.company_id and m.account_id=l.account_id
    where e.company_id=p_company_id and e.status='posted' and e.entry_date<=p_to
  ),
  period as (select * from lines where entry_date>=p_from),
  report as (
    select 1 as ord,'operating' as section,'net_profit' as line_key,null::text as code,null::text as name,
      coalesce(sum(amt) filter(where account_type in ('revenue','expense')),0) as amount from period
    union all
    select 2,'adjustment','depreciation',null,null,-sum(amt) filter(where account_type in ('revenue','expense'))
      from period where kind='depreciation'
    union all
    select 3,'adjustment','disposal_result',null,null,-sum(amt) filter(where account_type in ('revenue','expense'))
      from period where kind='disposal'
    union all
    select case x.activity when 'operating' then 4 when 'investing' then 6 when 'financing' then 7 else 8 end,
      case x.activity when 'operating' then 'working_capital' when 'investing' then 'investing'
        when 'financing' then 'financing' else 'unclassified' end,
      'account',x.code,x.name,sum(x.amt)
      from period x
      where x.account_type in ('asset','liability','equity') and x.activity<>'cash' and x.kind is null
      group by x.activity,x.code,x.name
    union all
    select 5,'investing','disposal_proceeds',null,null,sum(amt) from period where kind='disposal' and activity<>'cash'
    union all
    select 9,'cash','opening',null,null,coalesce(-sum(amt),0) from lines where activity='cash' and entry_date<p_from
    union all
    select 10,'cash','closing',null,null,coalesce(-sum(amt),0) from lines where activity='cash'
  )
  select r.section,r.line_key,r.code,r.name,r.amount::numeric(20,4) from report r
  where r.line_key in ('net_profit','opening','closing') or coalesce(r.amount,0)<>0
  order by r.ord,r.code;
end;
$function$;
revoke all on function public.get_cash_flow_statement_indirect(uuid,date,date) from public,anon,authenticated;
grant execute on function public.get_cash_flow_statement_indirect(uuid,date,date) to authenticated;
