-- Accounts receivable/payable settlements: receipts, supplier payments and allocations.
alter table public.accounts add column if not exists is_cash_bank boolean not null default false;
-- Payments are draft-first, independently approved, and only create a journal draft.
-- Unapplied amounts are retained as unapplied; journal creation is blocked until fully allocated.
create table public.commercial_payments (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  partner_id uuid not null,
  payment_type text not null check (payment_type in ('customer_receipt','supplier_payment')),
  payment_number text not null check (length(btrim(payment_number)) between 1 and 80),
  payment_date date not null,
  currency char(3) not null check (currency ~ '^[A-Z]{3}$'),
  amount numeric(20,4) not null check (amount > 0),
  cash_account_id uuid not null,
  reference text,
  notes text,
  status text not null default 'draft'
    check (status in ('draft','approved','journal_draft_created','voided')),
  created_by uuid references auth.users(id) on delete set null,
  approved_by uuid references auth.users(id) on delete set null,
  approved_at timestamptz,
  journal_entry_id uuid,
  voided_by uuid references auth.users(id) on delete set null,
  voided_at timestamptz,
  void_reason text,
  created_at timestamptz not null default now(),
  unique(company_id,id),
  unique(company_id,payment_type,payment_number),
  unique(journal_entry_id),
  foreign key (organization_id,company_id)
    references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,partner_id)
    references public.business_partners(company_id,id) on delete restrict,
  foreign key (company_id,cash_account_id)
    references public.accounts(company_id,id) on delete restrict,
  foreign key (company_id,journal_entry_id)
    references public.journal_entries(company_id,id) on delete restrict,
  check (reference is null or length(reference)<=120),
  check (notes is null or length(notes)<=2000),
  check (
    (status='draft' and approved_by is null and approved_at is null and journal_entry_id is null and voided_at is null)
    or (status='approved' and approved_by is not null and approved_at is not null and journal_entry_id is null and voided_at is null)
    or (status='journal_draft_created' and approved_by is not null and approved_at is not null and journal_entry_id is not null and voided_at is null)
    or (status='voided' and approved_by is null and approved_at is null and journal_entry_id is null and voided_by is not null and voided_at is not null and void_reason is not null and length(void_reason) between 5 and 500)
  )
);

create table public.commercial_payment_allocations (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  payment_id uuid not null,
  invoice_id uuid not null,
  amount numeric(20,4) not null check (amount>0),
  created_at timestamptz not null default now(),
  unique(payment_id,invoice_id),
  foreign key (organization_id,company_id)
    references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,payment_id)
    references public.commercial_payments(company_id,id) on delete restrict,
  foreign key (company_id,invoice_id)
    references public.commercial_invoices(company_id,id) on delete restrict
);

create index commercial_payments_company_date_idx
  on public.commercial_payments(company_id,payment_date desc);
create index commercial_payments_org_status_idx
  on public.commercial_payments(organization_id,status,payment_type);
create index commercial_payment_allocations_invoice_idx
  on public.commercial_payment_allocations(company_id,invoice_id);
create index commercial_payment_allocations_payment_idx
  on public.commercial_payment_allocations(company_id,payment_id);

alter table public.commercial_payments enable row level security;
alter table public.commercial_payment_allocations enable row level security;
create policy members_read_commercial_payments on public.commercial_payments
  for select to authenticated using (exists (
    select 1 from public.organization_members m
    where m.organization_id=commercial_payments.organization_id and m.user_id=(select auth.uid())
  ));
create policy members_read_commercial_payment_allocations on public.commercial_payment_allocations
  for select to authenticated using (exists (
    select 1 from public.organization_members m
    where m.organization_id=commercial_payment_allocations.organization_id and m.user_id=(select auth.uid())
  ));
revoke all on public.commercial_payments,public.commercial_payment_allocations from public,anon,authenticated;
grant select on public.commercial_payments,public.commercial_payment_allocations to authenticated;
grant all on public.commercial_payments,public.commercial_payment_allocations to service_role;

