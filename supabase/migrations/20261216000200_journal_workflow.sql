-- ACCOUNTANT AI journal workflow layer.
-- Apply AFTER database/schema.sql and its provisioning RPC additions.
-- This file records the journal workflow currently installed in the hosted
-- development database. It is intentionally idempotent for repeatable setup.

create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

create or replace function private.create_journal_draft(
  p_organization_id uuid,
  p_company_id uuid,
  p_period_id uuid,
  p_entry_date date,
  p_description text,
  p_lines jsonb
)
returns table(entry_id uuid, status text, line_count integer, total_debit numeric, total_credit numeric)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_entry_id uuid;
  v_line_count integer;
  v_debit numeric;
  v_credit numeric;
  v_line jsonb;
  v_account_id uuid;
  v_line_debit numeric;
  v_line_credit numeric;
  v_number bigint;
  v_description text := pg_catalog.btrim(p_description);
begin
  if v_user is null then raise exception using errcode='42501',message='Authentication required'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=p_organization_id
    and m.user_id=v_user and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;
  if not exists(select 1 from public.companies c where c.id=p_company_id and c.organization_id=p_organization_id) then
    raise exception using errcode='22023',message='Company does not belong to organization';
  end if;
  if v_description is null or pg_catalog.length(v_description) not between 1 and 500 then
    raise exception using errcode='22023',message='Journal description is required';
  end if;
  if p_lines is null or pg_catalog.jsonb_typeof(p_lines)<>'array'
    or pg_catalog.jsonb_array_length(p_lines)<2 or pg_catalog.jsonb_array_length(p_lines)>500 then
    raise exception using errcode='22023',message='Journal must contain between 2 and 500 lines';
  end if;
  perform 1 from public.companies c where c.id=p_company_id and c.organization_id=p_organization_id for update;
  if not exists(select 1 from public.accounting_periods ap where ap.id=p_period_id
    and ap.company_id=p_company_id and ap.organization_id=p_organization_id
    and ap.status='open' and p_entry_date between ap.starts_on and ap.ends_on) then
    raise exception using errcode='22023',message='Entry date must be inside an open accounting period';
  end if;

  v_debit:=0; v_credit:=0; v_line_count:=0;
  for v_line in select value from pg_catalog.jsonb_array_elements(p_lines)
  loop
    begin
      v_account_id:=(v_line->>'account_id')::uuid;
      v_line_debit:=coalesce((v_line->>'debit')::numeric,0);
      v_line_credit:=coalesce((v_line->>'credit')::numeric,0);
    exception when others then
      raise exception using errcode='22023',message='Invalid journal line data';
    end;
    if v_line_debit<0 or v_line_credit<0
      or ((v_line_debit>0 and v_line_credit>0) or (v_line_debit=0 and v_line_credit=0))
      or v_line_debit<>round(v_line_debit,4) or v_line_credit<>round(v_line_credit,4) then
      raise exception using errcode='22023',message='Each journal line must have one positive debit or credit with at most 4 decimals';
    end if;
    if not exists(select 1 from public.accounts a where a.id=v_account_id
      and a.company_id=p_company_id and a.organization_id=p_organization_id and a.is_active) then
      raise exception using errcode='22023',message='Journal line account is unavailable or inactive';
    end if;
    v_debit:=v_debit+v_line_debit; v_credit:=v_credit+v_line_credit; v_line_count:=v_line_count+1;
  end loop;
  if v_debit=0 or v_debit<>v_credit then
    raise exception using errcode='22023',message='Journal entry must be balanced and non-zero';
  end if;

  select coalesce(max(je.entry_number),0)+1 into v_number
    from public.journal_entries je where je.company_id=p_company_id;
  insert into public.journal_entries(organization_id,company_id,period_id,entry_number,entry_date,description,status,created_by)
  values(p_organization_id,p_company_id,p_period_id,v_number,p_entry_date,v_description,'draft',v_user)
  returning id into v_entry_id;

  v_line_count:=0;
  for v_line in select value from pg_catalog.jsonb_array_elements(p_lines)
  loop
    v_account_id:=(v_line->>'account_id')::uuid;
    v_line_debit:=coalesce((v_line->>'debit')::numeric,0);
    v_line_credit:=coalesce((v_line->>'credit')::numeric,0);
    insert into public.journal_entry_lines(organization_id,company_id,journal_entry_id,line_number,account_id,description,debit,credit)
    values(p_organization_id,p_company_id,v_entry_id,v_line_count+1,v_account_id,
      nullif(pg_catalog.btrim(v_line->>'description'),''),v_line_debit,v_line_credit);
    v_line_count:=v_line_count+1;
  end loop;

  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(p_organization_id,p_company_id,v_user,'journal_entry.draft_created','journal_entry',v_entry_id,
    pg_catalog.jsonb_build_object('entry_number',v_number,'line_count',v_line_count,'total',v_debit));
  return query select v_entry_id,'draft'::text,v_line_count,v_debit,v_credit;
