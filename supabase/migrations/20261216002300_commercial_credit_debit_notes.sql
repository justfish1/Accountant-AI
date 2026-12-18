-- Credit/debit notes: audited draft-first workflow linked to a posted source invoice.
-- Database CI validates the full migration chain and tenant-security assertions.
-- Notes only affect receivables/payables after their linked journal is posted.
create table public.commercial_credit_debit_notes (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  source_invoice_id uuid not null,
  partner_id uuid not null,
  note_type text not null check (note_type in ('sales_credit_note','sales_debit_note','purchase_credit_note','purchase_debit_note')),
  note_number text not null check (length(btrim(note_number)) between 1 and 80),
  note_date date not null,
  currency char(3) not null check (currency ~ '^[A-Z]{3}$'),
  reason text not null check (length(btrim(reason)) between 5 and 1000),
  notes text,
  total_amount numeric(20,4) not null check (total_amount > 0),
  status text not null default 'draft' check (status in ('draft','approved','journal_draft_created','voided')),
  created_by uuid references auth.users(id) on delete set null,
  approved_by uuid references auth.users(id) on delete set null,
  approved_at timestamptz,
  journal_entry_id uuid,
  voided_by uuid references auth.users(id) on delete set null,
  voided_at timestamptz,
  void_reason text,
  created_at timestamptz not null default now(),
  unique(company_id,id),
  unique(company_id,note_type,note_number),
  unique(journal_entry_id),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,source_invoice_id) references public.commercial_invoices(company_id,id) on delete restrict,
  foreign key (company_id,partner_id) references public.business_partners(company_id,id) on delete restrict,
  foreign key (company_id,journal_entry_id) references public.journal_entries(company_id,id) on delete restrict,
  check (notes is null or length(notes)<=2000),
  check (
    (status='draft' and approved_by is null and approved_at is null and journal_entry_id is null and voided_at is null)
    or (status='approved' and approved_by is not null and approved_at is not null and journal_entry_id is null and voided_at is null)
    or (status='journal_draft_created' and approved_by is not null and approved_at is not null and journal_entry_id is not null and voided_at is null)
    or (status='voided' and approved_by is null and approved_at is null and journal_entry_id is null and voided_by is not null and voided_at is not null and void_reason is not null and length(void_reason) between 5 and 500)
  )
);

create table public.commercial_credit_debit_note_lines (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  note_id uuid not null,
  line_number integer not null check (line_number>0),
  account_id uuid not null,
  description text not null check (length(btrim(description)) between 1 and 500),
  quantity numeric(20,4) not null check (quantity>0),
  unit_price numeric(20,4) not null check (unit_price>=0),
  line_total numeric(20,4) not null check (line_total>0 and line_total=round(quantity*unit_price,4)),
  created_at timestamptz not null default now(),
  unique(note_id,line_number),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,note_id) references public.commercial_credit_debit_notes(company_id,id) on delete restrict,
  foreign key (company_id,account_id) references public.accounts(company_id,id) on delete restrict
);

create index commercial_notes_company_date_idx on public.commercial_credit_debit_notes(company_id,note_date desc);
create index commercial_notes_source_idx on public.commercial_credit_debit_notes(company_id,source_invoice_id,status);
create index commercial_note_lines_note_idx on public.commercial_credit_debit_note_lines(company_id,note_id,line_number);

alter table public.commercial_credit_debit_notes enable row level security;
alter table public.commercial_credit_debit_note_lines enable row level security;
create policy members_read_commercial_notes on public.commercial_credit_debit_notes for select to authenticated
  using (exists(select 1 from public.organization_members m where m.organization_id=commercial_credit_debit_notes.organization_id and m.user_id=(select auth.uid())));
create policy members_read_commercial_note_lines on public.commercial_credit_debit_note_lines for select to authenticated
  using (exists(select 1 from public.organization_members m where m.organization_id=commercial_credit_debit_note_lines.organization_id and m.user_id=(select auth.uid())));
revoke all on public.commercial_credit_debit_notes,public.commercial_credit_debit_note_lines from public,anon,authenticated;
grant select on public.commercial_credit_debit_notes,public.commercial_credit_debit_note_lines to authenticated;
grant all on public.commercial_credit_debit_notes,public.commercial_credit_debit_note_lines to service_role;

