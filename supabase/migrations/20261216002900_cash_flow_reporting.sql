-- Direct cash-movement analysis from posted journals with explicit account classification.
create table public.cash_flow_account_mappings (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  account_id uuid not null,
  activity text not null check (activity in ('cash','operating','investing','financing','unclassified')),
  created_by uuid not null references auth.users(id) on delete restrict,
  updated_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (company_id,account_id),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,account_id) references public.accounts(company_id,id) on delete restrict
);
create index cash_flow_account_mappings_company_activity_idx
 on public.cash_flow_account_mappings(company_id,activity,account_id);
alter table public.cash_flow_account_mappings enable row level security;
create policy cash_flow_account_mappings_member_read on public.cash_flow_account_mappings for select to authenticated
using (exists(select 1 from public.organization_members m where m.organization_id=cash_flow_account_mappings.organization_id and m.user_id=(select auth.uid())));
revoke all on public.cash_flow_account_mappings from anon,authenticated;
grant select on public.cash_flow_account_mappings to authenticated;

create or replace view public.cash_flow_statement with (security_invoker=true) as
with cash_entries as (
 select je.organization_id,je.company_id,je.id as journal_entry_id,je.entry_date,
  sum(jl.debit-jl.credit)::numeric(20,4) as cash_change
 from public.journal_entries je
 join public.journal_entry_lines jl on jl.company_id=je.company_id and jl.journal_entry_id=je.id
 join public.cash_flow_account_mappings cm on cm.company_id=jl.company_id
  and cm.account_id=jl.account_id and cm.activity='cash'
 where je.status='posted'
 group by je.organization_id,je.company_id,je.id,je.entry_date
 having sum(jl.debit-jl.credit)<>0
),
counterpart_flows as (
 select ce.organization_id,ce.company_id,ce.journal_entry_id,ce.entry_date,
  case when m.activity in ('operating','investing','financing','unclassified') then m.activity
       else 'unclassified' end as activity,
  (-sum(jl.debit-jl.credit))::numeric(20,4) as cash_flow_amount
 from cash_entries ce
 join public.journal_entry_lines jl on jl.company_id=ce.company_id and jl.journal_entry_id=ce.journal_entry_id
 left join public.cash_flow_account_mappings m on m.company_id=jl.company_id and m.account_id=jl.account_id
 where m.activity is distinct from 'cash'
 group by ce.organization_id,ce.company_id,ce.journal_entry_id,ce.entry_date,
  case when m.activity in ('operating','investing','financing','unclassified') then m.activity
       else 'unclassified' end
)
select organization_id,company_id,date_trunc('month',entry_date::timestamp)::date as month_start,
 activity,sum(greatest(cash_flow_amount,0))::numeric(20,4) as cash_inflows,
 sum(greatest(-cash_flow_amount,0))::numeric(20,4) as cash_outflows,
 sum(cash_flow_amount)::numeric(20,4) as net_cash_flow,
 count(distinct journal_entry_id)::integer as journal_count
from counterpart_flows
group by organization_id,company_id,date_trunc('month',entry_date::timestamp)::date,activity;
grant select on public.cash_flow_statement to authenticated;

create or replace function private.set_cash_flow_account_mapping(
 p_organization_id uuid,p_company_id uuid,p_account_id uuid,p_activity text
) returns table(mapping_id uuid,account_id uuid,activity text)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_old_activity text; v_id uuid;
begin
 if v_actor is null or not exists(select 1 from public.organization_members m
  where m.organization_id=p_organization_id and m.user_id=v_actor
   and m.role in ('owner','admin','accountant')) then
  raise exception using errcode='42501',message='Cash flow mapping permission required';
 end if;
 if not exists(select 1 from public.companies c where c.id=p_company_id and c.organization_id=p_organization_id) then
  raise exception using errcode='22023',message='Company does not belong to organization';
 end if;
 if p_activity not in ('cash','operating','investing','financing','unclassified') then
  raise exception using errcode='22023',message='Unsupported cash flow activity';
 end if;
 if not exists(select 1 from public.accounts a where a.id=p_account_id and a.company_id=p_company_id
  and a.organization_id=p_organization_id and a.is_active) then
  raise exception using errcode='22023',message='Cash flow mapping requires an active same-company account';
 end if;
 if p_activity='cash' and not exists(select 1 from public.accounts a where a.id=p_account_id
  and a.company_id=p_company_id and a.account_type='asset') then
  raise exception using errcode='22023',message='Cash flow accounts must be asset accounts';
 end if;
 perform 1 from public.companies c where c.id=p_company_id and c.organization_id=p_organization_id for update;
 select m.activity into v_old_activity from public.cash_flow_account_mappings m
 where m.company_id=p_company_id and m.account_id=p_account_id;
 insert into public.cash_flow_account_mappings(organization_id,company_id,account_id,activity,created_by,updated_by)
 values(p_organization_id,p_company_id,p_account_id,p_activity,v_actor,v_actor)
 on conflict(company_id,account_id) do update
 set activity=excluded.activity,updated_by=excluded.updated_by,updated_at=pg_catalog.now()
 returning id into v_id;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(p_organization_id,p_company_id,v_actor,'cash_flow.account_mapping_set','account',p_account_id,
  pg_catalog.jsonb_build_object('previous_activity',v_old_activity,'activity',p_activity));
 return query select v_id,p_account_id,p_activity;
end;
$function$;
revoke all on function private.set_cash_flow_account_mapping(uuid,uuid,uuid,text) from public,anon,authenticated;
grant execute on function private.set_cash_flow_account_mapping(uuid,uuid,uuid,text) to authenticated;
create or replace function public.set_cash_flow_account_mapping(
 p_organization_id uuid,p_company_id uuid,p_account_id uuid,p_activity text
) returns table(mapping_id uuid,account_id uuid,activity text)
language sql security invoker set search_path=''
as $function$ select * from private.set_cash_flow_account_mapping($1,$2,$3,$4); $function$;
revoke all on function public.set_cash_flow_account_mapping(uuid,uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.set_cash_flow_account_mapping(uuid,uuid,uuid,text) to authenticated;
