-- Controlled, atomic reversal for posted commercial receipts and supplier payments.
-- Payment allocations remain as immutable evidence; they cease reserving invoice
-- balance only when the linked GL reversal journal posts.
-- A pending request remains unique for the payment until its reversal journal is posted.

do $migration$
declare
  v_constraint record;
begin
  for v_constraint in
    select c.conname
    from pg_catalog.pg_constraint c
    where c.conrelid='public.commercial_payments'::regclass
      and c.contype='c'
      and pg_catalog.pg_get_constraintdef(c.oid) like '%journal_draft_created%'
  loop
    execute pg_catalog.format(
      'alter table public.commercial_payments drop constraint %I',
      v_constraint.conname
    );
  end loop;
end;
$migration$;

alter table public.commercial_payments
  add column reversed_by uuid references auth.users(id) on delete restrict,
  add column reversed_at timestamptz,
  add column reversal_journal_entry_id uuid,
  add constraint commercial_payments_reversal_journal_fk
    foreign key(company_id,reversal_journal_entry_id)
    references public.journal_entries(company_id,id) on delete restrict,
  add constraint commercial_payments_reversal_journal_unique
    unique(company_id,reversal_journal_entry_id),
  add constraint commercial_payments_status_check
    check(status in ('draft','approved','journal_draft_created','voided','reversed')),
  add constraint commercial_payments_lifecycle_check check (
    (status='draft' and approved_by is null and approved_at is null
      and journal_entry_id is null and voided_at is null
      and reversed_by is null and reversed_at is null and reversal_journal_entry_id is null)
    or (status='approved' and approved_by is not null and approved_at is not null
      and journal_entry_id is null and voided_at is null
      and reversed_by is null and reversed_at is null and reversal_journal_entry_id is null)
    or (status='journal_draft_created' and approved_by is not null and approved_at is not null
      and journal_entry_id is not null and voided_at is null
      and reversed_by is null and reversed_at is null and reversal_journal_entry_id is null)
    or (status='voided' and approved_by is null and approved_at is null
      and journal_entry_id is null and voided_by is not null and voided_at is not null
      and void_reason is not null and length(void_reason) between 5 and 500
      and reversed_by is null and reversed_at is null and reversal_journal_entry_id is null)
    or (status='reversed' and approved_by is not null and approved_at is not null
      and journal_entry_id is not null and voided_at is null
      and reversed_by is not null and reversed_at is not null
      and reversal_journal_entry_id is not null)
  );

create table private.commercial_payment_reversal_requests (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  payment_id uuid not null,
  original_journal_entry_id uuid not null,
  reversal_journal_entry_id uuid,
  requested_by uuid not null references auth.users(id) on delete restrict,
  request_transaction_id bigint not null,
  requested_at timestamptz not null default pg_catalog.now(),
  posted_at timestamptz,
  unique(company_id,payment_id),
  unique(company_id,reversal_journal_entry_id),
  foreign key(company_id,payment_id)
    references public.commercial_payments(company_id,id) on delete restrict,
  foreign key(company_id,original_journal_entry_id)
    references public.journal_entries(company_id,id) on delete restrict,
  foreign key(company_id,reversal_journal_entry_id)
    references public.journal_entries(company_id,id) on delete restrict
);

revoke all on private.commercial_payment_reversal_requests from public,anon,authenticated;

-- Preserve the existing fail-closed subledger and bank-reconciliation guard,
-- while allowing only transaction-authorized module reversals for depreciation
-- runs and commercial payments.
create or replace function private.prevent_generic_reversal_of_subledger_journal()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_linked boolean := false;
  v_inventory_table oid;