create or replace function private.create_commercial_credit_debit_note(
  p_organization_id uuid,p_company_id uuid,p_source_invoice_id uuid,p_note_type text,
  p_note_number text,p_note_date date,p_reason text,p_lines jsonb,p_notes text default null
)
returns table(note_id uuid,status text,total_amount numeric,line_count integer)
language plpgsql security definer set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid(); v_role text; v_invoice public.commercial_invoices%rowtype;
  v_partner public.business_partners%rowtype; v_note_id uuid; v_line jsonb;
  v_account uuid; v_account_type text; v_expected_type text; v_expected_partner text;
  v_qty numeric; v_price numeric; v_total_line numeric; v_total numeric:=0; v_count integer:=0;
  v_receivable uuid; v_payable uuid; v_existing_credit numeric; v_allocated_payments numeric;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select m.role into v_role from public.organization_members m where m.organization_id=p_organization_id and m.user_id=v_actor;
  if v_role is null or v_role not in ('owner','admin','accountant') then
    raise exception using errcode='42501',message='Accounting member access required';
  end if;
  if p_note_type is null or p_note_type not in ('sales_credit_note','sales_debit_note','purchase_credit_note','purchase_debit_note') then
    raise exception using errcode='22023',message='Unsupported credit/debit note type';
  end if;
  v_expected_type:=case when p_note_type like 'sales_%' then 'sales_invoice' else 'purchase_bill' end;
  v_expected_partner:=case when p_note_type like 'sales_%' then 'customer' else 'supplier' end;
  select i.* into v_invoice from public.commercial_invoices i
    where i.id=p_source_invoice_id and i.company_id=p_company_id and i.organization_id=p_organization_id
      and i.document_type=v_expected_type and i.status='journal_draft_created'
    for update;
  if not found then raise exception using errcode='22023',message='A posted source invoice of the matching type is required'; end if;
  if not exists(select 1 from public.journal_entries j where j.id=v_invoice.journal_entry_id
      and j.company_id=p_company_id and j.status='posted') then
    raise exception using errcode='22023',message='Source invoice journal must be posted before a note can be created';
  end if;
  select bp.* into v_partner from public.business_partners bp
    where bp.id=v_invoice.partner_id and bp.company_id=p_company_id and bp.organization_id=p_organization_id
      and bp.is_active for key share;
  if not found or (v_expected_partner='customer' and v_partner.partner_type not in ('customer','both'))
    or (v_expected_partner='supplier' and v_partner.partner_type not in ('supplier','both')) then
    raise exception using errcode='22023',message='Source invoice partner is unavailable or mismatched';
  end if;
  if p_note_number is null or length(btrim(p_note_number)) not between 1 and 80
    or p_note_date is null or p_note_date<v_invoice.document_date
    or p_reason is null or length(btrim(p_reason)) not between 5 and 1000
    or (p_notes is not null and length(p_notes)>2000) then
    raise exception using errcode='22023',message='Invalid note number, date, reason or notes';
  end if;
  if p_lines is null or pg_catalog.jsonb_typeof(p_lines)<>'array'
    or pg_catalog.jsonb_array_length(p_lines)<1 or pg_catalog.jsonb_array_length(p_lines)>200 then
    raise exception using errcode='22023',message='Note must contain between 1 and 200 lines';
  end if;
  for v_line in select value from pg_catalog.jsonb_array_elements(p_lines) loop
    begin
      v_account:=(v_line->>'account_id')::uuid;
      v_qty:=(v_line->>'quantity')::numeric;
      v_price:=(v_line->>'unit_price')::numeric;
      v_total_line:=(v_line->>'line_total')::numeric;
    exception when others then raise exception using errcode='22023',message='Invalid note line data'; end;
    if v_qty is null or v_price is null or v_total_line is null or v_qty<=0 or v_price<0
      or v_qty<>round(v_qty,4) or v_price<>round(v_price,4)
      or v_total_line<>round(v_qty*v_price,4) or v_total_line<=0
      or length(btrim(coalesce(v_line->>'description',''))) not between 1 and 500 then
      raise exception using errcode='22023',message='Invalid note quantity, price, description or line total';
    end if;
    select a.account_type into v_account_type from public.accounts a
      where a.id=v_account and a.company_id=p_company_id and a.organization_id=p_organization_id and a.is_active;
    if not found then raise exception using errcode='22023',message='Note line account is unavailable or inactive'; end if;
    if (p_note_type like 'sales_%' and v_account_type<>'revenue')
      or (p_note_type like 'purchase_%' and v_account_type not in ('expense','asset')) then
      raise exception using errcode='22023',message='Note line account type does not match note type';
    end if;
    v_total:=v_total+v_total_line; v_count:=v_count+1;
  end loop;
  if v_total<=0 or v_total>9999999999999999.9999 then raise exception using errcode='22023',message='Note total is outside supported range'; end if;

  if p_note_type in ('sales_credit_note','purchase_credit_note') then
    select coalesce(sum(n.total_amount),0) into v_existing_credit
      from public.commercial_credit_debit_notes n
      where n.source_invoice_id=p_source_invoice_id and n.company_id=p_company_id
        and n.note_type in ('sales_credit_note','purchase_credit_note')
        and n.status<>'voided';
    select coalesce(sum(a.amount),0) into v_allocated_payments
      from public.commercial_payment_allocations a
      join public.commercial_payments p on p.id=a.payment_id and p.company_id=a.company_id
      where a.invoice_id=p_source_invoice_id and a.company_id=p_company_id and p.status<>'voided';
    if v_existing_credit+v_total+v_allocated_payments>v_invoice.total_amount then
      raise exception using errcode='22023',message='Credit note plus payment allocations cannot exceed the source invoice amount';
    end if;
  end if;
  v_receivable:=v_partner.receivable_account_id; v_payable:=v_partner.payable_account_id;
  if p_note_type like 'sales_%' and (v_receivable is null or not exists(
      select 1 from public.accounts a where a.id=v_receivable and a.company_id=p_company_id and a.account_type='asset' and a.is_active)) then
    raise exception using errcode='22023',message='Customer receivable control account is missing or inactive';
  end if;
  if p_note_type like 'purchase_%' and (v_payable is null or not exists(
      select 1 from public.accounts a where a.id=v_payable and a.company_id=p_company_id and a.account_type='liability' and a.is_active)) then
    raise exception using errcode='22023',message='Supplier payable control account is missing or inactive';
  end if;
  insert into public.commercial_credit_debit_notes(organization_id,company_id,source_invoice_id,partner_id,
    note_type,note_number,note_date,currency,reason,notes,total_amount,created_by)
  values(p_organization_id,p_company_id,p_source_invoice_id,v_invoice.partner_id,p_note_type,
    btrim(p_note_number),p_note_date,v_invoice.currency,btrim(p_reason),nullif(btrim(p_notes),''),v_total,v_actor)
  returning id into v_note_id;
  v_count:=0;
  for v_line in select value from pg_catalog.jsonb_array_elements(p_lines) loop
    v_count:=v_count+1;
    insert into public.commercial_credit_debit_note_lines(organization_id,company_id,note_id,line_number,account_id,
      description,quantity,unit_price,line_total)
    values(p_organization_id,p_company_id,v_note_id,v_count,(v_line->>'account_id')::uuid,
      btrim(v_line->>'description'),(v_line->>'quantity')::numeric,(v_line->>'unit_price')::numeric,(v_line->>'line_total')::numeric);
  end loop;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(p_organization_id,p_company_id,v_actor,'commercial_note.draft_created','commercial_credit_debit_note',v_note_id,
    pg_catalog.jsonb_build_object('source_invoice_id',p_source_invoice_id,'note_type',p_note_type,
      'note_number',btrim(p_note_number),'total_amount',v_total,'line_count',v_count));
  return query select v_note_id,'draft'::text,v_total,v_count;
