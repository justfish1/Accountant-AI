-- Combined trial balance across an organization's companies sharing one base currency.
-- Security invoker: row level security limits rows to the caller's organization.
create or replace function public.get_group_trial_balance(
  p_organization_id uuid,p_as_of date,p_currency text,p_eliminate_codes text[] default '{}'
) returns jsonb language sql stable security invoker set search_path=''
as $function$
with group_companies as (
  select c.id,c.legal_name,c.base_currency from public.companies c where c.organization_id=p_organization_id
), balances as (
  select a.code,min(a.name) as name,min(a.account_type) as account_type,
    count(distinct a.account_type) as type_count,
    sum(l.debit-l.credit) as balance
  from group_companies c
  join public.accounts a on a.company_id=c.id
  join public.journal_entry_lines l on l.account_id=a.id and l.company_id=c.id
  join public.journal_entries je on je.id=l.journal_entry_id and je.company_id=c.id
  where c.base_currency=upper(p_currency) and je.status in ('posted','reversed') and je.entry_date<=p_as_of
  group by a.code
), marked as (
  select b.*,b.code=any(coalesce(p_eliminate_codes,'{}')) as eliminated from balances b
)
select pg_catalog.jsonb_build_object(
  'rows',coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'code',code,'name',name,'account_type',account_type,'mixed_types',type_count>1,
    'balance',balance,'eliminated',eliminated) order by code) from marked),'[]'::jsonb),
  -- Zero when the eliminated intercompany balances agree with each other.
  'elimination_difference',coalesce((select sum(balance) from marked where eliminated),0),
  'companies',coalesce((select pg_catalog.jsonb_agg(legal_name order by legal_name) from group_companies
    where base_currency=upper(p_currency)),'[]'::jsonb),
  'excluded_companies',coalesce((select pg_catalog.jsonb_agg(legal_name order by legal_name) from group_companies
    where base_currency<>upper(p_currency)),'[]'::jsonb)
);
$function$;
revoke all on function public.get_group_trial_balance(uuid,date,text,text[]) from public,anon,authenticated;
grant execute on function public.get_group_trial_balance(uuid,date,text,text[]) to authenticated;