create or replace function private.create_commercial_payment(
  p_organization_id uuid,p_company_id uuid,p_partner_id uuid,p_payment_type text,
  p_payment_number text,p_payment_date date,p_currency text,p_amount numeric,
  p_cash_account_id uuid,p_allocations jsonb,p_reference text default null,p_notes text default null
)
returns table(payment_id uuid,status text,amount numeric,allocated_amount numeric,unapplied_amount numeric)
language plpgsql security definer set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid(); v_role text; v_partner public.business_partners%rowtype;
  v_payment_id uuid; v_currency text:=pg_catalog.upper(pg_catalog.btrim(p_currency));
  v_number text:=pg_catalog.btrim(p_payment_number); v_total numeric:=0;
  v_item jsonb; v_invoice_id uuid; v_alloc numeric; v_outstanding numeric;
  v_expected_type text; v_cash_type text; v_is_cash_bank boolean; v_count integer:=0;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select m.role into v_role from public.organization_members m
    where m.organization_id=p_organization_id and m.user_id=v_actor;
  if v_role is null or v_role not in ('owner','admin','accountant') then
    raise exception using errcode='42501',message='Accounting member access required';
  end if;
  if p_payment_type is null or p_payment_type not in ('customer_receipt','supplier_payment') then
    raise exception using errcode='22023',message='Unsupported payment type';
  end if;
  v_expected_type:=case when p_payment_type='customer_receipt' then 'sales_invoice' else 'purchase_bill' end;
  select bp.* into v_partner from public.business_partners bp
    where bp.id=p_partner_id and bp.company_id=p_company_id
      and bp.organization_id=p_organization_id and bp.is_active for key share;
  if not found or (p_payment_type='customer_receipt' and v_partner.partner_type not in ('customer','both'))
    or (p_payment_type='supplier_payment' and v_partner.partner_type not in ('supplier','both')) then
    raise exception using errcode='22023',message='Active partner type does not match payment';
  end if;
  if v_number is null or length(v_number) not between 1 and 80
    or p_payment_date is null or p_amount is null or p_amount<=0
    or p_amount<>round(p_amount,4) or v_currency is null or v_currency<>v_partner.currency then
    raise exception using errcode='22023',message='Invalid payment number, date, amount or currency';
  end if;
  select a.account_type,a.is_cash_bank into v_cash_type,v_is_cash_bank from public.accounts a
    where a.id=p_cash_account_id and a.company_id=p_company_id
      and a.organization_id=p_organization_id and a.is_active;
  if not found or v_cash_type<>'asset' or v_is_cash_bank is distinct from true then
    raise exception using errcode='22023',message='Select an active account explicitly configured as cash or bank';
  end if;
  if p_allocations is null or pg_catalog.jsonb_typeof(p_allocations)<>'array'
    or pg_catalog.jsonb_array_length(p_allocations)<1 or pg_catalog.jsonb_array_length(p_allocations)>100 then
    raise exception using errcode='22023',message='Payment must contain between 1 and 100 invoice allocations';
  end if;

  -- Lock all target invoices in deterministic order to prevent concurrent over-allocation.
  for v_invoice_id in
    select distinct (value->>'invoice_id')::uuid
    from pg_catalog.jsonb_array_elements(p_allocations)
    order by 1
  loop
    perform 1 from public.commercial_invoices i
      where i.id=v_invoice_id and i.company_id=p_company_id
        and i.organization_id=p_organization_id for update;
    if not found then raise exception using errcode='22023',message='Allocated invoice is unavailable'; end if;
  end loop;

  for v_item in select value from pg_catalog.jsonb_array_elements(p_allocations)
  loop
    begin
      v_invoice_id:=(v_item->>'invoice_id')::uuid;
      v_alloc:=(v_item->>'amount')::numeric;
    exception when others then
      raise exception using errcode='22023',message='Invalid allocation data';
    end;
    if v_alloc is null or v_alloc<=0 or v_alloc<>round(v_alloc,4) then
      raise exception using errcode='22023',message='Allocation amount must be positive with at most 4 decimals';
    end if;
    if (select count(*) from pg_catalog.jsonb_array_elements(p_allocations) x
      where x.value->>'invoice_id'=v_invoice_id::text)>1 then
      raise exception using errcode='22023',message='Duplicate invoice allocation is not allowed';
    end if;
    if not exists(select 1 from public.commercial_invoices i
      join public.journal_entries je on je.id=i.journal_entry_id and je.company_id=i.company_id
      where i.id=v_invoice_id and i.company_id=p_company_id and i.organization_id=p_organization_id
        and i.partner_id=p_partner_id and i.document_type=v_expected_type
        and i.currency=v_currency and i.status='journal_draft_created' and je.status='posted') then
      raise exception using errcode='22023',message='Only posted invoices for this partner and currency can be settled';
    end if;
    select i.total_amount-coalesce(sum(case when p.id is not null then a.amount else 0 end),0) into v_outstanding
      from public.commercial_invoices i
      left join public.commercial_payment_allocations a
        on a.invoice_id=i.id and a.company_id=i.company_id
      left join public.commercial_payments p
        on p.id=a.payment_id and p.company_id=a.company_id and p.status<>'voided'
      where i.id=v_invoice_id and i.company_id=p_company_id
      group by i.total_amount;
    if v_alloc>v_outstanding then
      raise exception using errcode='22023',message='Allocation exceeds the remaining invoice balance';
    end if;
    v_total:=v_total+v_alloc; v_count:=v_count+1;
  end loop;
  if v_total>p_amount then
    raise exception using errcode='22023',message='Allocated amount cannot exceed payment amount';
  end if;

  insert into public.commercial_payments(
    organization_id,company_id,partner_id,payment_type,payment_number,payment_date,
    currency,amount,cash_account_id,reference,notes,created_by
  ) values (
    p_organization_id,p_company_id,p_partner_id,p_payment_type,v_number,p_payment_date,
    v_currency,p_amount,p_cash_account_id,nullif(pg_catalog.btrim(p_reference),''),
    nullif(pg_catalog.btrim(p_notes),''),v_actor
  ) returning id into v_payment_id;
  for v_item in select value from pg_catalog.jsonb_array_elements(p_allocations)
  loop
    insert into public.commercial_payment_allocations(
      organization_id,company_id,payment_id,invoice_id,amount
    ) values (
      p_organization_id,p_company_id,v_payment_id,(v_item->>'invoice_id')::uuid,
      (v_item->>'amount')::numeric
    );
  end loop;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(p_organization_id,p_company_id,v_actor,'commercial_payment.draft_created',
    'commercial_payment',v_payment_id,pg_catalog.jsonb_build_object(
      'payment_type',p_payment_type,'payment_number',v_number,'amount',p_amount,
      'allocated_amount',v_total,'unapplied_amount',p_amount-v_total,'currency',v_currency));
  return query select v_payment_id,'draft'::text,p_amount,v_total,p_amount-v_total;