end;
$function$;
revoke all on function private.create_commercial_credit_debit_note(uuid,uuid,uuid,text,text,date,text,jsonb,text) from public,anon,authenticated;
grant execute on function private.create_commercial_credit_debit_note(uuid,uuid,uuid,text,text,date,text,jsonb,text) to authenticated;
create or replace function public.create_commercial_credit_debit_note(
  p_organization_id uuid,p_company_id uuid,p_source_invoice_id uuid,p_note_type text,
  p_note_number text,p_note_date date,p_reason text,p_lines jsonb,p_notes text default null
) returns table(note_id uuid,status text,total_amount numeric,line_count integer)
language sql security invoker set search_path=''
as $function$ select * from private.create_commercial_credit_debit_note(
  p_organization_id,p_company_id,p_source_invoice_id,p_note_type,p_note_number,p_note_date,p_reason,p_lines,p_notes
); $function$;
revoke all on function public.create_commercial_credit_debit_note(uuid,uuid,uuid,text,text,date,text,jsonb,text) from public,anon,authenticated;
grant execute on function public.create_commercial_credit_debit_note(uuid,uuid,uuid,text,text,date,text,jsonb,text) to authenticated;

create or replace function private.approve_commercial_credit_debit_note(p_company_id uuid,p_note_id uuid)
returns table(note_id uuid,status text,approved_by uuid,approved_at timestamptz)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_creator uuid;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select n.organization_id,n.created_by into v_org,v_creator from public.commercial_credit_debit_notes n
    where n.id=p_note_id and n.company_id=p_company_id for update;
  if v_org is null then raise exception using errcode='P0002',message='Commercial note not found'; end if;
  if v_creator=v_actor then raise exception using errcode='42501',message='Note creator cannot approve their own note'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=v_org and m.user_id=v_actor
    and m.role in ('owner','admin','approver')) then
    raise exception using errcode='42501',message='Note approval permission required';
  end if;
  update public.commercial_credit_debit_notes n set status='approved',approved_by=v_actor,approved_at=pg_catalog.now()
    where n.id=p_note_id and n.company_id=p_company_id and n.status='draft';
  if not found then raise exception using errcode='22023',message='Only draft notes can be approved'; end if;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id)
  values(v_org,p_company_id,v_actor,'commercial_note.approved','commercial_credit_debit_note',p_note_id);
  return query select n.id,n.status,n.approved_by,n.approved_at from public.commercial_credit_debit_notes n where n.id=p_note_id;