begin
  if new.reversal_of_entry_id is null then
    return new;
  end if;

  select
    exists (
      select 1 from public.commercial_invoices i
      where i.company_id = new.company_id
        and i.journal_entry_id = new.reversal_of_entry_id
    )
    or exists (
      select 1 from public.commercial_payments p
      where p.company_id = new.company_id
        and p.journal_entry_id = new.reversal_of_entry_id
        and not exists (
          select 1
          from private.commercial_payment_reversal_requests req
          where req.company_id=p.company_id
            and req.original_journal_entry_id=p.journal_entry_id
            and req.request_transaction_id=pg_catalog.txid_current()
            and req.reversal_journal_entry_id is null
        )
    )
    or exists (
      select 1
      from private.commercial_payment_reversal_requests req
      where req.company_id=new.company_id
        and req.reversal_journal_entry_id=new.reversal_of_entry_id
    )
    or exists (
      select 1 from public.commercial_credit_debit_notes n
      where n.company_id = new.company_id
        and n.journal_entry_id = new.reversal_of_entry_id
    )
    or exists (
      select 1 from public.fixed_asset_depreciation_runs r
      where r.company_id = new.company_id
        and r.journal_entry_id = new.reversal_of_entry_id
        and not exists (
          select 1
          from private.fixed_asset_depreciation_reversal_requests req
          where req.company_id = r.company_id
            and req.original_journal_entry_id = r.journal_entry_id
            and req.request_transaction_id = pg_catalog.txid_current()
            and req.reversal_journal_entry_id is null
        )
    )
    or exists (
      select 1
      from private.fixed_asset_depreciation_reversal_requests req
      where req.company_id = new.company_id
        and req.reversal_journal_entry_id = new.reversal_of_entry_id
    )
    or exists (
      select 1
      from public.bank_reconciliation_matches m
      join public.journal_entry_lines jl
        on jl.id = m.journal_entry_line_id
       and jl.company_id = m.company_id
      where m.company_id = new.company_id
        and m.voided_at is null
        and jl.journal_entry_id = new.reversal_of_entry_id
    )
  into v_linked;

  v_inventory_table := pg_catalog.to_regclass('public.inventory_adjustments');
  if not v_linked
     and v_inventory_table is not null
     and exists (
       select 1
       from pg_catalog.pg_attribute a
       where a.attrelid = v_inventory_table
         and a.attname = 'journal_entry_id'
         and a.attnum > 0
         and not a.attisdropped
     )
  then
    execute
      'select exists (
         select 1
         from public.inventory_adjustments a
         where a.company_id = $1
           and a.journal_entry_id = $2
       )'
      into v_linked
      using new.company_id, new.reversal_of_entry_id;
  end if;

  if v_linked then
    raise exception using
      errcode = '55000',
      message = 'Journal entry is linked to an operational subledger; use a module-specific reversal workflow';
  end if;

  return new;
end;
$function$;

revoke all on function private.prevent_generic_reversal_of_subledger_journal() from public,anon,authenticated;

-- Exclude reversed payment allocations from invoice settlement and reservation
-- calculations. Allocation rows remain present for audit/history.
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

    select i.total_amount
      - coalesce((
          select sum(a.amount)
          from public.commercial_payment_allocations a
          join public.commercial_payments p
            on p.id=a.payment_id and p.company_id=a.company_id
          where a.invoice_id=i.id and a.company_id=i.company_id
            and p.status not in ('voided','reversed')
        ),0)
      - coalesce((
          select sum(case
            when n.note_type in ('sales_credit_note','purchase_credit_note') then n.total_amount
            else -n.total_amount
          end)
          from public.commercial_credit_debit_notes n
          left join public.journal_entries nje
            on nje.id=n.journal_entry_id and nje.company_id=n.company_id
          where n.source_invoice_id=i.id and n.company_id=i.company_id
            and n.status<>'voided'
            and (
              (i.document_type='sales_invoice' and n.note_type in ('sales_credit_note','sales_debit_note'))
              or (i.document_type='purchase_bill' and n.note_type in ('purchase_credit_note','purchase_debit_note'))
            )
            and (
              n.note_type in ('sales_credit_note','purchase_credit_note')
              or (n.status='journal_draft_created' and nje.status='posted')
            )
        ),0)
      into v_outstanding
      from public.commercial_invoices i
      where i.id=v_invoice_id and i.company_id=p_company_id;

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

revoke all on function private.create_commercial_payment(uuid,uuid,uuid,text,text,date,text,numeric,uuid,jsonb,text,text)
  from public,anon,authenticated;
grant execute on function private.create_commercial_payment(uuid,uuid,uuid,text,text,date,text,numeric,uuid,jsonb,text,text)
  to authenticated;

