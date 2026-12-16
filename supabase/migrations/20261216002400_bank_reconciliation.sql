-- Bank reconciliation foundation: statement lines must be matched to posted ledger lines.
-- No automatic journal creation is performed by this module.
create table public.bank_reconciliation_statements (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  company_id uuid not null,
  bank_account_id uuid not null,
  statement_number text not null check (length(btrim(statement_number)) between 1 and 120),
  currency char(3) not null check (currency ~ '^[A-Z]{3}
  period_end date not null,
  opening_balance numeric(20,4) not null,
  closing_balance numeric(20,4) not null,
  status text not null default 'draft' check (status in ('draft','reconciled','voided')),
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  reconciled_by uuid references auth.users(id) on delete restrict,
  reconciled_at timestamptz,
  voided_by uuid references auth.users(id) on delete restrict,
  voided_at timestamptz,
  void_reason text,
  unique(company_id,id),
  unique(company_id,statement_number),
  foreign key (organization_id,company_id)
    references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,bank_account_id)
    references public.accounts(company_id,id) on delete restrict,
  check (period_end >= period_start),
  check ((status='reconciled' and reconciled_by is not null and reconciled_at is not null)
      or (status<>'reconciled' and reconciled_by is null and reconciled_at is null)),
  check ((status='voided' and voided_by is not null and voided_at is not null and void_reason is not null)
      or (status<>'voided' and voided_by is null and voided_at is null and void_reason is null))
);
create index bank_reconciliation_statements_company_date_idx
  on public.bank_reconciliation_statements(company_id,period_end desc);
create table public.bank_reconciliation_lines (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  company_id uuid not null,
  statement_id uuid not null,
  line_number integer not null check (line_number>0),
  transaction_date date not null,
  description text not null check (length(btrim(description)) between 1 and 500),
  reference text check (reference is null or length(reference)<=120),
  signed_amount numeric(20,4) not null check (signed_amount<>0),
  created_at timestamptz not null default now(),
  unique(statement_id,line_number),
  unique(company_id,id),
  foreign key (organization_id,company_id)
    references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,statement_id)
    references public.bank_reconciliation_statements(company_id,id) on delete restrict,
  check (transaction_date is not null)
);
create index bank_reconciliation_lines_statement_idx
  on public.bank_reconciliation_lines(company_id,statement_id,line_number);
create table public.bank_reconciliation_matches (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  company_id uuid not null,
  statement_id uuid not null,
  statement_line_id uuid not null,
  journal_entry_line_id uuid not null,
  matched_by uuid not null references auth.users(id) on delete restrict,
  matched_at timestamptz not null default now(),
  voided_by uuid references auth.users(id) on delete restrict,
  voided_at timestamptz,
  foreign key (organization_id,company_id)
    references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,statement_id)
    references public.bank_reconciliation_statements(company_id,id) on delete restrict,
  foreign key (company_id,statement_line_id)
    references public.bank_reconciliation_lines(company_id,id) on delete restrict,
  foreign key (company_id,journal_entry_line_id)
    references public.journal_entry_lines(company_id,id) on delete restrict
);
create unique index bank_reconciliation_match_statement_line_active_uidx
  on public.bank_reconciliation_matches(company_id,statement_line_id) where voided_at is null;
create unique index bank_reconciliation_match_journal_line_active_uidx
  on public.bank_reconciliation_matches(company_id,journal_entry_line_id) where voided_at is null;
create index bank_reconciliation_matches_statement_idx
  on public.bank_reconciliation_matches(company_id,statement_id);

alter table public.bank_reconciliation_statements enable row level security;
alter table public.bank_reconciliation_lines enable row level security;
alter table public.bank_reconciliation_matches enable row level security;
create policy bank_reconciliation_statements_member_read
  on public.bank_reconciliation_statements for select to authenticated
  using (exists(select 1 from public.organization_members m
    where m.organization_id=bank_reconciliation_statements.organization_id and m.user_id=(select auth.uid())));
create policy bank_reconciliation_lines_member_read
  on public.bank_reconciliation_lines for select to authenticated
  using (exists(select 1 from public.organization_members m
    where m.organization_id=bank_reconciliation_lines.organization_id and m.user_id=(select auth.uid())));
create policy bank_reconciliation_matches_member_read
  on public.bank_reconciliation_matches for select to authenticated
  using (exists(select 1 from public.organization_members m
    where m.organization_id=bank_reconciliation_matches.organization_id and m.user_id=(select auth.uid())));
revoke insert,update,delete on public.bank_reconciliation_statements,
  public.bank_reconciliation_lines,public.bank_reconciliation_matches from anon,authenticated;
