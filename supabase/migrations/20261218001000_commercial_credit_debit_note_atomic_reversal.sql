-- Controlled, atomic reversal for posted commercial credit/debit notes.
-- Reversal keeps the note and original journal as immutable history, posts a
-- balanced journal reversal, and updates the note subledger only after GL posting.

alter table public.commercial_credit_debit_notes
  add column reversed_at timestamptz,
  add column reversed_by uuid references auth.users(id) on delete restrict,
  add column reversal_journal_entry_id uuid;

do $drop_note_status_checks$
declare r record;
begin
  for r in
    select conname
    from pg_catalog.pg_constraint
    where conrelid='public.commercial_credit_debit_notes'::regclass
      and contype='c'
      and pg_catalog.pg_get_constraintdef(oid) ilike '%status%'
  loop
    execute pg_catalog.format(
      'alter table public.commercial_credit_debit_notes drop constraint %I',
      r.conname
    );
  end loop;
end;
$drop_note_status_checks$;

alter table public.commercial_credit_debit_notes
  add constraint commercial_credit_debit_notes_reversal_state_check check (
    (status='draft' and approved_by is null and approved_at is null and journal_entry_id is null
      and voided_by is null and voided_at is null and void_reason is null
      and reversed_at is null and reversed_by is null and reversal_journal_entry_id is null)
    or (status='approved' and approved_by is not null and approved_at is not null and journal_entry_id is null
      and voided_by is null and voided_at is null and void_reason is null
      and reversed_at is null and reversed_by is null and reversal_journal_entry_id is null)
    or (status='journal_draft_created' and approved_by is not null and approved_at is not null and journal_entry_id is not null
      and voided_by is null and voided_at is null and void_reason is null
      and reversed_at is null and reversed_by is null and reversal_journal_entry_id is null)
    or (status='voided' and approved_by is null and approved_at is null and journal_entry_id is null
      and voided_by is not null and voided_at is not null and length(btrim(void_reason)) between 5 and 500
      and reversed_at is null and reversed_by is null and reversal_journal_entry_id is null)
    or (status='reversed' and approved_by is not null and approved_at is not null and journal_entry_id is not null
      and voided_by is null and voided_at is null and void_reason is null
      and reversed_at is not null and reversed_by is not null and reversal_journal_entry_id is not null)
  ),
  add constraint commercial_credit_debit_notes_reversal_journal_fk
    foreign key(company_id,reversal_journal_entry_id)
    references public.journal_entries(company_id,id) on delete restrict,
  add constraint commercial_credit_debit_notes_reversal_journal_unique
    unique(company_id,reversal_journal_entry_id);