end;
$function$;

create or replace function private.approve_commercial_payment(p_company_id uuid,p_payment_id uuid)
returns table(payment_id uuid,status text,approved_by uuid,approved_at timestamptz)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_creator uuid; v_amount numeric; v_allocated numeric;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select p.organization_id,p.created_by,p.amount into v_org,v_creator,v_amount
    from public.commercial_payments p where p.id=p_payment_id and p.company_id=p_company_id for update;
  if v_org is null then raise exception using errcode='P0002',message='Payment not found'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=v_org
    and m.user_id=v_actor and m.role in ('owner','admin','approver')) then
    raise exception using errcode='42501',message='Payment approval permission required';
  end if;
  if v_creator=v_actor then raise exception using errcode='42501',message='Payment creator cannot approve their own payment'; end if;
  select coalesce(sum(a.amount),0) into v_allocated
    from public.commercial_payment_allocations a where a.payment_id=p_payment_id and a.company_id=p_company_id;
  if v_allocated<>v_amount then
    raise exception using errcode='22023',message='Payment must be fully allocated before approval';
  end if;
  update public.commercial_payments p set status='approved',approved_by=v_actor,approved_at=pg_catalog.now()
    where p.id=p_payment_id and p.company_id=p_company_id and p.status='draft';
  if not found then raise exception using errcode='22023',message='Only draft payments can be approved'; end if;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id)
    values(v_org,p_company_id,v_actor,'commercial_payment.approved','commercial_payment',p_payment_id);
  return query select p.id,p.status,p.approved_by,p.approved_at from public.commercial_payments p where p.id=p_payment_id;
