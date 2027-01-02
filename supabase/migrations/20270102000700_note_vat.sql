-- Credit and debit notes carry VAT, taken from the tax treatment of the source invoice.
alter table public.commercial_credit_debit_notes
  add column tax_total_amount numeric(20,4) not null default 0;
alter table public.commercial_credit_debit_note_lines
  add column tax_code_id uuid references public.company_tax_codes(id) on delete restrict,
  add column tax_code_snapshot text,
  add column tax_category_snapshot text,
  add column tax_rate_percent numeric(9,6) not null default 0,
  add column tax_amount numeric(20,4) not null default 0,
  add column tax_account_id uuid,
  add constraint commercial_note_lines_tax_account_fk
    foreign key (company_id,tax_account_id) references public.accounts(company_id,id) on delete restrict;

-- One tax code of the source invoice is applied to every line of a draft note.
create or replace function private.apply_commercial_note_tax(p_company_id uuid,p_note_id uuid,p_tax_code_id uuid)
returns numeric language plpgsql security definer set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid(); v_note public.commercial_credit_debit_notes%rowtype;
  v_source public.commercial_invoices%rowtype; v_tax public.commercial_invoice_lines%rowtype;
  v_tax_total numeric; v_total numeric; v_used numeric;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select n.* into v_note from public.commercial_credit_debit_notes n
    where n.id=p_note_id and n.company_id=p_company_id for update;
  if not found or not exists(select 1 from public.organization_members m where m.organization_id=v_note.organization_id
    and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;
  if v_note.status<>'draft' then raise exception using errcode='22023',message='Tax can only be applied to a draft note'; end if;
  select i.* into v_source from public.commercial_invoices i
    where i.id=v_note.source_invoice_id and i.company_id=p_company_id for update;
  select l.* into v_tax from public.commercial_invoice_lines l
    where l.invoice_id=v_source.id and l.company_id=p_company_id and l.tax_code_id=p_tax_code_id
    order by l.line_number limit 1;
  if not found then raise exception using errcode='22023',message='The tax code was not used on the source invoice'; end if;
  update public.commercial_credit_debit_note_lines l set
    tax_code_id=v_tax.tax_code_id,tax_code_snapshot=v_tax.tax_code_snapshot,
    tax_category_snapshot=v_tax.tax_category_snapshot,tax_rate_percent=v_tax.tax_rate_percent,
    tax_account_id=v_tax.tax_account_id,tax_amount=pg_catalog.round(l.line_total*v_tax.tax_rate_percent/100,4)
    where l.note_id=p_note_id and l.company_id=p_company_id;
  select sum(l.tax_amount),sum(l.line_total+l.tax_amount) into v_tax_total,v_total
    from public.commercial_credit_debit_note_lines l where l.note_id=p_note_id and l.company_id=p_company_id;
  if v_note.note_type like '%credit_note' then
    select coalesce((select sum(n.total_amount) from public.commercial_credit_debit_notes n
        where n.source_invoice_id=v_source.id and n.company_id=p_company_id and n.id<>p_note_id
          and n.note_type like '%credit_note' and n.status<>'voided'),0)
      +coalesce((select sum(a.amount) from public.commercial_payment_allocations a
        join public.commercial_payments p on p.id=a.payment_id and p.company_id=a.company_id
        where a.invoice_id=v_source.id and a.company_id=p_company_id and p.status<>'voided'),0) into v_used;
    if v_used+v_total>v_source.total_amount then
      raise exception using errcode='22023',message='Credit note plus payment allocations cannot exceed the source invoice amount';
    end if;
  end if;
  update public.commercial_credit_debit_notes n set tax_total_amount=v_tax_total,total_amount=v_total
    where n.id=p_note_id and n.company_id=p_company_id;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_note.organization_id,p_company_id,v_actor,'commercial_note.tax_calculated','commercial_credit_debit_note',p_note_id,
    pg_catalog.jsonb_build_object('tax_code_id',p_tax_code_id,'tax_total_amount',v_tax_total));
  return v_tax_total;
end;
$function$;
create or replace function public.apply_commercial_note_tax(p_company_id uuid,p_note_id uuid,p_tax_code_id uuid)
returns numeric language sql security invoker set search_path=''
as $function$ select private.apply_commercial_note_tax($1,$2,$3); $function$;
revoke all on function private.apply_commercial_note_tax(uuid,uuid,uuid),public.apply_commercial_note_tax(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function private.apply_commercial_note_tax(uuid,uuid,uuid),public.apply_commercial_note_tax(uuid,uuid,uuid) to authenticated;

-- A note against a taxed invoice cannot be approved without its tax.
create or replace function private.require_commercial_note_tax()
returns trigger language plpgsql security definer set search_path=''
as $function$
begin
  if old.status='draft' and new.status='approved'
    and exists(select 1 from public.commercial_invoice_lines l
      where l.invoice_id=new.source_invoice_id and l.company_id=new.company_id and l.tax_code_id is not null)
    and exists(select 1 from public.commercial_credit_debit_note_lines l
      where l.note_id=new.id and l.company_id=new.company_id and l.tax_code_id is null) then
    raise exception using errcode='22023',message='Apply the note tax before approval';
  end if;
  return new;
end;
$function$;
revoke all on function private.require_commercial_note_tax() from public,anon,authenticated;
create trigger commercial_note_require_tax
  before update of status on public.commercial_credit_debit_notes
  for each row execute function private.require_commercial_note_tax();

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
  v_lines:=v_lines||coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'account_id',t.tax_account_id,'description','Tax - '||v_number,
      'debit',case when v_type in ('sales_credit_note','purchase_debit_note') then t.tax_amount else 0 end,
      'credit',case when v_type in ('sales_debit_note','purchase_credit_note') then t.tax_amount else 0 end))
    from (select l.tax_account_id,sum(l.tax_amount) as tax_amount from public.commercial_credit_debit_note_lines l
      where l.note_id=p_note_id and l.company_id=p_company_id and l.tax_amount>0 group by l.tax_account_id) t),'[]'::jsonb);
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

