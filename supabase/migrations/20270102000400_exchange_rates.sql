-- Foreign currency documents. Documents keep their own currency; the ledger is in the
-- company base currency, so every foreign document needs a rate before approval.
-- (Before this migration foreign amounts reached the ledger unconverted.)
alter table public.commercial_invoices add column exchange_rate numeric(20,10) check (exchange_rate>0);
alter table public.commercial_payments add column exchange_rate numeric(20,10) check (exchange_rate>0);

create table public.company_fx_accounts (
  company_id uuid primary key,
  organization_id uuid not null,
  gain_account_id uuid not null,
  loss_account_id uuid not null,
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,gain_account_id) references public.accounts(company_id,id) on delete restrict,
  foreign key (company_id,loss_account_id) references public.accounts(company_id,id) on delete restrict
);
alter table public.company_fx_accounts enable row level security;
revoke all on public.company_fx_accounts from anon,authenticated;
grant select on public.company_fx_accounts to authenticated;
create policy company_fx_accounts_member_read on public.company_fx_accounts for select to authenticated
  using (exists(select 1 from public.organization_members m
    where m.organization_id=company_fx_accounts.organization_id and m.user_id=(select auth.uid())));

create or replace function private.document_rate(p_company_id uuid,p_currency text,p_rate numeric)
returns numeric language plpgsql stable security definer set search_path=''
as $function$
begin
  if p_currency=(select c.base_currency from public.companies c where c.id=p_company_id) then return 1; end if;
  if p_rate is null then
    raise exception using errcode='22023',message='Set the exchange rate before approval';
  end if;
  return p_rate;
end;
$function$;

-- Converts journal lines; rounding goes to the largest line other than the control account,
-- so the control balance is exactly the document total at the document rate.
create or replace function private.convert_document_lines(p_lines jsonb,p_rate numeric,p_control uuid)
returns jsonb language plpgsql immutable security definer set search_path=''
as $function$
declare v_lines jsonb; v_difference numeric; v_index int; v_side text;
begin
  if p_rate=1 then return p_lines; end if;
  select pg_catalog.jsonb_agg(line||pg_catalog.jsonb_build_object(
      'debit',round((line->>'debit')::numeric*p_rate,4),'credit',round((line->>'credit')::numeric*p_rate,4)) order by n),
    sum(round((line->>'debit')::numeric*p_rate,4)-round((line->>'credit')::numeric*p_rate,4))
    into v_lines,v_difference
    from pg_catalog.jsonb_array_elements(p_lines) with ordinality as x(line,n);
  if v_difference<>0 then
    select n-1,case when (line->>'debit')::numeric>0 then 'debit' else 'credit' end into v_index,v_side
      from pg_catalog.jsonb_array_elements(v_lines) with ordinality as x(line,n)
      where (line->>'account_id')::uuid is distinct from p_control
      order by (line->>'debit')::numeric+(line->>'credit')::numeric desc,n limit 1;
    v_lines:=pg_catalog.jsonb_set(v_lines,array[v_index::text,v_side],pg_catalog.to_jsonb(
      (v_lines->v_index->>v_side)::numeric+case when v_side='debit' then -v_difference else v_difference end));
  end if;
  return v_lines;
end;
$function$;

create or replace function private.guard_document_exchange_rate()
returns trigger language plpgsql security definer set search_path=''
as $function$
begin
  if new.currency is distinct from old.currency then new.exchange_rate:=null; end if;
  if new.exchange_rate is distinct from old.exchange_rate and old.status<>'draft' then
    raise exception using errcode='55000',message='The exchange rate is fixed after draft';
  end if;
  if old.status='draft' and new.status='approved' then
    perform private.document_rate(new.company_id,new.currency,new.exchange_rate);
  end if;
  return new;
end;
$function$;
create trigger guard_invoice_exchange_rate before update on public.commercial_invoices
  for each row execute function private.guard_document_exchange_rate();
create trigger guard_payment_exchange_rate before update on public.commercial_payments
  for each row execute function private.guard_document_exchange_rate();