end;
$function$;

create or replace function private.approve_journal_entry(p_company_id uuid, p_entry_id uuid)
returns table(entry_id uuid, status text, approved_by uuid, approved_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $function$
declare v_user uuid:=auth.uid(); v_org uuid; v_creator uuid;
begin
  if v_user is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select je.organization_id,je.created_by into v_org,v_creator
    from public.journal_entries je where je.id=p_entry_id and je.company_id=p_company_id for update;
  if v_org is null then raise exception using errcode='P0002',message='Journal entry not found'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=v_org
    and m.user_id=v_user and m.role in ('owner','admin','approver')) then
    raise exception using errcode='42501',message='Approval permission required';
  end if;
  if v_creator=v_user then raise exception using errcode='42501',message='Entry creator cannot approve their own entry'; end if;
  update public.journal_entries as je
    set status='approved', approved_by=v_user, approved_at=pg_catalog.now()
    where je.id=p_entry_id and je.company_id=p_company_id and je.status='draft';
  if not found then raise exception using errcode='22023',message='Only draft entries can be approved'; end if;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id)
    values(v_org,p_company_id,v_user,'journal_entry.approved','journal_entry',p_entry_id);
  return query select je.id,je.status,je.approved_by,je.approved_at from public.journal_entries je where je.id=p_entry_id;
end;
$function$;