end;
$function$;

create or replace function private.void_commercial_payment_draft(
  p_company_id uuid,p_payment_id uuid,p_reason text
)
returns table(payment_id uuid,status text)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select p.organization_id into v_org from public.commercial_payments p
    where p.id=p_payment_id and p.company_id=p_company_id for update;
  if v_org is null then raise exception using errcode='P0002',message='Payment not found'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=v_org
    and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting permission required';
  end if;
  if p_reason is null or length(pg_catalog.btrim(p_reason)) not between 5 and 500 then
    raise exception using errcode='22023',message='Void reason must contain between 5 and 500 characters';
  end if;
  update public.commercial_payments p set status='voided',voided_by=v_actor,
    voided_at=pg_catalog.now(),void_reason=pg_catalog.btrim(p_reason)
    where p.id=p_payment_id and p.company_id=p_company_id and p.status='draft'
      and p.journal_entry_id is null;
  if not found then raise exception using errcode='22023',message='Only unapproved draft payments can be voided'; end if;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
    values(v_org,p_company_id,v_actor,'commercial_payment.voided','commercial_payment',p_payment_id,
      pg_catalog.jsonb_build_object('reason',pg_catalog.btrim(p_reason)));
  return query select p.id,p.status from public.commercial_payments p where p.id=p_payment_id;
end;
$function$;