end;
$function$;
revoke all on function private.approve_commercial_credit_debit_note(uuid,uuid) from public,anon,authenticated;
grant execute on function private.approve_commercial_credit_debit_note(uuid,uuid) to authenticated;
create or replace function public.approve_commercial_credit_debit_note(p_company_id uuid,p_note_id uuid)
returns table(note_id uuid,status text,approved_by uuid,approved_at timestamptz)
language sql security invoker set search_path=''
as $function$ select * from private.approve_commercial_credit_debit_note(p_company_id,p_note_id); $function$;
revoke all on function public.approve_commercial_credit_debit_note(uuid,uuid) from public,anon,authenticated;
grant execute on function public.approve_commercial_credit_debit_note(uuid,uuid) to authenticated;

create or replace function private.void_commercial_credit_debit_note_draft(p_company_id uuid,p_note_id uuid,p_reason text)
returns table(note_id uuid,status text)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select n.organization_id into v_org from public.commercial_credit_debit_notes n
    where n.id=p_note_id and n.company_id=p_company_id for update;
  if v_org is null then raise exception using errcode='P0002',message='Commercial note not found'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=v_org and m.user_id=v_actor
    and m.role in ('owner','admin','accountant')) then raise exception using errcode='42501',message='Accounting permission required'; end if;
  if p_reason is null or length(btrim(p_reason)) not between 5 and 500 then
    raise exception using errcode='22023',message='Void reason must contain between 5 and 500 characters';
  end if;
  update public.commercial_credit_debit_notes n set status='voided',voided_by=v_actor,voided_at=pg_catalog.now(),
    void_reason=btrim(p_reason) where n.id=p_note_id and n.company_id=p_company_id and n.status='draft' and n.journal_entry_id is null;
  if not found then raise exception using errcode='22023',message='Only unapproved draft notes can be voided'; end if;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_org,p_company_id,v_actor,'commercial_note.voided','commercial_credit_debit_note',p_note_id,
    pg_catalog.jsonb_build_object('reason',btrim(p_reason)));
  return query select n.id,n.status from public.commercial_credit_debit_notes n where n.id=p_note_id;