create table private.commercial_credit_debit_note_reversal_requests (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  note_id uuid not null,
  source_invoice_id uuid not null,
  original_journal_entry_id uuid not null,
  reversal_journal_entry_id uuid,
  requested_by uuid not null references auth.users(id) on delete restrict,
  request_transaction_id bigint not null,
  requested_at timestamptz not null default pg_catalog.now(),
  posted_at timestamptz,
  unique(company_id,note_id),
  unique(company_id,reversal_journal_entry_id),
  foreign key(company_id,note_id)
    references public.commercial_credit_debit_notes(company_id,id) on delete restrict,
  foreign key(company_id,source_invoice_id)
    references public.commercial_invoices(company_id,id) on delete restrict,
  foreign key(company_id,original_journal_entry_id)
    references public.journal_entries(company_id,id) on delete restrict,
  foreign key(company_id,reversal_journal_entry_id)
    references public.journal_entries(company_id,id) on delete restrict
);
revoke all on private.commercial_credit_debit_note_reversal_requests from public,anon,authenticated;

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
        and not exists (
          select 1
          from private.commercial_credit_debit_note_reversal_requests req
          where req.company_id=n.company_id
            and req.original_journal_entry_id=n.journal_entry_id
            and req.request_transaction_id=pg_catalog.txid_current()
            and req.reversal_journal_entry_id is null
        )
    )
    or exists (
      select 1
      from private.commercial_credit_debit_note_reversal_requests req
      where req.company_id=new.company_id
        and req.reversal_journal_entry_id=new.reversal_of_entry_id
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
  if exists (
    select 1 from private.commercial_credit_debit_note_reversal_requests req
    where req.company_id=new.company_id
      and req.source_invoice_id=v_invoice_id
      and req.reversal_journal_entry_id is not null
      and req.posted_at is null
  ) then
    raise exception using errcode='55000',message='Credit/debit note reversal is pending; new payment allocations and notes are blocked';
  end if;
  return new;
end;
$function$;
revoke all on function private.prevent_new_invoice_activity_during_reversal() from public,anon,authenticated;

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
        and n.status not in ('voided','reversed');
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
      and n.status not in ('voided','reversed')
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
    where n.company_id=new.company_id and n.source_invoice_id=v_invoice.id and n.status not in ('voided','reversed')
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

create or replace function private.create_commercial_credit_debit_note_reversal(
  p_company_id uuid,
  p_note_id uuid,
  p_period_id uuid,
  p_reversal_date date,
  p_description text default null
)
returns table(
  note_id uuid,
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
  v_source_invoice_id uuid;
  v_invoice record;
  v_note record;
  v_reversal_id uuid;
  v_count integer;
  v_debit numeric;
  v_credit numeric;
begin
  if v_actor is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;

  -- Invoice first, then note: this serializes note reversal against invoice
  -- reversal and against payment allocation/note creation for the same invoice.
  select n.source_invoice_id into v_source_invoice_id
    from public.commercial_credit_debit_notes n
    where n.company_id=p_company_id and n.id=p_note_id;
  if not found then
    raise exception using errcode='P0002',message='Commercial credit/debit note not found';
  end if;

  select i.organization_id,i.status,i.journal_entry_id
    into v_invoice
    from public.commercial_invoices i
    where i.company_id=p_company_id and i.id=v_source_invoice_id
    for update;
  if not found or v_invoice.status<>'journal_draft_created' then
    raise exception using errcode='55000',message='Source invoice is not eligible for note reversal';
  end if;

  select n.organization_id,n.source_invoice_id,n.note_date,n.status,n.journal_entry_id,
         n.reversed_at,n.reversal_journal_entry_id
    into v_note
    from public.commercial_credit_debit_notes n
    where n.company_id=p_company_id and n.id=p_note_id
    for update;
  if not found or v_note.status<>'journal_draft_created' or v_note.journal_entry_id is null then
    raise exception using errcode='22023',message='Only posted credit/debit notes with a linked journal can be reversed';
  end if;
  if v_note.source_invoice_id is distinct from v_source_invoice_id
     or v_note.reversed_at is not null or v_note.reversal_journal_entry_id is not null
     or exists (
       select 1 from private.commercial_credit_debit_note_reversal_requests req
       where req.company_id=p_company_id and req.note_id=p_note_id
     ) then
    raise exception using errcode='23505',message='Credit/debit note already has a reversal request';
  end if;

  if not exists (
    select 1 from public.organization_members m
    where m.organization_id=v_note.organization_id
      and m.user_id=v_actor and m.role in ('owner','admin','accountant')
  ) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;

  if not exists (
    select 1 from public.journal_entries je
    where je.id=v_note.journal_entry_id and je.company_id=p_company_id
      and je.status='posted' and je.reversal_of_entry_id is null
  ) then
    raise exception using errcode='22023',message='Linked note journal is not an original posted entry';
  end if;

  if exists (
    select 1 from private.commercial_invoice_reversal_requests req
    where req.company_id=p_company_id and req.invoice_id=v_source_invoice_id
      and req.reversal_journal_entry_id is not null and req.posted_at is null
  ) then
    raise exception using errcode='55000',message='Invoice reversal is pending; resolve it before reversing a note';
  end if;

  -- Fail closed while any payment allocation remains on the source invoice.
  -- This prevents a debit-note reversal from reducing receivables/payables
  -- below amounts already settled or reserved by a payment.
  if exists (
    select 1 from public.commercial_payment_allocations a
    join public.commercial_payments p on p.id=a.payment_id and p.company_id=a.company_id
    where a.company_id=p_company_id and a.invoice_id=v_source_invoice_id
      and p.status not in ('voided','reversed')
  ) then
    raise exception using errcode='55000',message='Void or reverse payment allocations before reversing a credit/debit note';
  end if;

  if exists (
    select 1
    from public.bank_reconciliation_matches m
    join public.journal_entry_lines jl
      on jl.id=m.journal_entry_line_id and jl.company_id=m.company_id
    where m.company_id=p_company_id and m.voided_at is null
      and jl.journal_entry_id=v_note.journal_entry_id
  ) then
    raise exception using errcode='55000',message='Void active bank reconciliation matches before reversing the note';
  end if;

  if p_reversal_date<v_note.note_date then
    raise exception using errcode='22023',message='Reversal date cannot be earlier than the note date';
  end if;
  if not exists (
    select 1 from public.accounting_periods ap
    where ap.id=p_period_id and ap.company_id=p_company_id
      and ap.organization_id=v_note.organization_id
      and ap.status='open' and p_reversal_date between ap.starts_on and ap.ends_on
  ) then
    raise exception using errcode='22023',message='Reversal date must be inside an open accounting period';
  end if;

  perform 1 from public.companies c
    where c.id=p_company_id and c.organization_id=v_note.organization_id
    for update;

  insert into private.commercial_credit_debit_note_reversal_requests(
    organization_id,company_id,note_id,source_invoice_id,original_journal_entry_id,
    requested_by,request_transaction_id
  ) values (
    v_note.organization_id,p_company_id,p_note_id,v_source_invoice_id,v_note.journal_entry_id,
    v_actor,pg_catalog.txid_current()
  );

  select r.entry_id,r.line_count,r.total_debit,r.total_credit
    into v_reversal_id,v_count,v_debit,v_credit
    from private.create_journal_reversal(
      p_company_id,v_note.journal_entry_id,p_period_id,p_reversal_date,
      coalesce(nullif(pg_catalog.btrim(p_description),''),'Commercial credit/debit note reversal - '||p_note_id::text)
    ) r;

  update private.commercial_credit_debit_note_reversal_requests req
    set reversal_journal_entry_id=v_reversal_id
    where req.company_id=p_company_id and req.note_id=p_note_id
      and req.request_transaction_id=pg_catalog.txid_current()
      and req.reversal_journal_entry_id is null;
  if not found then
    raise exception using errcode='40001',message='Credit/debit note reversal request changed concurrently';
  end if;

  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values (
    v_note.organization_id,p_company_id,v_actor,
    'commercial_note.reversal_draft_created','commercial_credit_debit_note',p_note_id,
    pg_catalog.jsonb_build_object('source_invoice_id',v_source_invoice_id,
      'original_journal_entry_id',v_note.journal_entry_id,'reversal_journal_entry_id',v_reversal_id,
      'line_count',v_count,'total',v_debit)
  );

  return query select p_note_id,'reversal_draft_created'::text,v_reversal_id,
    'draft'::text,v_count,v_debit,v_credit;
end;
$function$;
revoke all on function private.create_commercial_credit_debit_note_reversal(uuid,uuid,uuid,date,text) from public,anon,authenticated;
grant execute on function private.create_commercial_credit_debit_note_reversal(uuid,uuid,uuid,date,text) to authenticated;

create or replace function private.apply_commercial_credit_debit_note_reversal()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_request record;
  v_invoice record;
  v_note record;
  v_actor uuid:=auth.uid();
begin
  if new.status<>'posted' or old.status='posted' or new.reversal_of_entry_id is null then
    return new;
  end if;

  select req.* into v_request
    from private.commercial_credit_debit_note_reversal_requests req
    where req.company_id=new.company_id and req.reversal_journal_entry_id=new.id
      and req.posted_at is null
    for update;
  if not found then return new; end if;
  if v_request.original_journal_entry_id is distinct from new.reversal_of_entry_id then
    raise exception using errcode='55000',message='Note reversal journal does not match its authorized original';
  end if;

  select i.* into v_invoice
    from public.commercial_invoices i
    where i.company_id=new.company_id and i.id=v_request.source_invoice_id
    for update;
  if not found or v_invoice.status<>'journal_draft_created' then
    raise exception using errcode='55000',message='Source invoice is no longer eligible for note reversal';
  end if;

  select n.* into v_note
    from public.commercial_credit_debit_notes n
    where n.company_id=new.company_id and n.id=v_request.note_id
    for update;
  if not found or v_note.status<>'journal_draft_created'
     or v_note.journal_entry_id is distinct from v_request.original_journal_entry_id
     or v_note.reversed_at is not null then
    raise exception using errcode='55000',message='Credit/debit note is no longer eligible for reversal';
  end if;

  if exists (
    select 1 from private.commercial_invoice_reversal_requests req
    where req.company_id=new.company_id and req.invoice_id=v_request.source_invoice_id
      and req.reversal_journal_entry_id is not null and req.posted_at is null
  ) or exists (
    select 1 from public.commercial_payment_allocations a
    join public.commercial_payments p on p.id=a.payment_id and p.company_id=a.company_id
    where a.company_id=new.company_id and a.invoice_id=v_request.source_invoice_id
      and p.status not in ('voided','reversed')
  ) or exists (
    select 1
    from public.bank_reconciliation_matches m
    join public.journal_entry_lines jl on jl.id=m.journal_entry_line_id and jl.company_id=m.company_id
    where m.company_id=new.company_id and m.voided_at is null
      and jl.journal_entry_id=v_request.original_journal_entry_id
  ) then
    raise exception using errcode='55000',message='Note dependencies changed while reversal was pending';
  end if;

  perform 1 from public.companies c
    where c.id=new.company_id and c.organization_id=v_request.organization_id
    for update;

  update public.commercial_credit_debit_notes n
    set status='reversed',reversed_at=pg_catalog.now(),reversed_by=v_actor,
        reversal_journal_entry_id=new.id
    where n.id=v_note.id and n.company_id=new.company_id and n.status='journal_draft_created';
  if not found then
    raise exception using errcode='40001',message='Credit/debit note state changed concurrently';
  end if;

  update private.commercial_credit_debit_note_reversal_requests req
    set posted_at=pg_catalog.now()
    where req.id=v_request.id and req.posted_at is null;

  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values (
    v_request.organization_id,new.company_id,v_actor,
    'commercial_note.reversed','commercial_credit_debit_note',v_note.id,
    pg_catalog.jsonb_build_object('source_invoice_id',v_request.source_invoice_id,
      'original_journal_entry_id',v_request.original_journal_entry_id,
      'reversal_journal_entry_id',new.id)
  );
  return new;
end;
$function$;
revoke all on function private.apply_commercial_credit_debit_note_reversal() from public,anon,authenticated;

create trigger commercial_credit_debit_note_reversal_after_journal_post
after update of status on public.journal_entries
for each row
when(new.status='posted' and old.status is distinct from 'posted' and new.reversal_of_entry_id is not null)
execute function private.apply_commercial_credit_debit_note_reversal();

create or replace function private.prevent_commercial_credit_debit_note_reversal_mutation()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
begin
  if old.status='reversed' then
    raise exception using errcode='55000',message='Reversed credit/debit notes are immutable';
  end if;
  if old.status='journal_draft_created' and new.status='reversed' then
    if new.organization_id is distinct from old.organization_id
      or new.company_id is distinct from old.company_id
      or new.source_invoice_id is distinct from old.source_invoice_id
      or new.partner_id is distinct from old.partner_id
      or new.note_type is distinct from old.note_type
      or new.note_number is distinct from old.note_number
      or new.note_date is distinct from old.note_date
      or new.currency is distinct from old.currency
      or new.reason is distinct from old.reason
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
        from private.commercial_credit_debit_note_reversal_requests req
        join public.journal_entries je
          on je.company_id=req.company_id and je.id=req.reversal_journal_entry_id
        where req.company_id=old.company_id and req.note_id=old.id
          and req.reversal_journal_entry_id=new.reversal_journal_entry_id
          and req.posted_at is null and je.status='posted'
          and je.reversal_of_entry_id=req.original_journal_entry_id
      ) then
      raise exception using errcode='55000',message='Credit/debit note reversal metadata requires a verified posted module reversal';
    end if;
    return new;
  end if;
  return new;
end;
$function$;
revoke all on function private.prevent_commercial_credit_debit_note_reversal_mutation() from public,anon,authenticated;

create trigger commercial_credit_debit_note_reversal_immutability
before update on public.commercial_credit_debit_notes
for each row execute function private.prevent_commercial_credit_debit_note_reversal_mutation();

create or replace function public.create_commercial_credit_debit_note_reversal(
  p_company_id uuid,p_note_id uuid,p_period_id uuid,p_reversal_date date,p_description text default null
)
returns table(note_id uuid,status text,reversal_journal_entry_id uuid,journal_status text,
  line_count integer,total_debit numeric,total_credit numeric)
language sql security invoker
set search_path=''
as $function$
  select * from private.create_commercial_credit_debit_note_reversal(
    p_company_id,p_note_id,p_period_id,p_reversal_date,p_description
  );
$function$;
revoke all on function public.create_commercial_credit_debit_note_reversal(uuid,uuid,uuid,date,text) from public,anon,authenticated;
grant execute on function public.create_commercial_credit_debit_note_reversal(uuid,uuid,uuid,date,text) to authenticated;