create or replace view public.commercial_invoice_balances
with (security_invoker=true) as
select i.organization_id,i.company_id,i.id as invoice_id,i.partner_id,i.document_type,
  i.document_number,i.document_date,i.due_date,i.currency,i.total_amount,
  coalesce(sum(case when p.status='journal_draft_created' and je.status='posted' then a.amount else 0 end),0)::numeric(20,4) as settled_amount,
  (i.total_amount
    -coalesce(sum(case when p.status='journal_draft_created' and je.status='posted' then a.amount else 0 end),0)
    -coalesce(max(na.note_effect),0))::numeric(20,4) as outstanding_amount,
  coalesce(sum(case when p.id is not null and p.status not in ('voided','reversed')
    and not (p.status='journal_draft_created' and je.status='posted') then a.amount else 0 end),0)::numeric(20,4) as reserved_amount,
  greatest((i.total_amount
    -coalesce(sum(case when p.status='journal_draft_created' and je.status='posted' then a.amount else 0 end),0)
    -coalesce(max(na.note_effect),0)
    -coalesce(sum(case when p.id is not null and p.status not in ('voided','reversed')
      and not (p.status='journal_draft_created' and je.status='posted') then a.amount else 0 end),0)
    -coalesce(max(nr.reserved_credit_note_amount),0)),0)::numeric(20,4) as available_to_allocate,
  greatest(current_date-coalesce(i.due_date,i.document_date),0) as days_past_due,
  coalesce(max(nr.reserved_credit_note_amount),0)::numeric(20,4) as reserved_credit_note_amount
from public.commercial_invoices i
left join public.commercial_payment_allocations a on a.invoice_id=i.id and a.company_id=i.company_id
left join public.commercial_payments p on p.id=a.payment_id and p.company_id=a.company_id
left join public.journal_entries je on je.id=p.journal_entry_id and je.company_id=p.company_id
left join lateral (
  select coalesce(sum(case
    when n.note_type in ('sales_credit_note','purchase_credit_note') then n.total_amount
    else -n.total_amount
  end),0) as note_effect
  from public.commercial_credit_debit_notes n
  join public.journal_entries nje
    on nje.id=n.journal_entry_id and nje.company_id=n.company_id and nje.status='posted'
  where n.source_invoice_id=i.id and n.company_id=i.company_id
    and n.status='journal_draft_created'
) na on true
left join lateral (
  select coalesce(sum(n.total_amount),0) as reserved_credit_note_amount
  from public.commercial_credit_debit_notes n
  left join public.journal_entries nje on nje.id=n.journal_entry_id and nje.company_id=n.company_id
  where n.source_invoice_id=i.id and n.company_id=i.company_id
    and n.note_type in ('sales_credit_note','purchase_credit_note')
    and n.status<>'voided'
    and not (n.status='journal_draft_created' and nje.status='posted')
) nr on true
where i.status='journal_draft_created'
group by i.organization_id,i.company_id,i.id,i.partner_id,i.document_type,
  i.document_number,i.document_date,i.due_date,i.currency,i.total_amount;

grant select on public.commercial_invoice_balances to authenticated;