end;
$function$;
revoke all on function private.void_commercial_credit_debit_note_draft(uuid,uuid,text) from public,anon,authenticated;
grant execute on function private.void_commercial_credit_debit_note_draft(uuid,uuid,text) to authenticated;
create or replace function public.void_commercial_credit_debit_note_draft(p_company_id uuid,p_note_id uuid,p_reason text)
returns table(note_id uuid,status text)
language sql security invoker set search_path=''
as $function$ select * from private.void_commercial_credit_debit_note_draft(p_company_id,p_note_id,p_reason); $function$;
revoke all on function public.void_commercial_credit_debit_note_draft(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.void_commercial_credit_debit_note_draft(uuid,uuid,text) to authenticated;

create or replace function private.create_commercial_credit_debit_note_journal_draft(p_company_id uuid,p_note_id uuid)
returns table(note_id uuid,journal_entry_id uuid,status text)
language plpgsql security definer set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid(); v_org uuid; v_source uuid; v_type text; v_date date; v_number text;
  v_total numeric; v_partner uuid; v_receivable uuid; v_payable uuid; v_period uuid;
  v_journal uuid; v_lines jsonb; v_role text;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select n.organization_id,n.source_invoice_id,n.note_type,n.note_date,n.note_number,n.total_amount,n.partner_id,
    bp.receivable_account_id,bp.payable_account_id
  into v_org,v_source,v_type,v_date,v_number,v_total,v_partner,v_receivable,v_payable
  from public.commercial_credit_debit_notes n join public.business_partners bp
    on bp.id=n.partner_id and bp.company_id=n.company_id
  where n.id=p_note_id and n.company_id=p_company_id and n.status='approved' and n.journal_entry_id is null
    and bp.is_active for update of n,bp;
  if v_org is null then raise exception using errcode='22023',message='Approved note without journal draft was not found'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=v_org and m.user_id=v_actor
    and m.role in ('owner','admin','accountant')) then raise exception using errcode='42501',message='Accounting access required'; end if;
  select ap.id into v_period from public.accounting_periods ap where ap.company_id=p_company_id
    and ap.organization_id=v_org and ap.status='open' and v_date between ap.starts_on and ap.ends_on
    order by ap.starts_on desc limit 1;
  if v_period is null then raise exception using errcode='22023',message='Note date is not inside an open accounting period'; end if;
  if v_type='sales_credit_note' then
    select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('account_id',l.account_id,'description',l.description,'debit',l.line_total,'credit',0) order by l.line_number)
      || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('account_id',v_receivable,'description','Receivable credit - '||v_number,'debit',0,'credit',v_total))
      into v_lines from public.commercial_credit_debit_note_lines l where l.note_id=p_note_id and l.company_id=p_company_id;
  elsif v_type='sales_debit_note' then
    select pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('account_id',v_receivable,'description','Receivable debit - '||v_number,'debit',v_total,'credit',0))
      || coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('account_id',l.account_id,'description',l.description,'debit',0,'credit',l.line_total) order by l.line_number),'[]'::jsonb)
      into v_lines from public.commercial_credit_debit_note_lines l where l.note_id=p_note_id and l.company_id=p_company_id;
  elsif v_type='purchase_credit_note' then
    select pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('account_id',v_payable,'description','Payable debit - '||v_number,'debit',v_total,'credit',0))
      || coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('account_id',l.account_id,'description',l.description,'debit',0,'credit',l.line_total) order by l.line_number),'[]'::jsonb)
      into v_lines from public.commercial_credit_debit_note_lines l where l.note_id=p_note_id and l.company_id=p_company_id;
  else
    select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('account_id',l.account_id,'description',l.description,'debit',l.line_total,'credit',0) order by l.line_number)
      || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('account_id',v_payable,'description','Payable credit - '||v_number,'debit',0,'credit',v_total))
      into v_lines from public.commercial_credit_debit_note_lines l where l.note_id=p_note_id and l.company_id=p_company_id;
  end if;
  select d.entry_id into v_journal from public.create_journal_draft(v_org,p_company_id,v_period,v_date,'Commercial note '||v_number,v_lines) d;
  if v_journal is null then raise exception using errcode='22023',message='Note journal draft creation could not be confirmed'; end if;
  update public.commercial_credit_debit_notes n set status='journal_draft_created',journal_entry_id=v_journal
    where n.id=p_note_id and n.company_id=p_company_id and n.status='approved' and n.journal_entry_id is null;
  if not found then raise exception using errcode='40001',message='Note state changed during journal creation'; end if;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_org,p_company_id,v_actor,'commercial_note.journal_draft_created','commercial_credit_debit_note',p_note_id,
    pg_catalog.jsonb_build_object('source_invoice_id',v_source,'journal_entry_id',v_journal));
  return query select p_note_id,v_journal,'journal_draft_created'::text;