grant select on public.bank_reconciliation_statements,
  public.bank_reconciliation_lines,public.bank_reconciliation_matches to authenticated;

create schema if not exists private;
revoke all on schema private from public,anon;
grant usage on schema private to authenticated;

create or replace function private.create_bank_reconciliation_statement(
  p_organization_id uuid,p_company_id uuid,p_bank_account_id uuid,p_statement_number text,
  p_period_start date,p_period_end date,p_opening_balance numeric,p_closing_balance numeric
) returns table(statement_id uuid,status text)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_statement uuid; v_currency char(3);
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=p_organization_id
    and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting permission required';
  end if;
  select c.base_currency into v_currency from public.companies c
    where c.id=p_company_id and c.organization_id=p_organization_id;
  if v_currency is null then
    raise exception using errcode='22023',message='Company does not belong to organization';
  end if;
  if not exists(select 1 from public.accounts a where a.id=p_bank_account_id
    and a.company_id=p_company_id and a.organization_id=p_organization_id
    and a.account_type='asset' and a.is_active and a.is_cash_bank) then
    raise exception using errcode='22023',message='Choose an active cash/bank asset account';
  end if;
  if p_statement_number is null or length(btrim(p_statement_number)) not between 1 and 120
    or p_period_start is null or p_period_end is null or p_period_end<p_period_start
    or p_opening_balance is null or p_closing_balance is null
    or p_opening_balance<>round(p_opening_balance,4) or p_closing_balance<>round(p_closing_balance,4) then
    raise exception using errcode='22023',message='Invalid statement details';
  end if;
  insert into public.bank_reconciliation_statements(organization_id,company_id,bank_account_id,
    statement_number,currency,period_start,period_end,opening_balance,closing_balance,created_by)
  values(p_organization_id,p_company_id,p_bank_account_id,btrim(p_statement_number),v_currency,
    p_period_start,p_period_end,p_opening_balance,p_closing_balance,v_actor)
  returning id into v_statement;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(p_organization_id,p_company_id,v_actor,'bank_reconciliation.statement_created',
    'bank_reconciliation_statement',v_statement,pg_catalog.jsonb_build_object('statement_number',btrim(p_statement_number)));
  return query select v_statement,'draft'::text;
end;
$function$;
revoke all on function private.create_bank_reconciliation_statement(uuid,uuid,uuid,text,date,date,numeric,numeric) from public,anon,authenticated;
grant execute on function private.create_bank_reconciliation_statement(uuid,uuid,uuid,text,date,date,numeric,numeric) to authenticated;
create or replace function public.create_bank_reconciliation_statement(
  p_organization_id uuid,p_company_id uuid,p_bank_account_id uuid,p_statement_number text,
  p_period_start date,p_period_end date,p_opening_balance numeric,p_closing_balance numeric
) returns table(statement_id uuid,status text)
language sql security invoker set search_path=''
as $function$ select * from private.create_bank_reconciliation_statement($1,$2,$3,$4,$5,$6,$7,$8); $function$;
revoke all on function public.create_bank_reconciliation_statement(uuid,uuid,uuid,text,date,date,numeric,numeric) from public,anon,authenticated;
grant execute on function public.create_bank_reconciliation_statement(uuid,uuid,uuid,text,date,date,numeric,numeric) to authenticated;

create or replace function private.add_bank_reconciliation_line(
  p_company_id uuid,p_statement_id uuid,p_transaction_date date,p_description text,
  p_reference text,p_signed_amount numeric
) returns table(line_id uuid,line_number integer)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_start date; v_end date; v_number integer; v_line uuid;
begin
  select s.organization_id,s.period_start,s.period_end into v_org,v_start,v_end
    from public.bank_reconciliation_statements s where s.id=p_statement_id and s.company_id=p_company_id
    and s.status='draft' for update;
  if v_org is null then raise exception using errcode='22023',message='Draft bank statement not found'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=v_org
    and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting permission required';
  end if;
  if p_transaction_date is null or p_transaction_date not between v_start and v_end
    or p_description is null or length(btrim(p_description)) not between 1 and 500
    or p_reference is not null and length(p_reference)>120
    or p_signed_amount is null or p_signed_amount=0 or p_signed_amount<>round(p_signed_amount,4) then
    raise exception using errcode='22023',message='Invalid bank statement line';
  end if;
  select coalesce(max(l.line_number),0)+1 into v_number from public.bank_reconciliation_lines l
    where l.statement_id=p_statement_id and l.company_id=p_company_id;
  insert into public.bank_reconciliation_lines(organization_id,company_id,statement_id,line_number,
    transaction_date,description,reference,signed_amount)
  values(v_org,p_company_id,p_statement_id,v_number,p_transaction_date,btrim(p_description),nullif(btrim(p_reference),''),p_signed_amount)
  returning id into v_line;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_org,p_company_id,v_actor,'bank_reconciliation.line_added','bank_reconciliation_line',v_line,
    pg_catalog.jsonb_build_object('statement_id',p_statement_id,'signed_amount',p_signed_amount));
  return query select v_line,v_number;
