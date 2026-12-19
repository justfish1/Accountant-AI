-- Permit legitimate prior-period clearing entries, but never match a future-dated
-- general-ledger movement to an earlier bank statement period.
create or replace function private.match_bank_reconciliation_line(
  p_company_id uuid,p_statement_line_id uuid,p_journal_entry_line_id uuid
) returns table(match_id uuid,status text)
language plpgsql security definer set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_org uuid;
  v_statement uuid;
  v_account uuid;
  v_amount numeric;
  v_period_end date;
  v_ledger_amount numeric;
  v_entry_status text;
  v_entry_date date;
  v_match uuid;
begin
  select l.organization_id,l.statement_id,s.bank_account_id,l.signed_amount,s.period_end
    into v_org,v_statement,v_account,v_amount,v_period_end
  from public.bank_reconciliation_lines l
  join public.bank_reconciliation_statements s
    on s.id=l.statement_id and s.company_id=l.company_id
  join public.accounts a
    on a.id=s.bank_account_id and a.company_id=s.company_id
    and a.organization_id=s.organization_id
  where l.id=p_statement_line_id and l.company_id=p_company_id and s.status='draft'
    and a.account_type='asset' and a.is_active and a.is_cash_bank
  for update of l,s,a;

  if v_org is null then
    raise exception using errcode='22023',message='Unmatched draft statement line not found';
  end if;
  if not exists(
    select 1 from public.organization_members m
    where m.organization_id=v_org and m.user_id=v_actor
      and m.role in ('owner','admin','accountant')
  ) then
    raise exception using errcode='42501',message='Accounting permission required';
  end if;

  select (jl.debit-jl.credit),je.status,je.entry_date
    into v_ledger_amount,v_entry_status,v_entry_date
  from public.journal_entry_lines jl
  join public.journal_entries je
    on je.id=jl.journal_entry_id and je.company_id=jl.company_id
  where jl.id=p_journal_entry_line_id and jl.company_id=p_company_id
    and jl.account_id=v_account;

  if not found or v_entry_status<>'posted' then
    raise exception using errcode='22023',message='Match must reference a posted journal line on this bank account';
  end if;
  -- Prior-period book entries may clear in this statement; future-dated
  -- entries cannot be used to reconcile an earlier statement period.
  if v_entry_date>v_period_end then
    raise exception using errcode='22023',message='Journal entry date cannot be after the bank statement period end';
  end if;
  if v_ledger_amount<>v_amount then
    raise exception using errcode='22023',message='Bank statement amount must exactly equal the signed posted ledger amount';
  end if;
  if exists(
    select 1 from public.bank_reconciliation_matches m
    where m.company_id=p_company_id and m.voided_at is null
      and (m.statement_line_id=p_statement_line_id or m.journal_entry_line_id=p_journal_entry_line_id)
  ) then
    raise exception using errcode='23505',message='Statement line or journal line is already matched';
  end if;

  insert into public.bank_reconciliation_matches(
    organization_id,company_id,statement_id,statement_line_id,journal_entry_line_id,matched_by
  ) values(v_org,p_company_id,v_statement,p_statement_line_id,p_journal_entry_line_id,v_actor)
  returning id into v_match;

  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values(
    v_org,p_company_id,v_actor,'bank_reconciliation.line_matched',
    'bank_reconciliation_match',v_match,
    pg_catalog.jsonb_build_object(
      'statement_line_id',p_statement_line_id,
      'journal_entry_line_id',p_journal_entry_line_id
    )
  );
  return query select v_match,'matched'::text;
end;
$function$;

revoke all on function private.match_bank_reconciliation_line(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function private.match_bank_reconciliation_line(uuid,uuid,uuid) to authenticated;

create or replace function public.match_bank_reconciliation_line(
  p_company_id uuid,p_statement_line_id uuid,p_journal_entry_line_id uuid
) returns table(match_id uuid,status text)
language sql security invoker set search_path=''
as $function$
  select * from private.match_bank_reconciliation_line($1,$2,$3);
$function$;

revoke all on function public.match_bank_reconciliation_line(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.match_bank_reconciliation_line(uuid,uuid,uuid) to authenticated;
