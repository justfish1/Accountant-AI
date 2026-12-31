-- Depreciation runs represent one full calendar month. This prevents a single
-- monthly installment from being treated as the charge for an annual period.
-- Assets placed in service mid-month begin in the next full month; the final
-- installment is capped at the remaining depreciable basis.
create or replace function private.create_fixed_asset_depreciation_run(
 p_organization_id uuid,p_company_id uuid,p_period_id uuid,p_run_number text,p_depreciation_date date
) returns table(run_id uuid,status text,line_count integer)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_id uuid; v_period record; v_asset record; v_n integer:=0; v_amount numeric;
begin
 if v_actor is null or not exists(select 1 from public.organization_members m where m.organization_id=p_organization_id
  and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
  raise exception using errcode='42501',message='Fixed asset permission required'; end if;
 perform 1 from public.companies c where c.id=p_company_id and c.organization_id=p_organization_id for update;
 select ap.starts_on,ap.ends_on,ap.status into v_period from public.accounting_periods ap
 where ap.id=p_period_id and ap.company_id=p_company_id and ap.organization_id=p_organization_id for update;
 if not found then raise exception using errcode='22023',message='Accounting period not found'; end if;
 if v_period.status<>'open' or p_depreciation_date not between v_period.starts_on and v_period.ends_on then
  raise exception using errcode='22023',message='Depreciation date must be within an open accounting period'; end if;
 if v_period.starts_on<>pg_catalog.date_trunc('month',v_period.starts_on)::date
   or v_period.ends_on<>(v_period.starts_on+interval '1 month'-interval '1 day')::date
   or p_depreciation_date<>v_period.ends_on then
  raise exception using errcode='22023',
   message='Depreciation runs require a single calendar-month period and its final date'; end if;
 if p_run_number is null or length(btrim(p_run_number)) not between 1 and 80 then
  raise exception using errcode='22023',message='Invalid depreciation run number'; end if;
 insert into public.fixed_asset_depreciation_runs(organization_id,company_id,period_id,run_number,depreciation_date,created_by)
 values(p_organization_id,p_company_id,p_period_id,btrim(p_run_number),p_depreciation_date,v_actor) returning id into v_id;
 for v_asset in select a.* from public.fixed_assets a where a.company_id=p_company_id and a.organization_id=p_organization_id
  and a.status='active' and a.in_service_date<=v_period.starts_on
  and a.accumulated_depreciation<a.acquisition_cost-a.salvage_value
  order by a.asset_number for update
 loop
  v_amount:=least(round((v_asset.acquisition_cost-v_asset.salvage_value)/v_asset.useful_life_months,4),
   v_asset.acquisition_cost-v_asset.salvage_value-v_asset.accumulated_depreciation);
  if v_amount>0 then
   insert into public.fixed_asset_depreciation_run_lines(organization_id,company_id,run_id,asset_id,line_number,
    opening_accumulated_depreciation,depreciation_amount,closing_accumulated_depreciation)
   values(p_organization_id,p_company_id,v_id,v_asset.id,v_n+1,v_asset.accumulated_depreciation,v_amount,v_asset.accumulated_depreciation+v_amount);
   v_n:=v_n+1;
  end if;
 end loop;
 if v_n=0 then raise exception using errcode='22023',message='No active depreciable assets are eligible for this period'; end if;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(p_organization_id,p_company_id,v_actor,'fixed_asset.depreciation_run_created','fixed_asset_depreciation_run',v_id,
  pg_catalog.jsonb_build_object('run_number',btrim(p_run_number),'line_count',v_n,'depreciation_date',p_depreciation_date));
 return query select v_id,'draft'::text,v_n;
end;
$function$;