create or replace function public.get_vat_report(p_company_id uuid,p_from date,p_to date)
returns jsonb language sql stable security invoker set search_path=''
as $function$
with entries as (
  -- Invoice journals count positively; posted reversals count negatively in their own period.
  select i.id as invoice_id,i.document_type,i.exchange_rate,1 as sign
  from public.commercial_invoices i
  join public.journal_entries je on je.id=i.journal_entry_id and je.company_id=i.company_id
  where i.company_id=p_company_id and je.status in ('posted','reversed') and je.entry_date between p_from and p_to
  union all
  select i.id,i.document_type,i.exchange_rate,-1
  from public.commercial_invoices i
  join public.journal_entries r on r.reversal_of_entry_id=i.journal_entry_id and r.company_id=i.company_id
  where i.company_id=p_company_id and r.status in ('posted','reversed') and r.entry_date between p_from and p_to
), note_entries as (
  select n.id as note_id,n.note_type,i.exchange_rate,x.sign
  from public.commercial_credit_debit_notes n
  join public.commercial_invoices i on i.id=n.source_invoice_id and i.company_id=n.company_id
  join lateral (
    select 1 as sign from public.journal_entries je
     where je.id=n.journal_entry_id and je.company_id=n.company_id
       and je.status in ('posted','reversed') and je.entry_date between p_from and p_to
    union all
    select -1 from public.journal_entries r
     where r.reversal_of_entry_id=n.journal_entry_id and r.company_id=n.company_id
       and r.status in ('posted','reversed') and r.entry_date between p_from and p_to
  ) x on true
  where n.company_id=p_company_id
), document_lines as (
  select case when e.document_type='sales_invoice' then 'output' else 'input' end as direction,
    l.tax_code_snapshot as code,l.tax_category_snapshot as category,l.tax_rate_percent as rate,
    e.sign*round(l.line_total*coalesce(e.exchange_rate,1),4) as base_amount,
    e.sign*round(l.tax_amount*coalesce(e.exchange_rate,1),4) as tax_amount
  from entries e
  join public.commercial_invoice_lines l on l.invoice_id=e.invoice_id and l.company_id=p_company_id
  union all
  -- Credit notes reduce the figures of their side; debit notes increase them.
  select case when e.note_type like 'sales%' then 'output' else 'input' end,
    l.tax_code_snapshot,l.tax_category_snapshot,l.tax_rate_percent,
    e.sign*(case when e.note_type like '%credit_note' then -1 else 1 end)*round(l.line_total*coalesce(e.exchange_rate,1),4),
    e.sign*(case when e.note_type like '%credit_note' then -1 else 1 end)*round(l.tax_amount*coalesce(e.exchange_rate,1),4)
  from note_entries e
  join public.commercial_credit_debit_note_lines l on l.note_id=e.note_id and l.company_id=p_company_id
), invoice_lines as (
  select direction,code,category,rate,sum(base_amount) as base_amount,sum(tax_amount) as tax_amount
  from document_lines group by 1,2,3,4
), tax_accounts as (
  select output_tax_account_id as account_id,'output' as direction from public.company_tax_codes
   where company_id=p_company_id and output_tax_account_id is not null
  union
  select input_tax_account_id,'input' from public.company_tax_codes
   where company_id=p_company_id and input_tax_account_id is not null
), ledger as (
  select t.direction,
    sum(case when t.direction='output' then l.credit-l.debit else l.debit-l.credit end) as amount
  from tax_accounts t
  join public.journal_entry_lines l on l.account_id=t.account_id and l.company_id=p_company_id
  join public.journal_entries je on je.id=l.journal_entry_id and je.company_id=p_company_id
  where je.status in ('posted','reversed') and je.entry_date between p_from and p_to
  group by t.direction
)
select pg_catalog.jsonb_build_object(
  'lines',coalesce((select pg_catalog.jsonb_agg(pg_catalog.to_jsonb(x) order by x.direction desc,x.code)
    from invoice_lines x),'[]'::jsonb),
  'output_tax',coalesce((select sum(tax_amount) from invoice_lines where direction='output'),0),
  'input_tax',coalesce((select sum(tax_amount) from invoice_lines where direction='input'),0),
  'ledger_output_tax',coalesce((select amount from ledger where direction='output'),0),
  'ledger_input_tax',coalesce((select amount from ledger where direction='input'),0),
  'notes',coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'note_number',n.note_number,'note_type',n.note_type,'note_date',n.note_date,
      'total_amount',n.total_amount,'currency',n.currency) order by n.note_date,n.note_number)
    from public.commercial_credit_debit_notes n
    join public.journal_entries je on je.id=n.journal_entry_id and je.company_id=n.company_id
    where n.company_id=p_company_id and je.status in ('posted','reversed')
      and je.entry_date between p_from and p_to
      and not exists(select 1 from public.commercial_credit_debit_note_lines l
        where l.note_id=n.id and l.company_id=n.company_id and l.tax_code_id is not null)),'[]'::jsonb)
);
$function$;