end;
$function$;
revoke all on function private.create_commercial_credit_debit_note_journal_draft(uuid,uuid) from public,anon,authenticated;
grant execute on function private.create_commercial_credit_debit_note_journal_draft(uuid,uuid) to authenticated;
create or replace function public.create_commercial_credit_debit_note_journal_draft(p_company_id uuid,p_note_id uuid)
returns table(note_id uuid,journal_entry_id uuid,status text)
language sql security invoker set search_path=''
as $function$ select * from private.create_commercial_credit_debit_note_journal_draft(p_company_id,p_note_id); $function$;
revoke all on function public.create_commercial_credit_debit_note_journal_draft(uuid,uuid) from public,anon,authenticated;
grant execute on function public.create_commercial_credit_debit_note_journal_draft(uuid,uuid) to authenticated;

-- Preserve the invoice balance contract while applying only posted note journals.
create or replace view public.commercial_invoice_balances
with (security_invoker=true) as
select i.organization_id,i.company_id,i.id as invoice_id,i.partner_id,i.document_type,
  i.document_number,i.document_date,i.due_date,i.currency,i.total_amount,
  coalesce(sum(case when p.status='journal_draft_created' and je.status='posted' then a.amount else 0 end),0)::numeric(20,4) as settled_amount,
  (i.total_amount
    -coalesce(sum(case when p.status='journal_draft_created' and je.status='posted' then a.amount else 0 end),0)
    -coalesce(max(na.note_effect),0))::numeric(20,4) as outstanding_amount,
  coalesce(sum(case when p.id is not null and p.status<>'voided'
    and not (p.status='journal_draft_created' and je.status='posted') then a.amount else 0 end),0)::numeric(20,4) as reserved_amount,
  greatest((i.total_amount
    -coalesce(sum(case when p.status='journal_draft_created' and je.status='posted' then a.amount else 0 end),0)
    -coalesce(max(na.note_effect),0)
    -coalesce(sum(case when p.id is not null and p.status<>'voided'
      and not (p.status='journal_draft_created' and je.status='posted') then a.amount else 0 end),0)),0)::numeric(20,4) as available_to_allocate,
  greatest(current_date-coalesce(i.due_date,i.document_date),0) as days_past_due
from public.commercial_invoices i
left join public.commercial_payment_allocations a on a.invoice_id=i.id and a.company_id=i.company_id
left join public.commercial_payments p on p.id=a.payment_id and p.company_id=a.company_id
left join public.journal_entries je on je.id=p.journal_entry_id and je.company_id=p.company_id
left join lateral (
  select coalesce(sum(case when n.note_type in ('sales_credit_note','purchase_credit_note')
      then n.total_amount else -n.total_amount end),0) as note_effect
  from public.commercial_credit_debit_notes n
  join public.journal_entries nje on nje.id=n.journal_entry_id and nje.company_id=n.company_id and nje.status='posted'
  where n.source_invoice_id=i.id and n.company_id=i.company_id and n.status='journal_draft_created'
) na on true
where i.status='journal_draft_created'
group by i.organization_id,i.company_id,i.id,i.partner_id,i.document_type,
  i.document_number,i.document_date,i.due_date,i.currency,i.total_amount;
grant select on public.commercial_invoice_balances to authenticated;