create or replace function private.set_document_exchange_rate(p_company_id uuid,p_kind text,p_document_id uuid,p_rate numeric)
returns numeric language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_status text; v_currency text; v_base text;
begin
  select c.organization_id,c.base_currency into v_org,v_base from public.companies c where c.id=p_company_id;
  if v_org is null or v_actor is null or not exists(select 1 from public.organization_members m
    where m.organization_id=v_org and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;
  if p_kind='invoice' then
    select i.status,i.currency into v_status,v_currency from public.commercial_invoices i
      where i.id=p_document_id and i.company_id=p_company_id for update;
  elsif p_kind='payment' then
    select p.status,p.currency into v_status,v_currency from public.commercial_payments p
      where p.id=p_document_id and p.company_id=p_company_id for update;
  end if;
  if v_status is distinct from 'draft' or v_currency=v_base then
    raise exception using errcode='22023',message='Only draft foreign currency documents take a rate';
  end if;
  if p_rate is null or p_rate<=0 or p_rate>=1000000 or p_rate<>round(p_rate,10) then
    raise exception using errcode='22023',message='Invalid exchange rate';
  end if;
  if p_kind='invoice' then
    update public.commercial_invoices set exchange_rate=p_rate where id=p_document_id;
  else
    update public.commercial_payments set exchange_rate=p_rate where id=p_document_id;
  end if;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_org,p_company_id,v_actor,'document.exchange_rate_set','commercial_'||p_kind,p_document_id,
    pg_catalog.jsonb_build_object('rate',p_rate,'currency',v_currency));
  return p_rate;
end;
$function$;

create or replace function private.set_company_fx_accounts(p_company_id uuid,p_gain_account_id uuid,p_loss_account_id uuid)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid;
begin
  select c.organization_id into v_org from public.companies c where c.id=p_company_id;
  if v_org is null or v_actor is null or not exists(select 1 from public.organization_members m
    where m.organization_id=v_org and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;
  if not exists(select 1 from public.accounts a where a.id=p_gain_account_id and a.company_id=p_company_id
      and a.is_active and a.account_type='revenue')
    or not exists(select 1 from public.accounts a where a.id=p_loss_account_id and a.company_id=p_company_id
      and a.is_active and a.account_type='expense') then
    raise exception using errcode='22023',message='Exchange gain must be a revenue account and loss an expense account';
  end if;
  insert into public.company_fx_accounts(company_id,organization_id,gain_account_id,loss_account_id)
  values(p_company_id,v_org,p_gain_account_id,p_loss_account_id)
  on conflict (company_id) do update set gain_account_id=excluded.gain_account_id,loss_account_id=excluded.loss_account_id;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id)
  values(v_org,p_company_id,v_actor,'company.fx_accounts_set','company',p_company_id);
  return p_company_id;
end;
$function$;

create or replace function public.set_document_exchange_rate(p_company_id uuid,p_kind text,p_document_id uuid,p_rate numeric)
returns numeric language sql security invoker set search_path=''
as $function$ select private.set_document_exchange_rate($1,$2,$3,$4); $function$;
create or replace function public.set_company_fx_accounts(p_company_id uuid,p_gain_account_id uuid,p_loss_account_id uuid)
returns uuid language sql security invoker set search_path=''
as $function$ select private.set_company_fx_accounts($1,$2,$3); $function$;

do $grants$
declare f text;
begin
  foreach f in array array['private.document_rate(uuid,text,numeric)','private.convert_document_lines(jsonb,numeric,uuid)',
    'private.guard_document_exchange_rate()','private.set_document_exchange_rate(uuid,text,uuid,numeric)',
    'private.set_company_fx_accounts(uuid,uuid,uuid)','public.set_document_exchange_rate(uuid,text,uuid,numeric)',
    'public.set_company_fx_accounts(uuid,uuid,uuid)'] loop
    execute 'revoke all on function '||f||' from public,anon,authenticated';
  end loop;
  foreach f in array array['private.set_document_exchange_rate(uuid,text,uuid,numeric)',
    'private.set_company_fx_accounts(uuid,uuid,uuid)','public.set_document_exchange_rate(uuid,text,uuid,numeric)',
    'public.set_company_fx_accounts(uuid,uuid,uuid)'] loop
    execute 'grant execute on function '||f||' to authenticated';
  end loop;
end $grants$;