create or replace function private.post_journal_entry(p_company_id uuid, p_entry_id uuid)
returns table(entry_id uuid, status text, entry_number bigint, posted_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $function$
declare v_user uuid:=auth.uid(); v_org uuid; v_period uuid; v_date date; v_number bigint; v_debit numeric; v_credit numeric;
begin
  if v_user is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select je.organization_id,je.period_id,je.entry_date into v_org,v_period,v_date
    from public.journal_entries je where je.id=p_entry_id and je.company_id=p_company_id for update;
  if v_org is null then raise exception using errcode='P0002',message='Journal entry not found'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=v_org
    and m.user_id=v_user and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Posting permission required';
  end if;
  if not exists(select 1 from public.accounting_periods ap where ap.id=v_period
    and ap.company_id=p_company_id and ap.status='open' and v_date between ap.starts_on and ap.ends_on) then
    raise exception using errcode='22023',message='Accounting period is not open';
  end if;
  select coalesce(sum(l.debit),0),coalesce(sum(l.credit),0) into v_debit,v_credit
    from public.journal_entry_lines l where l.journal_entry_id=p_entry_id and l.company_id=p_company_id;
  if v_debit=0 or v_debit<>v_credit or
    (select count(*) from public.journal_entry_lines l where l.journal_entry_id=p_entry_id and l.company_id=p_company_id)<2 then
    raise exception using errcode='22023',message='Journal entry is not balanced';
  end if;
  if exists(select 1 from public.journal_entry_lines l join public.accounts a
    on a.id=l.account_id and a.company_id=l.company_id where l.journal_entry_id=p_entry_id and not a.is_active) then
    raise exception using errcode='22023',message='Journal entry contains inactive accounts';
  end if;
  update public.journal_entries as je
    set status='posted', posted_by=v_user, posted_at=pg_catalog.now()
    where je.id=p_entry_id and je.company_id=p_company_id and je.status='approved';
  if not found then raise exception using errcode='22023',message='Only approved entries can be posted'; end if;
  v_number := (select je.entry_number from public.journal_entries je where je.id=p_entry_id);
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
    values(v_org,p_company_id,v_user,'journal_entry.posted','journal_entry',p_entry_id,
      pg_catalog.jsonb_build_object('entry_number',v_number,'total_debit',v_debit,'total_credit',v_credit));
  return query select je.id,je.status,je.entry_number,je.posted_at from public.journal_entries je where je.id=p_entry_id;
end;
$function$;

create or replace function private.prevent_posted_journal_mutation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare v_status text;
begin
  if tg_table_name='journal_entries' then
    if tg_op='DELETE' and old.status='posted' then
      raise exception using errcode='55000',message='Posted journal entries are immutable';
    elsif tg_op='UPDATE' and old.status='posted' then
      raise exception using errcode='55000',message='Posted journal entries are immutable';
    end if;
    if tg_op='DELETE' then return old; else return new; end if;
  end if;
  if tg_op='DELETE' then
    select je.status into v_status from public.journal_entries je
      where je.id=old.journal_entry_id and je.company_id=old.company_id;
  else
    select je.status into v_status from public.journal_entries je
      where je.id=new.journal_entry_id and je.company_id=new.company_id;
  end if;
  if v_status='posted' then
    raise exception using errcode='55000',message='Lines of posted journal entries are immutable';
  end if;
  if tg_op='DELETE' then return old; else return new; end if;
end;
$function$;

revoke all on function private.create_journal_draft(uuid,uuid,uuid,date,text,jsonb) from public,anon,authenticated;
revoke all on function private.approve_journal_entry(uuid,uuid) from public,anon,authenticated;
revoke all on function private.post_journal_entry(uuid,uuid) from public,anon,authenticated;
revoke all on function private.prevent_posted_journal_mutation() from public,anon,authenticated;
grant execute on function private.create_journal_draft(uuid,uuid,uuid,date,text,jsonb) to authenticated;
grant execute on function private.approve_journal_entry(uuid,uuid) to authenticated;
grant execute on function private.post_journal_entry(uuid,uuid) to authenticated;

create or replace function public.create_journal_draft(
  p_organization_id uuid,p_company_id uuid,p_period_id uuid,p_entry_date date,p_description text,p_lines jsonb
)
returns table(entry_id uuid,status text,line_count integer,total_debit numeric,total_credit numeric)
language sql security invoker set search_path=''
as $function$ select * from private.create_journal_draft(p_organization_id,p_company_id,p_period_id,p_entry_date,p_description,p_lines); $function$;

create or replace function public.approve_journal_entry(p_company_id uuid,p_entry_id uuid)
returns table(entry_id uuid,status text,approved_by uuid,approved_at timestamptz)
language sql security invoker set search_path=''
as $function$ select * from private.approve_journal_entry(p_company_id,p_entry_id); $function$;

create or replace function public.post_journal_entry(p_company_id uuid,p_entry_id uuid)
returns table(entry_id uuid,status text,entry_number bigint,posted_at timestamptz)
language sql security invoker set search_path=''
as $function$ select * from private.post_journal_entry(p_company_id,p_entry_id); $function$;

revoke all on function public.create_journal_draft(uuid,uuid,uuid,date,text,jsonb) from public,anon,authenticated;
revoke all on function public.approve_journal_entry(uuid,uuid) from public,anon,authenticated;
revoke all on function public.post_journal_entry(uuid,uuid) from public,anon,authenticated;
grant execute on function public.create_journal_draft(uuid,uuid,uuid,date,text,jsonb) to authenticated;
grant execute on function public.approve_journal_entry(uuid,uuid) to authenticated;
grant execute on function public.post_journal_entry(uuid,uuid) to authenticated;

drop trigger if exists prevent_posted_journal_entry_mutation on public.journal_entries;
create trigger prevent_posted_journal_entry_mutation
before delete or update on public.journal_entries
for each row execute function private.prevent_posted_journal_mutation();

drop trigger if exists prevent_posted_journal_line_mutation on public.journal_entry_lines;
create trigger prevent_posted_journal_line_mutation
before insert or delete or update on public.journal_entry_lines
for each row execute function private.prevent_posted_journal_mutation();