create or replace function private.create_commercial_payment_journal_draft(p_company_id uuid,p_payment_id uuid)
returns table(payment_id uuid,journal_entry_id uuid,status text)
language plpgsql security definer set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid(); v_org uuid; v_partner uuid; v_type text; v_date date;
  v_number text; v_amount numeric; v_currency text; v_cash_account uuid;
  v_receivable uuid; v_payable uuid; v_period uuid; v_journal uuid; v_role text;
  v_allocated numeric; v_lines jsonb; v_account uuid;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select p.organization_id,p.partner_id,p.payment_type,p.payment_date,p.payment_number,
    p.amount,p.currency,p.cash_account_id,bp.receivable_account_id,bp.payable_account_id
    into v_org,v_partner,v_type,v_date,v_number,v_amount,v_currency,v_cash_account,v_receivable,v_payable
    from public.commercial_payments p
    join public.business_partners bp on bp.id=p.partner_id and bp.company_id=p.company_id
    where p.id=p_payment_id and p.company_id=p_company_id and p.status='approved'
      and p.journal_entry_id is null and bp.is_active for update of p,bp;
  if v_org is null then raise exception using errcode='22023',message='Approved payment without a journal draft was not found'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=v_org
    and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting access required to create payment journal draft';
  end if;
  select coalesce(sum(a.amount),0) into v_allocated
    from public.commercial_payment_allocations a where a.payment_id=p_payment_id and a.company_id=p_company_id;
  if v_allocated<>v_amount then
    raise exception using errcode='22023',message='Allocate the full payment amount before journal generation';
  end if;
  select a.id into v_account from public.accounts a
    where a.id=v_cash_account and a.company_id=p_company_id and a.organization_id=v_org
      and a.account_type='asset' and a.is_active;
  if v_account is null then raise exception using errcode='22023',message='Cash/bank account is missing or inactive'; end if;
  if v_type='customer_receipt' then
    if v_receivable is null or not exists(select 1 from public.accounts a where a.id=v_receivable
      and a.company_id=p_company_id and a.organization_id=v_org and a.account_type='asset' and a.is_active) then
      raise exception using errcode='22023',message='Customer receivable control account is missing or inactive';
    end if;
    select pg_catalog.jsonb_build_array(
      pg_catalog.jsonb_build_object('account_id',v_cash_account,'description','Customer receipt - '||v_number,'debit',v_amount,'credit',0),
      pg_catalog.jsonb_build_object('account_id',v_receivable,'description','Receivables settled - '||v_number,'debit',0,'credit',v_amount)
    ) into v_lines;
  else
    if v_payable is null or not exists(select 1 from public.accounts a where a.id=v_payable
      and a.company_id=p_company_id and a.organization_id=v_org and a.account_type='liability' and a.is_active) then
      raise exception using errcode='22023',message='Supplier payable control account is missing or inactive';
    end if;
    select pg_catalog.jsonb_build_array(
      pg_catalog.jsonb_build_object('account_id',v_payable,'description','Payables settled - '||v_number,'debit',v_amount,'credit',0),
      pg_catalog.jsonb_build_object('account_id',v_cash_account,'description','Supplier payment - '||v_number,'debit',0,'credit',v_amount)
    ) into v_lines;
  end if;
  select ap.id into v_period from public.accounting_periods ap
    where ap.company_id=p_company_id and ap.organization_id=v_org and ap.status='open'
      and v_date between ap.starts_on and ap.ends_on order by ap.starts_on desc limit 1;
  if v_period is null then raise exception using errcode='22023',message='Payment date is not inside an open accounting period'; end if;
  select d.entry_id into v_journal from public.create_journal_draft(
    v_org,p_company_id,v_period,v_date,
    case when v_type='customer_receipt' then 'Customer receipt ' else 'Supplier payment ' end||v_number,
    v_lines
  ) d;
  if v_journal is null then raise exception using errcode='22023',message='Payment journal draft creation could not be confirmed'; end if;
  update public.commercial_payments p set status='journal_draft_created',journal_entry_id=v_journal
    where p.id=p_payment_id and p.company_id=p_company_id and p.status='approved' and p.journal_entry_id is null;
  if not found then raise exception using errcode='40001',message='Payment state changed during journal creation'; end if;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
    values(v_org,p_company_id,v_actor,'commercial_payment.journal_draft_created',
      'commercial_payment',p_payment_id,pg_catalog.jsonb_build_object('journal_entry_id',v_journal,'allocated_amount',v_allocated));
  return query select p_payment_id,v_journal,'journal_draft_created'::text;
end;
$function$;

revoke all on function private.create_commercial_payment(uuid,uuid,uuid,text,text,date,text,numeric,uuid,jsonb,text,text) from public,anon,authenticated;
revoke all on function private.approve_commercial_payment(uuid,uuid) from public,anon,authenticated;
revoke all on function private.void_commercial_payment_draft(uuid,uuid,text) from public,anon,authenticated;
revoke all on function private.create_commercial_payment_journal_draft(uuid,uuid) from public,anon,authenticated;
grant execute on function private.create_commercial_payment(uuid,uuid,uuid,text,text,date,text,numeric,uuid,jsonb,text,text) to authenticated;
grant execute on function private.approve_commercial_payment(uuid,uuid) to authenticated;
grant execute on function private.void_commercial_payment_draft(uuid,uuid,text) to authenticated;
grant execute on function private.create_commercial_payment_journal_draft(uuid,uuid) to authenticated;