end;
$function$;
revoke all on function private.add_bank_reconciliation_line(uuid,uuid,date,text,text,numeric) from public,anon,authenticated;
grant execute on function private.add_bank_reconciliation_line(uuid,uuid,date,text,text,numeric) to authenticated;
create or replace function public.add_bank_reconciliation_line(
  p_company_id uuid,p_statement_id uuid,p_transaction_date date,p_description text,p_reference text,p_signed_amount numeric
) returns table(line_id uuid,line_number integer)
language sql security invoker set search_path=''
as $function$ select * from private.add_bank_reconciliation_line($1,$2,$3,$4,$5,$6); $function$;
revoke all on function public.add_bank_reconciliation_line(uuid,uuid,date,text,text,numeric) from public,anon,authenticated;
grant execute on function public.add_bank_reconciliation_line(uuid,uuid,date,text,text,numeric) to authenticated;

create or replace function private.match_bank_reconciliation_line(
  p_company_id uuid,p_statement_line_id uuid,p_journal_entry_line_id uuid
) returns table(match_id uuid,status text)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_statement uuid; v_account uuid; v_amount numeric;
  v_ledger_amount numeric; v_entry_status text; v_match uuid;
begin
  select l.organization_id,l.statement_id,s.bank_account_id,l.signed_amount into v_org,v_statement,v_account,v_amount
  from public.bank_reconciliation_lines l join public.bank_reconciliation_statements s
    on s.id=l.statement_id and s.company_id=l.company_id
  join public.accounts a on a.id=s.bank_account_id and a.company_id=s.company_id
    and a.organization_id=s.organization_id
  where l.id=p_statement_line_id and l.company_id=p_company_id and s.status='draft'
    and a.account_type='asset' and a.is_active and a.is_cash_bank
  for update of l,s,a;
  if v_org is null then raise exception using errcode='22023',message='Unmatched draft statement line not found'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=v_org
    and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting permission required';
  end if;
  select (jl.debit-jl.credit),je.status into v_ledger_amount,v_entry_status
  from public.journal_entry_lines jl join public.journal_entries je
    on je.id=jl.journal_entry_id and je.company_id=jl.company_id
  where jl.id=p_journal_entry_line_id and jl.company_id=p_company_id
    and jl.account_id=v_account;
  if not found or v_entry_status<>'posted' then
    raise exception using errcode='22023',message='Match must reference a posted journal line on this bank account';
  end if;
  if v_ledger_amount<>v_amount then
    raise exception using errcode='22023',message='Bank statement amount must exactly equal the signed posted ledger amount';
  end if;
  if exists(select 1 from public.bank_reconciliation_matches m
    where m.company_id=p_company_id and m.voided_at is null and (m.statement_line_id=p_statement_line_id
      or m.journal_entry_line_id=p_journal_entry_line_id)) then
    raise exception using errcode='23505',message='Statement line or journal line is already matched';
  end if;
  insert into public.bank_reconciliation_matches(organization_id,company_id,statement_id,
    statement_line_id,journal_entry_line_id,matched_by)
  values(v_org,p_company_id,v_statement,p_statement_line_id,p_journal_entry_line_id,v_actor)
  returning id into v_match;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_org,p_company_id,v_actor,'bank_reconciliation.line_matched','bank_reconciliation_match',v_match,
    pg_catalog.jsonb_build_object('statement_line_id',p_statement_line_id,'journal_entry_line_id',p_journal_entry_line_id));
  return query select v_match,'matched'::text;