CREATE OR REPLACE FUNCTION private.create_commercial_invoice_journal_draft(p_company_id uuid, p_invoice_id uuid)
 RETURNS TABLE(invoice_id uuid, journal_entry_id uuid, status text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_actor uuid:=auth.uid(); v_org uuid; v_partner_id uuid; v_type text;
 v_date date; v_number text; v_total numeric; v_period_id uuid;
 v_receivable uuid; v_payable uuid; v_journal_id uuid; v_lines jsonb; v_role text;
begin
 if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
 select i.organization_id,i.partner_id,i.document_type,i.document_date,i.document_number,
  i.total_amount,bp.receivable_account_id,bp.payable_account_id
  into v_org,v_partner_id,v_type,v_date,v_number,v_total,v_receivable,v_payable
  from public.commercial_invoices i join public.business_partners bp
   on bp.id=i.partner_id and bp.company_id=i.company_id
  where i.id=p_invoice_id and i.company_id=p_company_id and i.status='approved'
   and i.journal_entry_id is null and bp.is_active for update of i,bp;
 if v_org is null then raise exception using errcode='22023',message='Approved invoice without a journal draft was not found'; end if;
 if exists(select 1 from public.company_tax_codes tc where tc.company_id=p_company_id)
  and not exists(select 1 from public.commercial_invoices i where i.id=p_invoice_id
   and i.tax_calculated_at is not null and not exists(select 1 from public.commercial_invoice_lines l
    where l.invoice_id=i.id and l.tax_code_id is null)) then
  raise exception using errcode='22023',message='Invoice tax calculation is incomplete';
 end if;
 select m.role into v_role from public.organization_members m where m.organization_id=v_org and m.user_id=v_actor;
 if v_role is null or v_role not in ('owner','admin','accountant') then
  raise exception using errcode='42501',message='Accounting access required to create journal draft';
 end if;
 if v_type='sales_invoice' and (v_receivable is null or not exists(select 1 from public.accounts a
  where a.id=v_receivable and a.company_id=p_company_id and a.organization_id=v_org
   and a.account_type='asset' and a.is_active)) then
  raise exception using errcode='22023',message='Customer receivable control account is missing or inactive';
 end if;
 if v_type='purchase_bill' and (v_payable is null or not exists(select 1 from public.accounts a
  where a.id=v_payable and a.company_id=p_company_id and a.organization_id=v_org
   and a.account_type='liability' and a.is_active)) then
  raise exception using errcode='22023',message='Supplier payable control account is missing or inactive';
 end if;
 select ap.id into v_period_id from public.accounting_periods ap
  where ap.company_id=p_company_id and ap.organization_id=v_org and ap.status='open'
   and v_date between ap.starts_on and ap.ends_on order by ap.starts_on desc limit 1;
 if v_period_id is null then raise exception using errcode='22023',message='Invoice date is not inside an open accounting period'; end if;
 if v_type='sales_invoice' then
  select pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
    'account_id',v_receivable,'description','Accounts receivable - '||v_number,'debit',v_total,'credit',0))
   || coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'account_id',l.account_id,'description',l.description,'debit',0,'credit',l.line_total)
      order by l.line_number) from public.commercial_invoice_lines l
      where l.invoice_id=p_invoice_id and l.company_id=p_company_id),'[]'::jsonb)
   || coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'account_id',t.tax_account_id,'description','Output tax - '||v_number,'debit',0,'credit',t.tax_amount))
      from (select l.tax_account_id,sum(l.tax_amount) tax_amount
       from public.commercial_invoice_lines l where l.invoice_id=p_invoice_id
        and l.company_id=p_company_id and l.tax_amount>0 group by l.tax_account_id) t),'[]'::jsonb)
   into v_lines;
 else
  select coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'account_id',l.account_id,'description',l.description,'debit',l.line_total,'credit',0)
      order by l.line_number) from public.commercial_invoice_lines l
      where l.invoice_id=p_invoice_id and l.company_id=p_company_id),'[]'::jsonb)
   || coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'account_id',t.tax_account_id,'description','Input tax - '||v_number,'debit',t.tax_amount,'credit',0))
      from (select l.tax_account_id,sum(l.tax_amount) tax_amount
       from public.commercial_invoice_lines l where l.invoice_id=p_invoice_id
        and l.company_id=p_company_id and l.tax_amount>0 group by l.tax_account_id) t),'[]'::jsonb)
   || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'account_id',v_payable,'description','Accounts payable - '||v_number,'debit',0,'credit',v_total))
   into v_lines;
 end if;
 v_lines:=private.convert_document_lines(v_lines,(select private.document_rate(p_company_id,i.currency,i.exchange_rate)
   from public.commercial_invoices i where i.id=p_invoice_id),case when v_type='sales_invoice' then v_receivable else v_payable end);
 select d.entry_id into v_journal_id from public.create_journal_draft(
  v_org,p_company_id,v_period_id,v_date,
  case when v_type='sales_invoice' then 'Sales invoice ' else 'Purchase bill ' end||v_number,v_lines) d;
 if v_journal_id is null then raise exception using errcode='22023',message='Journal draft creation could not be confirmed'; end if;
 update public.commercial_invoices i set status='journal_draft_created',journal_entry_id=v_journal_id
  where i.id=p_invoice_id and i.company_id=p_company_id and i.status='approved' and i.journal_entry_id is null;
 if not found then raise exception using errcode='40001',message='Invoice state changed during journal creation'; end if;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(v_org,p_company_id,v_actor,'commercial_invoice.journal_draft_created','commercial_invoice',p_invoice_id,
  pg_catalog.jsonb_build_object('journal_entry_id',v_journal_id,'tax_included',true));
 return query select p_invoice_id,v_journal_id,'journal_draft_created'::text;
end;
$function$;

