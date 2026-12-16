-- ACCOUNTANT AI posted-entry reversal workflow.
-- A reversal is a new draft with debit/credit sides swapped. The original
-- posted entry remains immutable and is never edited or silently relabeled.
create unique index if not exists journal_entries_one_reversal_per_original
  on public.journal_entries(company_id, reversal_of_entry_id)
  where reversal_of_entry_id is not null;

create or replace function private.create_journal_reversal(
  p_company_id uuid,
  p_original_entry_id uuid,
  p_period_id uuid,
  p_reversal_date date,
  p_description text default null
)
returns table(entry_id uuid, status text, reversal_of_entry_id uuid, line_count integer,
              total_debit numeric, total_credit numeric)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_org uuid;
  v_original_status text;
  v_original_reversal_of uuid;
  v_entry_id uuid;
  v_number bigint;
  v_description text;
  v_count integer;
  v_debit numeric;
  v_credit numeric;
begin
  if v_user is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;

  select je.organization_id,je.status,je.reversal_of_entry_id
    into v_org,v_original_status,v_original_reversal_of
    from public.journal_entries je
    where je.id=p_original_entry_id and je.company_id=p_company_id
    for update;

  if v_org is null then
    raise exception using errcode='P0002',message='Original journal entry not found';
  end if;
  if not exists(select 1 from public.organization_members m
    where m.organization_id=v_org and m.user_id=v_user
      and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;
  if v_original_status<>'posted' or v_original_reversal_of is not null then
    raise exception using errcode='22023',message='Only original posted entries can be reversed';
  end if;
  if exists(select 1 from public.journal_entries r
    where r.company_id=p_company_id and r.reversal_of_entry_id=p_original_entry_id) then
    raise exception using errcode='23505',message='Journal entry has already been reversed';
  end if;

  perform 1 from public.companies c
    where c.id=p_company_id and c.organization_id=v_org for update;

  if not exists(select 1 from public.accounting_periods ap
    where ap.id=p_period_id and ap.company_id=p_company_id and ap.organization_id=v_org
      and ap.status='open' and p_reversal_date between ap.starts_on and ap.ends_on) then
    raise exception using errcode='22023',message='Reversal date must be inside an open accounting period';
  end if;

  select count(*),coalesce(sum(l.credit),0),coalesce(sum(l.debit),0)
    into v_count,v_debit,v_credit
    from public.journal_entry_lines l
    where l.company_id=p_company_id and l.journal_entry_id=p_original_entry_id;
  if v_count<2 or v_debit=0 or v_debit<>v_credit then
    raise exception using errcode='22023',message='Original entry is not balanced';
  end if;

  v_description:=coalesce(nullif(pg_catalog.btrim(p_description),''),'Reversal of journal entry '||p_original_entry_id::text);
  if pg_catalog.length(v_description)>500 then
    raise exception using errcode='22023',message='Reversal description is too long';
  end if;

  select coalesce(max(je.entry_number),0)+1 into v_number
    from public.journal_entries je where je.company_id=p_company_id;

  insert into public.journal_entries(
    organization_id,company_id,period_id,entry_number,entry_date,description,status,created_by,reversal_of_entry_id
  )
  values(v_org,p_company_id,p_period_id,v_number,p_reversal_date,v_description,'draft',v_user,p_original_entry_id)
  returning id into v_entry_id;

  insert into public.journal_entry_lines(
    organization_id,company_id,journal_entry_id,line_number,account_id,description,debit,credit
  )
  select l.organization_id,l.company_id,v_entry_id,l.line_number,l.account_id,
    coalesce(l.description,'Reversal'),l.credit,l.debit
  from public.journal_entry_lines l
  where l.company_id=p_company_id and l.journal_entry_id=p_original_entry_id
  order by l.line_number;

  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_org,p_company_id,v_user,'journal_entry.reversal_draft_created','journal_entry',v_entry_id,
    pg_catalog.jsonb_build_object('reversal_of_entry_id',p_original_entry_id,'entry_number',v_number,
      'line_count',v_count,'total',v_debit));

  return query select v_entry_id,'draft'::text,p_original_entry_id,v_count,v_debit,v_credit;
end;
$function$;

revoke all on function private.create_journal_reversal(uuid,uuid,uuid,date,text) from public,anon,authenticated;
grant execute on function private.create_journal_reversal(uuid,uuid,uuid,date,text) to authenticated;

create or replace function public.create_journal_reversal(
  p_company_id uuid,p_original_entry_id uuid,p_period_id uuid,p_reversal_date date,p_description text default null
)
returns table(entry_id uuid,status text,reversal_of_entry_id uuid,line_count integer,total_debit numeric,total_credit numeric)
language sql
security invoker
set search_path = ''
as $function$
  select * from private.create_journal_reversal(
    p_company_id,p_original_entry_id,p_period_id,p_reversal_date,p_description
  );
$function$;

revoke all on function public.create_journal_reversal(uuid,uuid,uuid,date,text) from public,anon,authenticated;
grant execute on function public.create_journal_reversal(uuid,uuid,uuid,date,text) to authenticated;
