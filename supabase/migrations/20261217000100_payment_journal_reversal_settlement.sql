-- Release payment allocations when their linked journal is reversed and posted.
-- Posted journal entries remain immutable; the reversal is a separate posted entry.
alter table public.commercial_payments
  add column if not exists journal_reversed boolean not null default false;

-- Reconcile reversals that may have been posted before this migration.
update public.commercial_payments p
set journal_reversed=true
where p.journal_reversed is false
  and p.journal_entry_id is not null
  and exists (
    select 1 from public.journal_entries r
    where r.company_id=p.company_id
      and r.reversal_of_entry_id=p.journal_entry_id
      and r.status='posted'
  );

create or replace function private.mark_commercial_payment_journal_reversed()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_payment_id uuid;
  v_org_id uuid;
begin
  if new.status='posted'
    and old.status is distinct from new.status
    and new.reversal_of_entry_id is not null then
    update public.commercial_payments p
      set journal_reversed=true
      where p.company_id=new.company_id
        and p.journal_entry_id=new.reversal_of_entry_id
        and p.status='journal_draft_created'
        and p.journal_reversed is false
      returning p.id,p.organization_id into v_payment_id,v_org_id;

    if v_payment_id is not null then
      insert into public.audit_events(
        organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
      ) values (
        v_org_id,new.company_id,auth.uid(),'commercial_payment.journal_reversed',
        'commercial_payment',v_payment_id,
        pg_catalog.jsonb_build_object('original_journal_entry_id',new.reversal_of_entry_id,
          'reversal_journal_entry_id',new.id)
      );
    end if;
  end if;
  return new;
end;
$function$;
revoke all on function private.mark_commercial_payment_journal_reversed() from public,anon,authenticated;

drop trigger if exists mark_commercial_payment_journal_reversed
  on public.journal_entries;
create trigger mark_commercial_payment_journal_reversed
  after update of status on public.journal_entries
  for each row execute function private.mark_commercial_payment_journal_reversed();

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
        on p.id=a.payment_id and p.company_id=a.company_id and p.status<>'voided' and p.journal_reversed is false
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

create or replace view public.commercial_invoice_balances
with (security_invoker=true) as
select i.organization_id,i.company_id,i.id as invoice_id,i.partner_id,i.document_type,
  i.document_number,i.document_date,i.due_date,i.currency,i.total_amount,
  coalesce(sum(case when p.status='journal_draft_created' and p.journal_reversed is false and je.status='posted' then a.amount else 0 end),0)::numeric(20,4) as settled_amount,
  (i.total_amount
    -coalesce(sum(case when p.status='journal_draft_created' and p.journal_reversed is false and je.status='posted' then a.amount else 0 end),0)
    -coalesce(max(na.note_effect),0))::numeric(20,4) as outstanding_amount,
  coalesce(sum(case when p.id is not null and p.status<>'voided' and p.journal_reversed is false
    and not (p.status='journal_draft_created' and p.journal_reversed is false and je.status='posted') then a.amount else 0 end),0)::numeric(20,4) as reserved_amount,
  greatest((i.total_amount
    -coalesce(sum(case when p.status='journal_draft_created' and p.journal_reversed is false and je.status='posted' then a.amount else 0 end),0)
    -coalesce(max(na.note_effect),0)
    -coalesce(sum(case when p.id is not null and p.status<>'voided' and p.journal_reversed is false
      and not (p.status='journal_draft_created' and p.journal_reversed is false and je.status='posted') then a.amount else 0 end),0)),0)::numeric(20,4) as available_to_allocate,
  greatest(current_date-coalesce(i.due_date,i.document_date),0) as days_past_due
from public.commercial_invoices i
left join public.commercial_payment_allocations a
  on a.invoice_id=i.id and a.company_id=i.company_id
left join public.commercial_payments p
  on p.id=a.payment_id and p.company_id=a.company_id
left join public.journal_entries je
  on je.id=p.journal_entry_id and je.company_id=p.company_id
left join lateral (
  select coalesce(sum(case when n.note_type in ('sales_credit_note','purchase_credit_note')
      then n.total_amount else -n.total_amount end),0) as note_effect
  from public.commercial_credit_debit_notes n
  join public.journal_entries nje
    on nje.id=n.journal_entry_id and nje.company_id=n.company_id and nje.status='posted'
  where n.source_invoice_id=i.id and n.company_id=i.company_id
    and n.status='journal_draft_created'
) na on true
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