end;
$function$;
revoke all on function private.match_bank_reconciliation_line(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function private.match_bank_reconciliation_line(uuid,uuid,uuid) to authenticated;
create or replace function public.match_bank_reconciliation_line(
  p_company_id uuid,p_statement_line_id uuid,p_journal_entry_line_id uuid
) returns table(match_id uuid,status text)
language sql security invoker set search_path=''
as $function$ select * from private.match_bank_reconciliation_line($1,$2,$3); $function$;
revoke all on function public.match_bank_reconciliation_line(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.match_bank_reconciliation_line(uuid,uuid,uuid) to authenticated;

create or replace function private.finalize_bank_reconciliation_statement(p_company_id uuid,p_statement_id uuid)
returns table(statement_id uuid,status text,matched_line_count integer)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_open numeric; v_close numeric; v_sum numeric; v_count integer; v_matched integer;
begin
  select s.organization_id,s.opening_balance,s.closing_balance into v_org,v_open,v_close
  from public.bank_reconciliation_statements s where s.id=p_statement_id and s.company_id=p_company_id
    and s.status='draft' for update;
  if v_org is null then raise exception using errcode='22023',message='Draft bank statement not found'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=v_org
    and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting permission required';
  end if;
  perform 1 from public.bank_reconciliation_statements s join public.accounts a
    on a.id=s.bank_account_id and a.company_id=s.company_id
  where s.id=p_statement_id and s.company_id=p_company_id and a.account_type='asset'
    and a.is_active and a.is_cash_bank for update of a;
  if not found then raise exception using errcode='22023',message='Bank account must remain an active cash/bank asset'; end if;
  select count(*),count(m.id),coalesce(sum(l.signed_amount),0) into v_count,v_matched,v_sum
  from public.bank_reconciliation_lines l left join public.bank_reconciliation_matches m
    on m.statement_line_id=l.id and m.company_id=l.company_id
  where l.statement_id=p_statement_id and l.company_id=p_company_id;
  if v_count=0 or v_count<>v_matched then
    raise exception using errcode='22023',message='Every statement line must be matched before reconciliation';
  end if;
  if round(v_open+v_sum,4)<>round(v_close,4) then
    raise exception using errcode='22023',message='Opening balance plus statement movements does not equal closing balance';
  end if;
  update public.bank_reconciliation_statements s set status='reconciled',reconciled_by=v_actor,reconciled_at=pg_catalog.now()
    where s.id=p_statement_id and s.company_id=p_company_id and s.status='draft';
  if not found then raise exception using errcode='40001',message='Statement state changed during reconciliation'; end if;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_org,p_company_id,v_actor,'bank_reconciliation.statement_reconciled',
    'bank_reconciliation_statement',p_statement_id,
    pg_catalog.jsonb_build_object('line_count',v_count,'opening_balance',v_open,'movement_total',v_sum,'closing_balance',v_close));
  return query select p_statement_id,'reconciled'::text,v_matched;
end;
$function$;
revoke all on function private.finalize_bank_reconciliation_statement(uuid,uuid) from public,anon,authenticated;
grant execute on function private.finalize_bank_reconciliation_statement(uuid,uuid) to authenticated;
create or replace function public.finalize_bank_reconciliation_statement(p_company_id uuid,p_statement_id uuid)
returns table(statement_id uuid,status text,matched_line_count integer)
language sql security invoker set search_path=''
as $function$ select * from private.finalize_bank_reconciliation_statement($1,$2); $function$;
revoke all on function public.finalize_bank_reconciliation_statement(uuid,uuid) from public,anon,authenticated;
grant execute on function public.finalize_bank_reconciliation_statement(uuid,uuid) to authenticated;

create or replace function private.void_bank_reconciliation_statement(p_company_id uuid,p_statement_id uuid,p_reason text)
returns table(statement_id uuid,status text)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid;
begin
  select s.organization_id into v_org from public.bank_reconciliation_statements s
  where s.id=p_statement_id and s.company_id=p_company_id and s.status='draft' for update;
  if v_org is null then raise exception using errcode='22023',message='Only a draft statement can be voided'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=v_org
    and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting permission required';
  end if;
  if p_reason is null or length(btrim(p_reason)) not between 5 and 500 then
    raise exception using errcode='22023',message='Void reason must contain between 5 and 500 characters';
  end if;
  update public.bank_reconciliation_statements s set status='voided',voided_by=v_actor,
    voided_at=pg_catalog.now(),void_reason=btrim(p_reason)
  where s.id=p_statement_id and s.company_id=p_company_id and s.status='draft';
  update public.bank_reconciliation_matches m set voided_by=v_actor,voided_at=pg_catalog.now()
    where m.statement_id=p_statement_id and m.company_id=p_company_id and m.voided_at is null;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_org,p_company_id,v_actor,'bank_reconciliation.statement_voided',
    'bank_reconciliation_statement',p_statement_id,pg_catalog.jsonb_build_object('reason',btrim(p_reason)));
  return query select p_statement_id,'voided'::text;
