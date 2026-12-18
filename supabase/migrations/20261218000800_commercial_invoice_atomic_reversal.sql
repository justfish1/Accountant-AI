-- Controlled, atomic reversal for posted commercial invoices.
-- Invoices with active payment allocations, credit/debit notes, or bank matches
-- must have those dependencies resolved before reversal is allowed.

create table private.commercial_invoice_reversal_requests (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  invoice_id uuid not null,
  original_journal_entry_id uuid not null,
  reversal_journal_entry_id uuid,
  requested_by uuid not null references auth.users(id) on delete restrict,
  request_transaction_id bigint not null,
  requested_at timestamptz not null default pg_catalog.now(),
  posted_at timestamptz,
  unique(company_id,invoice_id),
  unique(company_id,reversal_journal_entry_id),
  foreign key(company_id,invoice_id)
    references public.commercial_invoices(company_id,id) on delete restrict,
  foreign key(company_id,original_journal_entry_id)
    references public.journal_entries(company_id,id) on delete restrict,
  foreign key(company_id,reversal_journal_entry_id)
    references public.journal_entries(company_id,id) on delete restrict
);
revoke all on private.commercial_invoice_reversal_requests from public,anon,authenticated;

alter table public.commercial_invoices
  add column reversed_at timestamptz,
  add column reversed_by uuid references auth.users(id) on delete restrict,
  add column reversal_journal_entry_id uuid,
  add constraint commercial_invoices_reversal_journal_fk
    foreign key(company_id,reversal_journal_entry_id)
    references public.journal_entries(company_id,id) on delete restrict,
  add constraint commercial_invoices_reversal_journal_unique
    unique(company_id,reversal_journal_entry_id),
  drop constraint if exists commercial_invoices_status_check,
  add constraint commercial_invoices_status_check
    check(status in ('draft','approved','journal_draft_created','voided','reversed')),
  drop constraint if exists commercial_invoices_approval_state_check,
  add constraint commercial_invoices_approval_state_check check (
    (status='draft' and approved_by is null and approved_at is null and journal_entry_id is null
      and voided_at is null and voided_by is null and void_reason is null
      and reversed_at is null and reversed_by is null and reversal_journal_entry_id is null)
    or (status='approved' and approved_by is not null and approved_at is not null and journal_entry_id is null
      and voided_at is null and voided_by is null and void_reason is null
      and reversed_at is null and reversed_by is null and reversal_journal_entry_id is null)
    or (status='journal_draft_created' and approved_by is not null and approved_at is not null and journal_entry_id is not null
      and voided_at is null and voided_by is null and void_reason is null
      and reversed_at is null and reversed_by is null and reversal_journal_entry_id is null)
    or (status='voided' and approved_by is null and approved_at is null and journal_entry_id is null
      and voided_at is not null and length(btrim(void_reason)) between 5 and 500
      and reversed_at is null and reversed_by is null and reversal_journal_entry_id is null)
    or (status='reversed' and approved_by is not null and approved_at is not null and journal_entry_id is not null
      and voided_at is null and voided_by is null and void_reason is null
      and reversed_at is not null and reversed_by is not null and reversal_journal_entry_id is not null)
  );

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
        and not exists (
          select 1
          from private.commercial_invoice_reversal_requests req
          where req.company_id=i.company_id
            and req.original_journal_entry_id=i.journal_entry_id
            and req.request_transaction_id=pg_catalog.txid_current()
            and req.reversal_journal_entry_id is null
        )
    )
    or exists (
      select 1 from private.commercial_invoice_reversal_requests req
      where req.company_id=new.company_id
        and req.reversal_journal_entry_id=new.reversal_of_entry_id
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

create or replace function private.prevent_new_invoice_activity_during_reversal()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
declare v_invoice_id uuid;
begin
  if tg_table_name='commercial_payment_allocations' then
    v_invoice_id:=new.invoice_id;
  else
    v_invoice_id:=new.source_invoice_id;
  end if;
  if exists (
    select 1 from private.commercial_invoice_reversal_requests req
    where req.company_id=new.company_id
      and req.invoice_id=v_invoice_id
      and req.reversal_journal_entry_id is not null
      and req.posted_at is null
  ) then
    raise exception using errcode='55000',message='Invoice reversal is pending; new payment allocations and credit/debit notes are blocked';
  end if;
  return new;
end;
$function$;
revoke all on function private.prevent_new_invoice_activity_during_reversal() from public,anon,authenticated;

create trigger commercial_payment_allocation_block_during_invoice_reversal
before insert on public.commercial_payment_allocations
for each row execute function private.prevent_new_invoice_activity_during_reversal();
create trigger commercial_note_block_during_invoice_reversal
before insert on public.commercial_credit_debit_notes
for each row execute function private.prevent_new_invoice_activity_during_reversal();

create or replace function private.prevent_commercial_invoice_reversal_mutation()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
begin
  if old.status='reversed' then
    raise exception using errcode='55000',message='Reversed commercial invoices are immutable';
  end if;
  if old.status='journal_draft_created' and new.status='reversed' then
    if new.organization_id is distinct from old.organization_id
      or new.company_id is distinct from old.company_id
      or new.partner_id is distinct from old.partner_id
      or new.document_type is distinct from old.document_type
      or new.document_number is distinct from old.document_number
      or new.document_date is distinct from old.document_date
      or new.due_date is distinct from old.due_date
      or new.currency is distinct from old.currency
      or new.external_reference is distinct from old.external_reference
      or new.notes is distinct from old.notes
      or new.total_amount is distinct from old.total_amount
      or new.created_by is distinct from old.created_by
      or new.created_at is distinct from old.created_at
      or new.approved_by is distinct from old.approved_by
      or new.approved_at is distinct from old.approved_at
      or new.journal_entry_id is distinct from old.journal_entry_id
      or new.voided_by is distinct from old.voided_by
      or new.voided_at is distinct from old.voided_at
      or new.void_reason is distinct from old.void_reason
      or new.reversed_at is null or new.reversed_by is null or new.reversal_journal_entry_id is null
      or not exists (
        select 1
        from private.commercial_invoice_reversal_requests req
        join public.journal_entries je
          on je.company_id=req.company_id and je.id=req.reversal_journal_entry_id
        where req.company_id=old.company_id and req.invoice_id=old.id
          and req.reversal_journal_entry_id=new.reversal_journal_entry_id
          and req.posted_at is null and je.status='posted'
          and je.reversal_of_entry_id=req.original_journal_entry_id
      ) then
      raise exception using errcode='55000',message='Invoice reversal metadata requires a verified posted module reversal';
    end if;
    return new;
  end if;
  return new;
end;
$function$;
revoke all on function private.prevent_commercial_invoice_reversal_mutation() from public,anon,authenticated;
create trigger commercial_invoice_reversal_immutability
before update on public.commercial_invoices
for each row execute function private.prevent_commercial_invoice_reversal_mutation();

create or replace function private.create_commercial_invoice_reversal(
  p_company_id uuid,
  p_invoice_id uuid,
  p_period_id uuid,
  p_reversal_date date,
  p_description text default null
)
returns table(
  invoice_id uuid,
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
  v_invoice record;
  v_reversal_id uuid;
  v_count integer;
  v_debit numeric;
  v_credit numeric;
begin
  if v_actor is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;
  select i.organization_id,i.document_date,i.status,i.journal_entry_id,i.reversed_at
    into v_invoice
    from public.commercial_invoices i
    where i.id=p_invoice_id and i.company_id=p_company_id
    for update;
  if not found then
    raise exception using errcode='P0002',message='Commercial invoice not found';
  end if;
  if not exists (
    select 1 from public.organization_members m
    where m.organization_id=v_invoice.organization_id
      and m.user_id=v_actor and m.role in ('owner','admin','accountant')
  ) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;
  if v_invoice.status<>'journal_draft_created' or v_invoice.journal_entry_id is null then
    raise exception using errcode='22023',message='Only posted invoices with a linked journal can be reversed';
  end if;
  if v_invoice.reversed_at is not null or exists (
    select 1 from private.commercial_invoice_reversal_requests req
    where req.company_id=p_company_id and req.invoice_id=p_invoice_id
  ) then
    raise exception using errcode='23505',message='Invoice already has a reversal request';
  end if;
  if not exists (
    select 1 from public.journal_entries je
    where je.id=v_invoice.journal_entry_id and je.company_id=p_company_id
      and je.status='posted' and je.reversal_of_entry_id is null
  ) then
    raise exception using errcode='22023',message='Linked invoice journal is not an original posted entry';
  end if;
  perform 1 from public.companies c
  where c.id=p_company_id and c.organization_id=v_invoice.organization_id
  for update;

  if p_reversal_date<v_invoice.document_date then
    raise exception using errcode='22023',message='Reversal date cannot be earlier than the invoice date';
  end if;
  if not exists (
    select 1 from public.accounting_periods ap
    where ap.id=p_period_id and ap.company_id=p_company_id
      and ap.organization_id=v_invoice.organization_id
      and ap.status='open' and p_reversal_date between ap.starts_on and ap.ends_on
  ) then
    raise exception using errcode='22023',message='Reversal date must be inside an open accounting period';
  end if;

  if exists (
    select 1 from public.commercial_payment_allocations a
    join public.commercial_payments p
      on p.id=a.payment_id and p.company_id=a.company_id
    where a.company_id=p_company_id and a.invoice_id=p_invoice_id
      and p.status not in ('voided','reversed')
  ) then
    raise exception using errcode='55000',message='Reverse or void payment allocations before reversing the invoice';
  end if;
  if exists (
    select 1 from public.commercial_credit_debit_notes n
    where n.company_id=p_company_id and n.source_invoice_id=p_invoice_id
      and n.status<>'voided'
  ) then
    raise exception using errcode='55000',message='Void or reverse credit/debit notes before reversing the invoice';
  end if;
  if exists (
    select 1
    from public.bank_reconciliation_matches m
    join public.journal_entry_lines jl
      on jl.id=m.journal_entry_line_id and jl.company_id=m.company_id
    where m.company_id=p_company_id and m.voided_at is null
      and jl.journal_entry_id=v_invoice.journal_entry_id
  ) then
    raise exception using errcode='55000',message='Void active bank reconciliation matches before reversing the invoice';
  end if;

  insert into private.commercial_invoice_reversal_requests(
    organization_id,company_id,invoice_id,original_journal_entry_id,requested_by,request_transaction_id
  ) values (
    v_invoice.organization_id,p_company_id,p_invoice_id,v_invoice.journal_entry_id,v_actor,pg_catalog.txid_current()
  );

  select r.entry_id,r.line_count,r.total_debit,r.total_credit
    into v_reversal_id,v_count,v_debit,v_credit
    from private.create_journal_reversal(
      p_company_id,v_invoice.journal_entry_id,p_period_id,p_reversal_date,
      coalesce(nullif(pg_catalog.btrim(p_description),''),
        'Commercial invoice reversal - '||p_invoice_id::text)
    ) r;

  update private.commercial_invoice_reversal_requests req
    set reversal_journal_entry_id=v_reversal_id
    where req.company_id=p_company_id and req.invoice_id=p_invoice_id
      and req.request_transaction_id=pg_catalog.txid_current()
      and req.reversal_journal_entry_id is null;
  if not found then
    raise exception using errcode='40001',message='Invoice reversal request changed concurrently';
  end if;

  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values (
    v_invoice.organization_id,p_company_id,v_actor,
    'commercial_invoice.reversal_draft_created','commercial_invoice',p_invoice_id,
    pg_catalog.jsonb_build_object('original_journal_entry_id',v_invoice.journal_entry_id,
      'reversal_journal_entry_id',v_reversal_id,'line_count',v_count,'total',v_debit)
  );

  return query select p_invoice_id,'reversal_draft_created'::text,v_reversal_id,
    'draft'::text,v_count,v_debit,v_credit;
end;
$function$;
revoke all on function private.create_commercial_invoice_reversal(uuid,uuid,uuid,date,text) from public,anon,authenticated;
grant execute on function private.create_commercial_invoice_reversal(uuid,uuid,uuid,date,text) to authenticated;

create or replace function private.apply_commercial_invoice_reversal()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_request record;
  v_invoice record;
  v_actor uuid:=auth.uid();
begin
  if new.status<>'posted' or old.status='posted' or new.reversal_of_entry_id is null then
    return new;
  end if;
  select req.* into v_request
  from private.commercial_invoice_reversal_requests req
  where req.company_id=new.company_id and req.reversal_journal_entry_id=new.id
    and req.posted_at is null
  for update;
  if not found then return new; end if;
  if v_request.original_journal_entry_id is distinct from new.reversal_of_entry_id then
    raise exception using errcode='55000',message='Invoice reversal journal does not match its authorized original';
  end if;
  select i.* into v_invoice
  from public.commercial_invoices i
  where i.company_id=new.company_id and i.id=v_request.invoice_id
  for update;
  if not found or v_invoice.status<>'journal_draft_created'
    or v_invoice.journal_entry_id is distinct from v_request.original_journal_entry_id
    or v_invoice.reversed_at is not null then
    raise exception using errcode='55000',message='Commercial invoice is no longer eligible for reversal';
  end if;
  perform 1 from public.companies c
  where c.id=new.company_id and c.organization_id=v_request.organization_id
  for update;
  if exists (
    select 1 from public.commercial_payment_allocations a
    join public.commercial_payments p on p.id=a.payment_id and p.company_id=a.company_id
    where a.company_id=new.company_id and a.invoice_id=v_invoice.id and p.status not in ('voided','reversed')
  ) or exists (
    select 1 from public.commercial_credit_debit_notes n
    where n.company_id=new.company_id and n.source_invoice_id=v_invoice.id and n.status<>'voided'
  ) or exists (
    select 1 from public.bank_reconciliation_matches m
    join public.journal_entry_lines jl on jl.id=m.journal_entry_line_id and jl.company_id=m.company_id
    where m.company_id=new.company_id and m.voided_at is null
      and jl.journal_entry_id=v_request.original_journal_entry_id
  ) then
    raise exception using errcode='55000',message='Invoice dependencies changed while reversal was pending';
  end if;
  update public.commercial_invoices i
  set status='reversed',reversed_at=pg_catalog.now(),reversed_by=v_actor,reversal_journal_entry_id=new.id
  where i.id=v_invoice.id and i.company_id=new.company_id and i.status='journal_draft_created';
  if not found then
    raise exception using errcode='40001',message='Invoice reversal state changed concurrently';
  end if;
  update private.commercial_invoice_reversal_requests req
  set posted_at=pg_catalog.now()
  where req.id=v_request.id and req.posted_at is null;
  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values (
    v_request.organization_id,new.company_id,v_actor,
    'commercial_invoice.reversed','commercial_invoice',v_invoice.id,
    pg_catalog.jsonb_build_object('original_journal_entry_id',v_request.original_journal_entry_id,
      'reversal_journal_entry_id',new.id)
  );
  return new;
end;
$function$;
revoke all on function private.apply_commercial_invoice_reversal() from public,anon,authenticated;

create trigger commercial_invoice_reversal_after_journal_post
after update of status on public.journal_entries
for each row
when(new.status='posted' and old.status is distinct from 'posted' and new.reversal_of_entry_id is not null)
execute function private.apply_commercial_invoice_reversal();

create or replace function public.create_commercial_invoice_reversal(
  p_company_id uuid,p_invoice_id uuid,p_period_id uuid,p_reversal_date date,p_description text default null
)
returns table(invoice_id uuid,status text,reversal_journal_entry_id uuid,journal_status text,
  line_count integer,total_debit numeric,total_credit numeric)
language sql security invoker
set search_path=''
as $function$
  select * from private.create_commercial_invoice_reversal(
    p_company_id,p_invoice_id,p_period_id,p_reversal_date,p_description
  );
$function$;
revoke all on function public.create_commercial_invoice_reversal(uuid,uuid,uuid,date,text) from public,anon,authenticated;
grant execute on function public.create_commercial_invoice_reversal(uuid,uuid,uuid,date,text) to authenticated;