create or replace function private.create_commercial_payment_reversal(
  p_company_id uuid,
  p_payment_id uuid,
  p_period_id uuid,
  p_reversal_date date,
  p_description text default null
)
returns table(
  payment_id uuid,
  status text,
  reversal_journal_entry_id uuid,
  journal_status text,
  line_count integer,
  total_debit numeric,
  total_credit numeric
)
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_payment record;
  v_reversal_id uuid;
  v_line_count integer;
  v_total_debit numeric;
  v_total_credit numeric;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;

  select p.organization_id,p.status,p.payment_date,p.journal_entry_id,p.reversed_at
    into v_payment
    from public.commercial_payments p
    where p.id=p_payment_id and p.company_id=p_company_id
    for update;
  if not found then raise exception using errcode='P0002',message='Payment not found'; end if;
  if not exists (
    select 1 from public.organization_members m
    where m.organization_id=v_payment.organization_id
      and m.user_id=v_actor and m.role in ('owner','admin','accountant')
  ) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;
  if v_payment.status<>'journal_draft_created' or v_payment.journal_entry_id is null then
    raise exception using errcode='22023',message='Only posted commercial payments can be reversed';
  end if;
  if v_payment.reversed_at is not null or exists (
    select 1 from private.commercial_payment_reversal_requests req
    where req.company_id=p_company_id and req.payment_id=p_payment_id
  ) then
    raise exception using errcode='23505',message='Payment already has a reversal request';
  end if;
  if not exists (
    select 1 from public.journal_entries je
    where je.id=v_payment.journal_entry_id and je.company_id=p_company_id
      and je.status='posted' and je.reversal_of_entry_id is null
  ) then
    raise exception using errcode='22023',message='Linked payment journal is not an original posted entry';
  end if;
  if exists (
    select 1
    from public.bank_reconciliation_matches m
    join public.journal_entry_lines jl
      on jl.id=m.journal_entry_line_id and jl.company_id=m.company_id
    where m.company_id=p_company_id and m.voided_at is null
      and jl.journal_entry_id=v_payment.journal_entry_id
  ) then
    raise exception using errcode='55000',message='Void active bank reconciliation matches before reversing the payment';
  end if;
  if p_reversal_date<v_payment.payment_date then
    raise exception using errcode='22023',message='Reversal date cannot be earlier than the payment date';
  end if;

  perform 1 from public.companies c
  where c.id=p_company_id and c.organization_id=v_payment.organization_id
  for update;

  if not exists (
    select 1 from public.accounting_periods ap
    where ap.id=p_period_id and ap.company_id=p_company_id
      and ap.organization_id=v_payment.organization_id
      and ap.status='open' and p_reversal_date between ap.starts_on and ap.ends_on
  ) then
    raise exception using errcode='22023',message='Reversal date must be inside an open accounting period';
  end if;

  if not exists (
    select 1 from public.commercial_payment_allocations a
    where a.company_id=p_company_id and a.payment_id=p_payment_id
  ) then
    raise exception using errcode='22023',message='Payment has no invoice allocations to restore';
  end if;

  perform 1
  from public.commercial_invoices i
  join public.commercial_payment_allocations a
    on a.company_id=i.company_id and a.invoice_id=i.id
  where a.company_id=p_company_id and a.payment_id=p_payment_id
  order by i.id
  for update of i;

  -- Serialize with bank matching on the original journal lines. The match RPC
  -- takes the same row locks before it can create a reconciliation match.
  perform 1
  from public.journal_entry_lines jl
  join public.journal_entries je
    on je.id=jl.journal_entry_id and je.company_id=jl.company_id
  where jl.company_id=p_company_id
    and jl.journal_entry_id=v_payment.journal_entry_id
  order by jl.id
  for update of jl,je;

  if exists (
    select 1
    from public.bank_reconciliation_matches m
    join public.journal_entry_lines jl
      on jl.id=m.journal_entry_line_id and jl.company_id=m.company_id
    where m.company_id=p_company_id and m.voided_at is null
      and jl.journal_entry_id=v_payment.journal_entry_id
  ) then
    raise exception using errcode='55000',message='Void active bank reconciliation matches before reversing the payment';
  end if;

  insert into private.commercial_payment_reversal_requests(
    organization_id,company_id,payment_id,original_journal_entry_id,
    requested_by,request_transaction_id
  ) values (
    v_payment.organization_id,p_company_id,p_payment_id,v_payment.journal_entry_id,
    v_actor,pg_catalog.txid_current()
  );

  select r.entry_id,r.line_count,r.total_debit,r.total_credit
    into v_reversal_id,v_line_count,v_total_debit,v_total_credit
    from private.create_journal_reversal(
      p_company_id,v_payment.journal_entry_id,p_period_id,p_reversal_date,
      coalesce(nullif(pg_catalog.btrim(p_description),''),
        'Commercial payment reversal - payment '||p_payment_id::text)
    ) r;

  update private.commercial_payment_reversal_requests req
    set reversal_journal_entry_id=v_reversal_id
    where req.company_id=p_company_id and req.payment_id=p_payment_id
      and req.request_transaction_id=pg_catalog.txid_current()
      and req.reversal_journal_entry_id is null;
  if not found then
    raise exception using errcode='40001',message='Payment reversal request changed concurrently';
  end if;

  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values (
    v_payment.organization_id,p_company_id,v_actor,
    'commercial_payment.reversal_draft_created',
    'commercial_payment',p_payment_id,
    pg_catalog.jsonb_build_object(
      'original_journal_entry_id',v_payment.journal_entry_id,
      'reversal_journal_entry_id',v_reversal_id,
      'line_count',v_line_count,
      'total',v_total_debit
    )
  );

  return query select p_payment_id,'reversal_draft_created'::text,v_reversal_id,
    'draft'::text,v_line_count,v_total_debit,v_total_credit;