end;
$function$;
revoke all on function private.void_bank_reconciliation_statement(uuid,uuid,text) from public,anon,authenticated;
grant execute on function private.void_bank_reconciliation_statement(uuid,uuid,text) to authenticated;
create or replace function public.void_bank_reconciliation_statement(p_company_id uuid,p_statement_id uuid,p_reason text)
returns table(statement_id uuid,status text)
language sql security invoker set search_path=''
as $function$ select * from private.void_bank_reconciliation_statement($1,$2,$3); $function$;
revoke all on function public.void_bank_reconciliation_statement(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.void_bank_reconciliation_statement(uuid,uuid,text) to authenticated;

grant select on public.bank_reconciliation_statements,public.bank_reconciliation_lines,
  public.bank_reconciliation_matches to authenticated;
),
  period_start date not null,
  period_end date not null,
  opening_balance numeric(20,4) not null,
  closing_balance numeric(20,4) not null,
  status text not null default 'draft' check (status in ('draft','reconciled','voided')),
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  reconciled_by uuid references auth.users(id) on delete restrict,
  reconciled_at timestamptz,
  voided_by uuid references auth.users(id) on delete restrict,
  voided_at timestamptz,
  void_reason text,
  unique(company_id,id),
  unique(company_id,statement_number),
  foreign key (organization_id,company_id)
    references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,bank_account_id)
    references public.accounts(company_id,id) on delete restrict,
  check (period_end >= period_start),
  check ((status='reconciled' and reconciled_by is not null and reconciled_at is not null)
      or (status<>'reconciled' and reconciled_by is null and reconciled_at is null)),
  check ((status='voided' and voided_by is not null and voided_at is not null and void_reason is not null)
      or (status<>'voided' and voided_by is null and voided_at is null and void_reason is null))
);
create index bank_reconciliation_statements_company_date_idx
  on public.bank_reconciliation_statements(company_id,period_end desc);
create table public.bank_reconciliation_lines (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  company_id uuid not null,
  statement_id uuid not null,
  line_number integer not null check (line_number>0),
  transaction_date date not null,
  description text not null check (length(btrim(description)) between 1 and 500),
  reference text check (reference is null or length(reference)<=120),
  signed_amount numeric(20,4) not null check (signed_amount<>0),
  created_at timestamptz not null default now(),
  unique(statement_id,line_number),
  unique(company_id,id),
  foreign key (organization_id,company_id)
    references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,statement_id)
    references public.bank_reconciliation_statements(company_id,id) on delete restrict,
  check (transaction_date is not null)
);
create index bank_reconciliation_lines_statement_idx
  on public.bank_reconciliation_lines(company_id,statement_id,line_number);
create table public.bank_reconciliation_matches (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  company_id uuid not null,
  statement_id uuid not null,
  statement_line_id uuid not null,
  journal_entry_line_id uuid not null,
  matched_by uuid not null references auth.users(id) on delete restrict,
  matched_at timestamptz not null default now(),
  voided_by uuid references auth.users(id) on delete restrict,
  voided_at timestamptz,
  foreign key (organization_id,company_id)
    references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,statement_id)
    references public.bank_reconciliation_statements(company_id,id) on delete restrict,
  foreign key (company_id,statement_line_id)
    references public.bank_reconciliation_lines(company_id,id) on delete restrict,
  foreign key (company_id,journal_entry_line_id)
    references public.journal_entry_lines(company_id,id) on delete restrict
);
create unique index bank_reconciliation_match_statement_line_active_uidx
  on public.bank_reconciliation_matches(company_id,statement_line_id) where voided_at is null;
create unique index bank_reconciliation_match_journal_line_active_uidx
  on public.bank_reconciliation_matches(company_id,journal_entry_line_id) where voided_at is null;
create index bank_reconciliation_matches_statement_idx
  on public.bank_reconciliation_matches(company_id,statement_id);

alter table public.bank_reconciliation_statements enable row level security;
alter table public.bank_reconciliation_lines enable row level security;
alter table public.bank_reconciliation_matches enable row level security;
create policy bank_reconciliation_statements_member_read
  on public.bank_reconciliation_statements for select to authenticated
  using (exists(select 1 from public.organization_members m
    where m.organization_id=bank_reconciliation_statements.organization_id and m.user_id=(select auth.uid())));
create policy bank_reconciliation_lines_member_read
  on public.bank_reconciliation_lines for select to authenticated
  using (exists(select 1 from public.organization_members m
    where m.organization_id=bank_reconciliation_lines.organization_id and m.user_id=(select auth.uid())));
create policy bank_reconciliation_matches_member_read
  on public.bank_reconciliation_matches for select to authenticated
  using (exists(select 1 from public.organization_members m
    where m.organization_id=bank_reconciliation_matches.organization_id and m.user_id=(select auth.uid())));
revoke insert,update,delete on public.bank_reconciliation_statements,
  public.bank_reconciliation_lines,public.bank_reconciliation_matches from anon,authenticated;
grant select on public.bank_reconciliation_statements,
  public.bank_reconciliation_lines,public.bank_reconciliation_matches to authenticated;

create schema if not exists private;
revoke all on schema private from public,anon;
grant usage on schema private to authenticated;