create or replace function public.create_commercial_payment(
  p_organization_id uuid,p_company_id uuid,p_partner_id uuid,p_payment_type text,
  p_payment_number text,p_payment_date date,p_currency text,p_amount numeric,
  p_cash_account_id uuid,p_allocations jsonb,p_reference text default null,p_notes text default null
)
returns table(payment_id uuid,status text,amount numeric,allocated_amount numeric,unapplied_amount numeric)
language sql security invoker set search_path=''
as $function$ select * from private.create_commercial_payment(
  p_organization_id,p_company_id,p_partner_id,p_payment_type,p_payment_number,
  p_payment_date,p_currency,p_amount,p_cash_account_id,p_allocations,p_reference,p_notes
); $function$;
create or replace function public.approve_commercial_payment(p_company_id uuid,p_payment_id uuid)
returns table(payment_id uuid,status text,approved_by uuid,approved_at timestamptz)
language sql security invoker set search_path=''
as $function$ select * from private.approve_commercial_payment(p_company_id,p_payment_id); $function$;
create or replace function public.void_commercial_payment_draft(p_company_id uuid,p_payment_id uuid,p_reason text)
returns table(payment_id uuid,status text)
language sql security invoker set search_path=''
as $function$ select * from private.void_commercial_payment_draft(p_company_id,p_payment_id,p_reason); $function$;
create or replace function public.create_commercial_payment_journal_draft(p_company_id uuid,p_payment_id uuid)
returns table(payment_id uuid,journal_entry_id uuid,status text)
language sql security invoker set search_path=''
as $function$ select * from private.create_commercial_payment_journal_draft(p_company_id,p_payment_id); $function$;

revoke all on function public.create_commercial_payment(uuid,uuid,uuid,text,text,date,text,numeric,uuid,jsonb,text,text) from public,anon,authenticated;
revoke all on function public.approve_commercial_payment(uuid,uuid) from public,anon,authenticated;
revoke all on function public.void_commercial_payment_draft(uuid,uuid,text) from public,anon,authenticated;
revoke all on function public.create_commercial_payment_journal_draft(uuid,uuid) from public,anon,authenticated;
grant execute on function public.create_commercial_payment(uuid,uuid,uuid,text,text,date,text,numeric,uuid,jsonb,text,text) to authenticated;
grant execute on function public.approve_commercial_payment(uuid,uuid) to authenticated;
grant execute on function public.void_commercial_payment_draft(uuid,uuid,text) to authenticated;
grant execute on function public.create_commercial_payment_journal_draft(uuid,uuid) to authenticated;

create or replace view public.commercial_invoice_balances
with (security_invoker=true) as
select i.organization_id,i.company_id,i.id as invoice_id,i.partner_id,i.document_type,
  i.document_number,i.document_date,i.due_date,i.currency,i.total_amount,
  coalesce(sum(case when p.status='journal_draft_created' and je.status='posted' then a.amount else 0 end),0)::numeric(20,4) as settled_amount,
  (i.total_amount-coalesce(sum(case when p.status='journal_draft_created' and je.status='posted' then a.amount else 0 end),0))::numeric(20,4) as outstanding_amount,
  coalesce(sum(case when p.id is not null and p.status<>'voided'
    and not (p.status='journal_draft_created' and je.status='posted') then a.amount else 0 end),0)::numeric(20,4) as reserved_amount,
  greatest((i.total_amount
    -coalesce(sum(case when p.status='journal_draft_created' and je.status='posted' then a.amount else 0 end),0)
    -coalesce(sum(case when p.id is not null and p.status<>'voided'
      and not (p.status='journal_draft_created' and je.status='posted') then a.amount else 0 end),0)),0)::numeric(20,4) as available_to_allocate,
  greatest(current_date-coalesce(i.due_date,i.document_date),0) as days_past_due
from public.commercial_invoices i
left join public.commercial_payment_allocations a
  on a.invoice_id=i.id and a.company_id=i.company_id