end;
$function$;

revoke all on function private.create_commercial_payment_reversal(uuid,uuid,uuid,date,text) from public,anon,authenticated;
grant execute on function private.create_commercial_payment_reversal(uuid,uuid,uuid,date,text) to authenticated;

create or replace function private.apply_commercial_payment_reversal()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_request record;
  v_payment record;
  v_actor uuid:=auth.uid();
begin
  if new.status<>'posted' or old.status='posted' or new.reversal_of_entry_id is null then
    return new;
  end if;

  select req.* into v_request
  from private.commercial_payment_reversal_requests req
  where req.company_id=new.company_id
    and req.reversal_journal_entry_id=new.id
    and req.posted_at is null
  for update;
  if not found then return new; end if;

  if v_request.original_journal_entry_id is distinct from new.reversal_of_entry_id then
    raise exception using errcode='55000',message='Payment reversal journal does not match its authorized original';
  end if;

  select p.* into v_payment
  from public.commercial_payments p
  where p.company_id=new.company_id and p.id=v_request.payment_id
  for update;
  if not found or v_payment.status<>'journal_draft_created'
     or v_payment.journal_entry_id is distinct from v_request.original_journal_entry_id
     or v_payment.reversed_at is not null then
    raise exception using errcode='55000',message='Commercial payment is no longer eligible for reversal';
  end if;

  perform 1 from public.companies c
  where c.id=new.company_id and c.organization_id=v_request.organization_id
  for update;

  if exists (
    select 1
    from public.bank_reconciliation_matches m
    join public.journal_entry_lines jl
      on jl.id=m.journal_entry_line_id and jl.company_id=m.company_id
    where m.company_id=new.company_id and m.voided_at is null
      and jl.journal_entry_id=v_request.original_journal_entry_id
  ) then
    raise exception using errcode='55000',message='Void active bank reconciliation matches before posting the payment reversal';
  end if;

  perform 1
  from public.commercial_invoices i
  join public.commercial_payment_allocations a
    on a.company_id=i.company_id and a.invoice_id=i.id
  where a.company_id=new.company_id and a.payment_id=v_payment.id
  order by i.id
  for update of i;

  perform 1
  from public.journal_entry_lines jl
  join public.journal_entries je
    on je.id=jl.journal_entry_id and je.company_id=jl.company_id
  where jl.company_id=new.company_id
    and jl.journal_entry_id=v_request.original_journal_entry_id
  order by jl.id
  for update of jl,je;

  if exists (
    select 1
    from public.bank_reconciliation_matches m
    join public.journal_entry_lines jl
      on jl.id=m.journal_entry_line_id and jl.company_id=m.company_id
    where m.company_id=new.company_id and m.voided_at is null
      and jl.journal_entry_id=v_request.original_journal_entry_id
  ) then
    raise exception using errcode='55000',message='Void active bank reconciliation matches before posting the payment reversal';
  end if;

  update public.commercial_payments p
  set status='reversed',
      reversed_at=pg_catalog.now(),
      reversed_by=v_actor,
      reversal_journal_entry_id=new.id
  where p.company_id=new.company_id and p.id=v_payment.id
    and p.status='journal_draft_created' and p.reversed_at is null;
  if not found then
    raise exception using errcode='40001',message='Commercial payment reversal state changed concurrently';
  end if;

  update private.commercial_payment_reversal_requests req
  set posted_at=pg_catalog.now()
  where req.id=v_request.id and req.posted_at is null;

  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values (
    v_request.organization_id,new.company_id,v_actor,
    'commercial_payment.reversed',
    'commercial_payment',v_payment.id,
    pg_catalog.jsonb_build_object(
      'original_journal_entry_id',v_request.original_journal_entry_id,
      'reversal_journal_entry_id',new.id,
      'allocation_count',(select count(*) from public.commercial_payment_allocations a
        where a.company_id=new.company_id and a.payment_id=v_payment.id)
    )
  );

  return new;