create or replace function private.create_bank_reconciliation_statement(
  p_organization_id uuid,p_company_id uuid,p_bank_account_id uuid,p_statement_number text,
  p_period_start date,p_period_end date,p_opening_balance numeric,p_closing_balance numeric
) returns table(statement_id uuid,status text)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_statement uuid;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=p_organization_id
    and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting permission required';
  end if;
  if not exists(select 1 from public.companies c where c.id=p_company_id and c.organization_id=p_organization_id) then
    raise exception using errcode='22023',message='Company does not belong to organization';
  end if;
  if not exists(select 1 from public.accounts a where a.id=p_bank_account_id
    and a.company_id=p_company_id and a.organization_id=p_organization_id
    and a.account_type='asset' and a.is_active and a.is_cash_bank) then
    raise exception using errcode='22023',message='Choose an active cash/bank asset account';
  end if;
  if p_statement_number is null or length(btrim(p_statement_number)) not between 1 and 120
    or p_period_start is null or p_period_end is null or p_period_end<p_period_start
    or p_opening_balance is null or p_closing_balance is null
    or p_opening_balance<>round(p_opening_balance,4) or p_closing_balance<>round(p_closing_balance,4) then
    raise exception using errcode='22023',message='Invalid statement details';
  end if;
  insert into public.bank_reconciliation_statements(organization_id,company_id,bank_account_id,
    statement_number,period_start,period_end,opening_balance,closing_balance,created_by)
  values(p_organization_id,p_company_id,p_bank_account_id,btrim(p_statement_number),
    p_period_start,p_period_end,p_opening_balance,p_closing_balance,v_actor)
  returning id into v_statement;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(p_organization_id,p_company_id,v_actor,'bank_reconciliation.statement_created',
    'bank_reconciliation_statement',v_statement,pg_catalog.jsonb_build_object('statement_number',btrim(p_statement_number)));
  return query select v_statement,'draft'::text;
end;
$function$;
revoke all on function private.create_bank_reconciliation_statement(uuid,uuid,uuid,text,date,date,numeric,numeric) from public,anon,authenticated;
grant execute on function private.create_bank_reconciliation_statement(uuid,uuid,uuid,text,date,date,numeric,numeric) to authenticated;
create or replace function public.create_bank_reconciliation_statement(
  p_organization_id uuid,p_company_id uuid,p_bank_account_id uuid,p_statement_number text,
  p_period_start date,p_period_end date,p_opening_balance numeric,p_closing_balance numeric
) returns table(statement_id uuid,status text)
language sql security invoker set search_path=''
as $function$ select * from private.create_bank_reconciliation_statement($1,$2,$3,$4,$5,$6,$7,$8); $function$;
revoke all on function public.create_bank_reconciliation_statement(uuid,uuid,uuid,text,date,date,numeric,numeric) from public,anon,authenticated;
grant execute on function public.create_bank_reconciliation_statement(uuid,uuid,uuid,text,date,date,numeric,numeric) to authenticated;

create or replace function private.add_bank_reconciliation_line(
  p_company_id uuid,p_statement_id uuid,p_transaction_date date,p_description text,
  p_reference text,p_signed_amount numeric
) returns table(line_id uuid,line_number integer)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_start date; v_end date; v_number integer; v_line uuid;
begin
  select s.organization_id,s.period_start,s.period_end into v_org,v_start,v_end
    from public.bank_reconciliation_statements s where s.id=p_statement_id and s.company_id=p_company_id
    and s.status='draft' for update;
  if v_org is null then raise exception using errcode='22023',message='Draft bank statement not found'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=v_org
    and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting permission required';
  end if;
  if p_transaction_date is null or p_transaction_date not between v_start and v_end
    or p_description is null or length(btrim(p_description)) not between 1 and 500
    or p_reference is not null and length(p_reference)>120
    or p_signed_amount is null or p_signed_amount=0 or p_signed_amount<>round(p_signed_amount,4) then
    raise exception using errcode='22023',message='Invalid bank statement line';
  end if;
  select coalesce(max(l.line_number),0)+1 into v_number from public.bank_reconciliation_lines l
    where l.statement_id=p_statement_id and l.company_id=p_company_id;
  insert into public.bank_reconciliation_lines(organization_id,company_id,statement_id,line_number,
    transaction_date,description,reference,signed_amount)
  values(v_org,p_company_id,p_statement_id,v_number,p_transaction_date,btrim(p_description),nullif(btrim(p_reference),''),p_signed_amount)
  returning id into v_line;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_org,p_company_id,v_actor,'bank_reconciliation.line_added','bank_reconciliation_line',v_line,
    pg_catalog.jsonb_build_object('statement_id',p_statement_id,'signed_amount',p_signed_amount));
  return query select v_line,v_number;