left join public.commercial_payments p
  on p.id=a.payment_id and p.company_id=a.company_id and p.status='journal_draft_created'
left join public.journal_entries je
  on je.id=p.journal_entry_id and je.company_id=p.company_id
where i.status='journal_draft_created'
group by i.organization_id,i.company_id,i.id,i.partner_id,i.document_type,
  i.document_number,i.document_date,i.due_date,i.currency,i.total_amount;
grant select on public.commercial_invoice_balances to authenticated;

create or replace view public.commercial_invoice_aging
with (security_invoker=true) as
select b.organization_id,b.company_id,b.partner_id,b.document_type,b.currency,
  count(*)::integer as invoice_count,
  coalesce(sum(case when b.days_past_due=0 then b.outstanding_amount else 0 end),0)::numeric(20,4) as current_amount,
  coalesce(sum(case when b.days_past_due between 1 and 30 then b.outstanding_amount else 0 end),0)::numeric(20,4) as overdue_1_30,
  coalesce(sum(case when b.days_past_due between 31 and 60 then b.outstanding_amount else 0 end),0)::numeric(20,4) as overdue_31_60,
  coalesce(sum(case when b.days_past_due between 61 and 90 then b.outstanding_amount else 0 end),0)::numeric(20,4) as overdue_61_90,
  coalesce(sum(case when b.days_past_due>90 then b.outstanding_amount else 0 end),0)::numeric(20,4) as overdue_over_90,
  coalesce(sum(b.outstanding_amount),0)::numeric(20,4) as total_outstanding
from public.commercial_invoice_balances b
group by b.organization_id,b.company_id,b.partner_id,b.document_type,b.currency;
grant select on public.commercial_invoice_aging to authenticated;

-- Explicitly mark cash/bank ledger accounts; asset classification alone is not sufficient.
create or replace function private.set_cash_bank_account(
  p_organization_id uuid,p_company_id uuid,p_account_id uuid,p_enabled boolean
)
returns table(account_id uuid,is_cash_bank boolean)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_account_type text;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=p_organization_id
    and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting permission required';
  end if;
  select a.account_type into v_account_type from public.accounts a
    where a.id=p_account_id and a.company_id=p_company_id and a.organization_id=p_organization_id
      and a.is_active for update;
  if not found or v_account_type<>'asset' then
    raise exception using errcode='22023',message='Only active same-company asset accounts can be marked cash/bank';
  end if;
  update public.accounts a set is_cash_bank=p_enabled where a.id=p_account_id and a.company_id=p_company_id;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
    values(p_organization_id,p_company_id,v_actor,'account.cash_bank_classification_updated',
      'account',p_account_id,pg_catalog.jsonb_build_object('is_cash_bank',p_enabled));
  return query select a.id,a.is_cash_bank from public.accounts a where a.id=p_account_id;
end;
$function$;
revoke all on function private.set_cash_bank_account(uuid,uuid,uuid,boolean) from public,anon,authenticated;
grant execute on function private.set_cash_bank_account(uuid,uuid,uuid,boolean) to authenticated;
create or replace function public.set_cash_bank_account(
  p_organization_id uuid,p_company_id uuid,p_account_id uuid,p_enabled boolean
)
returns table(account_id uuid,is_cash_bank boolean)
language sql security invoker set search_path=''
as $function$ select * from private.set_cash_bank_account(p_organization_id,p_company_id,p_account_id,p_enabled); $function$;
revoke all on function public.set_cash_bank_account(uuid,uuid,uuid,boolean) from public,anon,authenticated;
grant execute on function public.set_cash_bank_account(uuid,uuid,uuid,boolean) to authenticated;

comment on table public.commercial_payments is
  'Draft-first customer receipts and supplier payments. Unapplied amounts cannot be journaled until allocated.';
comment on view public.commercial_invoice_balances is
  'Invoice open balances include only allocations from posted payment journals; this is not a tax or statutory aging report.';
