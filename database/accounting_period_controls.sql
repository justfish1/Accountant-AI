-- Controlled accounting-period close/reopen workflow.
-- Both operations serialize on the company row so draft creation cannot race a close.
create or replace function private.close_accounting_period(p_company_id uuid,p_period_id uuid)
returns table(period_id uuid,status text)
language plpgsql
security definer
set search_path = ''
as $function$
declare v_user uuid:=auth.uid(); v_org uuid; v_status text;
begin
  if v_user is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select c.organization_id into v_org from public.companies c where c.id=p_company_id for update;
  if v_org is null then raise exception using errcode='P0002',message='Company not found'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=v_org
    and m.user_id=v_user and m.role in ('owner','admin')) then
    raise exception using errcode='42501',message='Organization administrator access required';
  end if;
  select ap.status into v_status from public.accounting_periods ap
    where ap.id=p_period_id and ap.company_id=p_company_id and ap.organization_id=v_org for update;
  if v_status is null then raise exception using errcode='P0002',message='Accounting period not found'; end if;
  if v_status<>'open' then raise exception using errcode='22023',message='Accounting period is not open'; end if;
  if exists(select 1 from public.journal_entries je where je.company_id=p_company_id
    and je.period_id=p_period_id and je.status in ('draft','approved')) then
    raise exception using errcode='55000',message='All draft and approved journal entries must be resolved before closing';
  end if;
  update public.accounting_periods set status='closed'
    where id=p_period_id and company_id=p_company_id;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id)
    values(v_org,p_company_id,v_user,'accounting_period.closed','accounting_period',p_period_id);
  return query select ap.id,ap.status from public.accounting_periods ap where ap.id=p_period_id;
end;
$function$;

create or replace function private.reopen_accounting_period(p_company_id uuid,p_period_id uuid,p_reason text)
returns table(period_id uuid,status text)
language plpgsql
security definer
set search_path = ''
as $function$
declare v_user uuid:=auth.uid(); v_org uuid; v_status text; v_reason text:=pg_catalog.btrim(p_reason);
begin
  if v_user is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select c.organization_id into v_org from public.companies c where c.id=p_company_id for update;
  if v_org is null then raise exception using errcode='P0002',message='Company not found'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=v_org
    and m.user_id=v_user and m.role in ('owner','admin')) then
    raise exception using errcode='42501',message='Organization administrator access required';
  end if;
  select ap.status into v_status from public.accounting_periods ap
    where ap.id=p_period_id and ap.company_id=p_company_id and ap.organization_id=v_org for update;
  if v_status is null then raise exception using errcode='P0002',message='Accounting period not found'; end if;
  if v_status<>'closed' then raise exception using errcode='22023',message='Accounting period is not closed'; end if;
  if v_reason is null or pg_catalog.length(v_reason) not between 10 and 500 then
    raise exception using errcode='22023',message='A reason between 10 and 500 characters is required';
  end if;
  update public.accounting_periods set status='open'
    where id=p_period_id and company_id=p_company_id;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
    values(v_org,p_company_id,v_user,'accounting_period.reopened','accounting_period',p_period_id,
      pg_catalog.jsonb_build_object('reason',v_reason));
  return query select ap.id,ap.status from public.accounting_periods ap where ap.id=p_period_id;
end;
$function$;

revoke all on function private.close_accounting_period(uuid,uuid) from public,anon,authenticated;
revoke all on function private.reopen_accounting_period(uuid,uuid,text) from public,anon,authenticated;
grant execute on function private.close_accounting_period(uuid,uuid) to authenticated;
grant execute on function private.reopen_accounting_period(uuid,uuid,text) to authenticated;

create or replace function public.close_accounting_period(p_company_id uuid,p_period_id uuid)
returns table(period_id uuid,status text)
language sql security invoker set search_path=''
as $function$ select * from private.close_accounting_period(p_company_id,p_period_id); $function$;

create or replace function public.reopen_accounting_period(p_company_id uuid,p_period_id uuid,p_reason text)
returns table(period_id uuid,status text)
language sql security invoker set search_path=''
as $function$ select * from private.reopen_accounting_period(p_company_id,p_period_id,p_reason); $function$;

revoke all on function public.close_accounting_period(uuid,uuid) from public,anon,authenticated;
revoke all on function public.reopen_accounting_period(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.close_accounting_period(uuid,uuid) to authenticated;
grant execute on function public.reopen_accounting_period(uuid,uuid,text) to authenticated;