end;
$function$;
revoke all on function private.add_bank_reconciliation_line(uuid,uuid,date,text,text,numeric) from public,anon,authenticated;
grant execute on function private.add_bank_reconciliation_line(uuid,uuid,date,text,text,numeric) to authenticated;
create or replace function public.add_bank_reconciliation_line(
  p_company_id uuid,p_statement_id uuid,p_transaction_date date,p_description text,p_reference text,p_signed_amount numeric
) returns table(line_id uuid,line_number integer)
language sql security invoker set search_path=''
as $function$ select * from private.add_bank_reconciliation_line($1,$2,$3,$4,$5,$6); $function$;
revoke all on function public.add_bank_reconciliation_line(uuid,uuid,date,text,text,numeric) from public,anon,authenticated;
grant execute on function public.add_bank_reconciliation_line(uuid,uuid,date,text,text,numeric) to authenticated;

create or replace function private.match_bank_reconciliation_line(
  p_company_id uuid,p_statement_line_id uuid,p_journal_entry_line_id uuid
) returns table(match_id uuid,status text)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_statement uuid; v_account uuid; v_amount numeric;
  v_ledger_amount numeric; v_entry_status text; v_match uuid;
begin
  select l.organization_id,l.statement_id,s.bank_account_id,l.signed_amount into v_org,v_statement,v_account,v_amount
  from public.bank_reconciliation_lines l join public.bank_reconciliation_statements s
    on s.id=l.statement_id and s.company_id=l.company_id
  join public.accounts a on a.id=s.bank_account_id and a.company_id=s.company_id
    and a.organization_id=s.organization_id
  where l.id=p_statement_line_id and l.company_id=p_company_id and s.status='draft'
    and a.account_type='asset' and a.is_active and a.is_cash_bank
  for update of l,s,a;
  if v_org is null then raise exception using errcode='22023',message='Unmatched draft statement line not found'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=v_org
    and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting permission required';
  end if;
  select (jl.debit-jl.credit),je.status into v_ledger_amount,v_entry_status
  from public.journal_entry_lines jl join public.journal_entries je
    on je.id=jl.journal_entry_id and je.company_id=jl.company_id
  where jl.id=p_journal_entry_line_id and jl.company_id=p_company_id
    and jl.account_id=v_account;
  if not found or v_entry_status<>'posted' then
    raise exception using errcode='22023',message='Match must reference a posted journal line on this bank account';
  end if;
  if v_ledger_amount<>v_amount then
    raise exception using errcode='22023',message='Bank statement amount must exactly equal the signed posted ledger amount';
  end if;
  if exists(select 1 from public.bank_reconciliation_matches m
    where m.company_id=p_company_id and m.voided_at is null and (m.statement_line_id=p_statement_line_id
      or m.journal_entry_line_id=p_journal_entry_line_id)) then
    raise exception using errcode='23505',message='Statement line or journal line is already matched';
  end if;
  insert into public.bank_reconciliation_matches(organization_id,company_id,statement_id,
    statement_line_id,journal_entry_line_id,matched_by)
  values(v_org,p_company_id,v_statement,p_statement_line_id,p_journal_entry_line_id,v_actor)
  returning id into v_match;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_org,p_company_id,v_actor,'bank_reconciliation.line_matched','bank_reconciliation_match',v_match,
    pg_catalog.jsonb_build_object('statement_line_id',p_statement_line_id,'journal_entry_line_id',p_journal_entry_line_id));
  return query select v_match,'matched'::text;