end;
$function$;

revoke all on function private.apply_commercial_payment_reversal() from public,anon,authenticated;

drop trigger if exists commercial_payment_reversal_after_journal_post on public.journal_entries;
create trigger commercial_payment_reversal_after_journal_post
after update of status on public.journal_entries
for each row
when (new.status='posted' and old.status is distinct from 'posted' and new.reversal_of_entry_id is not null)
execute function private.apply_commercial_payment_reversal();

create or replace function public.create_commercial_payment_reversal(
  p_company_id uuid,p_payment_id uuid,p_period_id uuid,p_reversal_date date,p_description text default null
)
returns table(
  payment_id uuid,status text,reversal_journal_entry_id uuid,journal_status text,
  line_count integer,total_debit numeric,total_credit numeric
)
language sql
security invoker
set search_path=''
as $function$
  select * from private.create_commercial_payment_reversal(
    p_company_id,p_payment_id,p_period_id,p_reversal_date,p_description
  );
$function$;

revoke all on function public.create_commercial_payment_reversal(uuid,uuid,uuid,date,text) from public,anon,authenticated;
grant execute on function public.create_commercial_payment_reversal(uuid,uuid,uuid,date,text) to authenticated;

-- Lock journal lines during reconciliation matching so a payment reversal cannot
-- race an active bank match between its preflight and its posting trigger.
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
  v_journal_entry_id uuid;
  v_match uuid;
begin
  select l.organization_id,l.statement_id,s.bank_account_id,l.signed_amount,s.period_end
    into v_org,v_statement,v_account,v_amount,v_period_end
  from public.bank_reconciliation_lines l
  join public.bank_reconciliation_statements s
    on s.id=l.statement_id and s.company_id=l.company_id
  join public.accounts a on a.id=s.bank_account_id and a.company_id=s.company_id
    and a.organization_id=s.organization_id
  where l.id=p_statement_line_id and l.company_id=p_company_id and s.status='draft'
    and a.account_type='asset' and a.is_active and a.is_cash_bank
  for update of l,s,a;
  if v_org is null then
    raise exception using errcode='22023',message='Unmatched draft statement line not found';
  end if;
  if not exists (
    select 1 from public.organization_members m
    where m.organization_id=v_org and m.user_id=v_actor
      and m.role in ('owner','admin','accountant')
  ) then
    raise exception using errcode='42501',message='Accounting permission required';
  end if;

  select (jl.debit-jl.credit),je.status,je.entry_date,jl.journal_entry_id
    into v_ledger_amount,v_entry_status,v_entry_date,v_journal_entry_id
  from public.journal_entry_lines jl
  join public.journal_entries je
    on je.id=jl.journal_entry_id and je.company_id=jl.company_id
  where jl.id=p_journal_entry_line_id and jl.company_id=p_company_id
    and jl.account_id=v_account
  for update of jl,je;

  if not found or v_entry_status<>'posted' then
    raise exception using errcode='22023',message='Match must reference a posted journal line on this bank account';
  end if;
  if v_entry_date>v_period_end then
    raise exception using errcode='22023',message='Journal entry date cannot be after the bank statement period end';
  end if;
  if v_ledger_amount<>v_amount then
    raise exception using errcode='22023',message='Bank statement amount must exactly equal the signed posted ledger amount';
  end if;
  if exists (
    select 1 from public.commercial_payments p
    where p.company_id=p_company_id and p.journal_entry_id=v_journal_entry_id
      and p.status='reversed'
  ) or exists (
    select 1 from private.commercial_payment_reversal_requests req
    where req.company_id=p_company_id
      and req.original_journal_entry_id=v_journal_entry_id
      and req.posted_at is null
  ) then
    raise exception using errcode='55000',message='Payment journal is pending reversal or already reversed and cannot be reconciled';
  end if;
  if exists (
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