CREATE OR REPLACE FUNCTION private.create_commercial_credit_debit_note_journal_draft(p_company_id uuid, p_note_id uuid)
 RETURNS TABLE(note_id uuid, journal_entry_id uuid, status text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  v_lines:=private.convert_document_lines(v_lines,(select private.document_rate(p_company_id,i.currency,i.exchange_rate)
    from public.commercial_invoices i where i.id=v_source),case when v_type like 'sales%' then v_receivable else v_payable end);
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

CREATE OR REPLACE FUNCTION private.create_commercial_payment_journal_draft(p_company_id uuid, p_payment_id uuid)
 RETURNS TABLE(payment_id uuid, journal_entry_id uuid, status text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_actor uuid:=auth.uid(); v_org uuid; v_partner uuid; v_type text; v_date date;
  v_number text; v_amount numeric; v_currency text; v_cash_account uuid;
  v_receivable uuid; v_payable uuid; v_period uuid; v_journal uuid; v_role text;
  v_allocated numeric; v_lines jsonb; v_account uuid;
  v_rate numeric; v_cash numeric; v_settled numeric; v_difference numeric; v_fx_account uuid; v_control uuid;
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
  -- Foreign currency: cash at the payment rate, the balance at each invoice's rate.
  select private.document_rate(p_company_id,p.currency,p.exchange_rate) into v_rate
    from public.commercial_payments p where p.id=p_payment_id;
  if v_currency<>(select c.base_currency from public.companies c where c.id=p_company_id) then
    select sum(round(a.amount*private.document_rate(p_company_id,i.currency,i.exchange_rate),4)) into v_settled
      from public.commercial_payment_allocations a
      join public.commercial_invoices i on i.id=a.invoice_id and i.company_id=a.company_id
      where a.payment_id=p_payment_id and a.company_id=p_company_id;
    v_cash:=round(v_amount*v_rate,4);
    v_control:=case when v_type='customer_receipt' then v_receivable else v_payable end;
    -- Positive means the base currency moved more than the balance it settles.
    v_difference:=v_cash-v_settled;
    if v_type='customer_receipt' then
      v_lines:=pg_catalog.jsonb_build_array(
        pg_catalog.jsonb_build_object('account_id',v_cash_account,'description','Customer receipt - '||v_number,'debit',v_cash,'credit',0),
        pg_catalog.jsonb_build_object('account_id',v_control,'description','Receivables settled - '||v_number,'debit',0,'credit',v_settled));
    else
      v_lines:=pg_catalog.jsonb_build_array(
        pg_catalog.jsonb_build_object('account_id',v_control,'description','Payables settled - '||v_number,'debit',v_settled,'credit',0),
        pg_catalog.jsonb_build_object('account_id',v_cash_account,'description','Supplier payment - '||v_number,'debit',0,'credit',v_cash));
    end if;
    if v_difference<>0 then
      -- A receipt above the balance is a gain; a payment above the balance is a loss.
      select case when (v_type='customer_receipt')=(v_difference>0) then f.gain_account_id else f.loss_account_id end
        into v_fx_account from public.company_fx_accounts f
        join public.accounts a on a.company_id=f.company_id and a.is_active
          and a.id=case when (v_type='customer_receipt')=(v_difference>0) then f.gain_account_id else f.loss_account_id end
        where f.company_id=p_company_id;
      if v_fx_account is null then
        raise exception using errcode='22023',message='Set the exchange gain and loss accounts first';
      end if;
      v_lines:=v_lines||pg_catalog.jsonb_build_object('account_id',v_fx_account,'description','Exchange difference - '||v_number,
        'debit',case when (v_type='customer_receipt')=(v_difference>0) then 0 else abs(v_difference) end,
        'credit',case when (v_type='customer_receipt')=(v_difference>0) then abs(v_difference) else 0 end);
    end if;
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

create or replace function public.get_foreign_currency_drafts(p_company_id uuid)
returns table(kind text,document_id uuid,document_number text,document_date date,currency text,amount numeric,
  exchange_rate numeric,base_currency text)
language sql stable security invoker set search_path=''
as $function$
  select * from (
    select 'invoice'::text,i.id,i.document_number,i.document_date,i.currency::text,i.total_amount,i.exchange_rate,c.base_currency::text
      from public.commercial_invoices i join public.companies c on c.id=i.company_id
      where i.company_id=$1 and i.status='draft' and i.currency<>c.base_currency
    union all
    select 'payment'::text,p.id,p.payment_number,p.payment_date,p.currency::text,p.amount,p.exchange_rate,c.base_currency::text
      from public.commercial_payments p join public.companies c on c.id=p.company_id
      where p.company_id=$1 and p.status='draft' and p.currency<>c.base_currency
  ) d order by 4 desc,3 limit 200;
$function$;
revoke all on function public.get_foreign_currency_drafts(uuid) from public,anon,authenticated;
grant execute on function public.get_foreign_currency_drafts(uuid) to authenticated;