end;
$function$;
revoke all on function private.match_bank_reconciliation_line(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function private.match_bank_reconciliation_line(uuid,uuid,uuid) to authenticated;
create or replace function public.match_bank_reconciliation_line(
  p_company_id uuid,p_statement_line_id uuid,p_journal_entry_line_id uuid
) returns table(match_id uuid,status text)
language sql security invoker set search_path=''
as $function$ select * from private.match_bank_reconciliation_line($1,$2,$3); $function$;
revoke all on function public.match_bank_reconciliation_line(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.match_bank_reconciliation_line(uuid,uuid,uuid) to authenticated;

create or replace function private.finalize_bank_reconciliation_statement(p_company_id uuid,p_statement_id uuid)
returns table(statement_id uuid,status text,matched_line_count integer)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_open numeric; v_close numeric; v_sum numeric; v_count integer; v_matched integer;
begin
  select s.organization_id,s.opening_balance,s.closing_balance into v_org,v_open,v_close
  from public.bank_reconciliation_statements s where s.id=p_statement_id and s.company_id=p_company_id
    and s.status='draft' for update;
  if v_org is null then raise exception using errcode='22023',message='Draft bank statement not found'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=v_org
    and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting permission required';
  end if;
  perform 1 from public.bank_reconciliation_statements s join public.accounts a
    on a.id=s.bank_account_id and a.company_id=s.company_id
  where s.id=p_statement_id and s.company_id=p_company_id and a.account_type='asset'
    and a.is_active and a.is_cash_bank for update of a;
  if not found then raise exception using errcode='22023',message='Bank account must remain an active cash/bank asset'; end if;
  select count(*),count(m.id),coalesce(sum(l.signed_amount),0) into v_count,v_matched,v_sum
  from public.bank_reconciliation_lines l left join public.bank_reconciliation_matches m
    on m.statement_line_id=l.id and m.company_id=l.company_id
  where l.statement_id=p_statement_id and l.company_id=p_company_id;
  if v_count=0 or v_count<>v_matched then
    raise exception using errcode='22023',message='Every statement line must be matched before reconciliation';
  end if;
  if round(v_open+v_sum,4)<>round(v_close,4) then
    raise exception using errcode='22023',message='Opening balance plus statement movements does not equal closing balance';
  end if;
  update public.bank_reconciliation_statements s set status='reconciled',reconciled_by=v_actor,reconciled_at=pg_catalog.now()
    where s.id=p_statement_id and s.company_id=p_company_id and s.status='draft';
  if not found then raise exception using errcode='40001',message='Statement state changed during reconciliation'; end if;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_org,p_company_id,v_actor,'bank_reconciliation.statement_reconciled',
    'bank_reconciliation_statement',p_statement_id,
    pg_catalog.jsonb_build_object('line_count',v_count,'opening_balance',v_open,'movement_total',v_sum,'closing_balance',v_close));
  return query select p_statement_id,'reconciled'::text,v_matched;
end;
$function$;
revoke all on function private.finalize_bank_reconciliation_statement(uuid,uuid) from public,anon,authenticated;
grant execute on function private.finalize_bank_reconciliation_statement(uuid,uuid) to authenticated;
create or replace function public.finalize_bank_reconciliation_statement(p_company_id uuid,p_statement_id uuid)
returns table(statement_id uuid,status text,matched_line_count integer)
language sql security invoker set search_path=''
as $function$ select * from private.finalize_bank_reconciliation_statement($1,$2); $function$;
revoke all on function public.finalize_bank_reconciliation_statement(uuid,uuid) from public,anon,authenticated;
grant execute on function public.finalize_bank_reconciliation_statement(uuid,uuid) to authenticated;

create or replace function private.void_bank_reconciliation_statement(p_company_id uuid,p_statement_id uuid,p_reason text)
returns table(statement_id uuid,status text)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid;
begin
  select s.organization_id into v_org from public.bank_reconciliation_statements s
  where s.id=p_statement_id and s.company_id=p_company_id and s.status='draft' for update;
  if v_org is null then raise exception using errcode='22023',message='Only a draft statement can be voided'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=v_org
    and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting permission required';
  end if;
  if p_reason is null or length(btrim(p_reason)) not between 5 and 500 then
    raise exception using errcode='22023',message='Void reason must contain between 5 and 500 characters';
  end if;
  update public.bank_reconciliation_statements s set status='voided',voided_by=v_actor,
    voided_at=pg_catalog.now(),void_reason=btrim(p_reason)
  where s.id=p_statement_id and s.company_id=p_company_id and s.status='draft';
  update public.bank_reconciliation_matches m set voided_by=v_actor,voided_at=pg_catalog.now()
    where m.statement_id=p_statement_id and m.company_id=p_company_id and m.voided_at is null;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_org,p_company_id,v_actor,'bank_reconciliation.statement_voided',
    'bank_reconciliation_statement',p_statement_id,pg_catalog.jsonb_build_object('reason',btrim(p_reason)));
  return query select p_statement_id,'voided'::text;
end;
$function$;
revoke all on function private.void_bank_reconciliation_statement(uuid,uuid,text) from public,anon,authenticated;
grant execute on function private.void_bank_reconciliation_statement(uuid,uuid,text) to authenticated;
create or replace function public.void_bank_reconciliation_statement(p_company_id uuid,p_statement_id uuid,p_reason text)
returns table(statement_id uuid,status text)
language sql security invoker set search_path=''
as $function$ select * from private.void_bank_reconciliation_statement($1,$2,$3); $function$;
revoke all on function public.void_bank_reconciliation_statement(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.void_bank_reconciliation_statement(uuid,uuid,text) to authenticated;

grant select on public.bank_reconciliation_statements,public.bank_reconciliation_lines,
  public.bank_reconciliation_matches to authenticated;
