-- Audited, atomic editing for unapproved commercial invoice drafts.
-- Approved, voided, or journal-linked documents are immutable through this workflow.
create or replace function private.update_commercial_invoice_draft(
  p_organization_id uuid,
  p_company_id uuid,
  p_invoice_id uuid,
  p_partner_id uuid,
  p_document_number text,
  p_document_date date,
  p_due_date date,
  p_currency text,
  p_lines jsonb,
  p_external_reference text default null,
  p_notes text default null
)
returns table(invoice_id uuid,status text,total_amount numeric,line_count integer)
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_role text;
  v_invoice public.commercial_invoices%rowtype;
  v_partner public.business_partners%rowtype;
  v_line jsonb;
  v_account_id uuid;
  v_account_type text;
  v_quantity numeric;
  v_unit_price numeric;
  v_line_total numeric;
  v_total numeric:=0;
  v_count integer:=0;
  v_number text:=pg_catalog.btrim(p_document_number);
  v_currency text:=pg_catalog.upper(pg_catalog.btrim(p_currency));
  v_old jsonb;
begin
  if v_actor is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;
  select m.role into v_role from public.organization_members m
    where m.organization_id=p_organization_id and m.user_id=v_actor;
  if v_role is null or v_role not in ('owner','admin','accountant') then
    raise exception using errcode='42501',message='Accounting member access required';
  end if;
  select i.* into v_invoice from public.commercial_invoices i
    where i.id=p_invoice_id and i.company_id=p_company_id
      and i.organization_id=p_organization_id
    for update;
  if not found then
    raise exception using errcode='P0002',message='Commercial invoice not found';
  end if;
  if v_invoice.status<>'draft' or v_invoice.approved_at is not null
    or v_invoice.journal_entry_id is not null or v_invoice.voided_at is not null then
    raise exception using errcode='22023',message='Only unapproved, unlinked draft invoices can be edited';
  end if;
  if not exists(select 1 from public.companies c
    where c.id=p_company_id and c.organization_id=p_organization_id) then
    raise exception using errcode='42501',message='Company does not belong to organization';
  end if;
  select bp.* into v_partner from public.business_partners bp
    where bp.id=p_partner_id and bp.company_id=p_company_id
      and bp.organization_id=p_organization_id and bp.is_active
    for key share;
  if not found then
    raise exception using errcode='22023',message='Active business partner is unavailable';
  end if;
  if (v_invoice.document_type='sales_invoice' and v_partner.partner_type not in ('customer','both'))
    or (v_invoice.document_type='purchase_bill' and v_partner.partner_type not in ('supplier','both')) then
    raise exception using errcode='22023',message='Partner type does not match document type';
  end if;
  if v_number is null or length(v_number) not between 1 and 80 then
    raise exception using errcode='22023',message='Document number is required';
  end if;
  if p_document_date is null or (p_due_date is not null and p_due_date<p_document_date) then
    raise exception using errcode='22023',message='Invalid document dates';
  end if;
  if v_currency is null or v_currency !~ '^[A-Z]{3}$' or v_currency<>v_partner.currency then
    raise exception using errcode='22023',message='Document currency must match the partner currency';
  end if;
  if p_external_reference is not null and length(p_external_reference)>120 then
    raise exception using errcode='22023',message='External reference is too long';
  end if;
  if p_notes is not null and length(p_notes)>2000 then
    raise exception using errcode='22023',message='Notes are too long';
  end if;
  if p_lines is null or pg_catalog.jsonb_typeof(p_lines)<>'array'
    or pg_catalog.jsonb_array_length(p_lines)<1 or pg_catalog.jsonb_array_length(p_lines)>200 then
    raise exception using errcode='22023',message='Document must contain between 1 and 200 lines';
  end if;

  for v_line in select value from pg_catalog.jsonb_array_elements(p_lines)
  loop
    begin
      v_account_id:=(v_line->>'account_id')::uuid;
      v_quantity:=(v_line->>'quantity')::numeric;
      v_unit_price:=(v_line->>'unit_price')::numeric;
      v_line_total:=(v_line->>'line_total')::numeric;
    exception when others then
      raise exception using errcode='22023',message='Invalid commercial invoice line data';
    end;
    if v_quantity is null or v_unit_price is null or v_line_total is null
      or v_quantity<=0 or v_unit_price<0
      or v_quantity<>round(v_quantity,4) or v_unit_price<>round(v_unit_price,4)
      or v_line_total<>round(v_quantity*v_unit_price,4) or v_line_total<=0
      or length(pg_catalog.btrim(coalesce(v_line->>'description',''))) not between 1 and 500 then
      raise exception using errcode='22023',message='Invalid quantity, price, description, or line total';
    end if;
    select a.account_type into v_account_type from public.accounts a
      where a.id=v_account_id and a.company_id=p_company_id
        and a.organization_id=p_organization_id and a.is_active;
    if not found then
      raise exception using errcode='22023',message='Line account is unavailable or inactive';
    end if;
    if (v_invoice.document_type='sales_invoice' and v_account_type<>'revenue')
      or (v_invoice.document_type='purchase_bill' and v_account_type not in ('expense','asset')) then
      raise exception using errcode='22023',message='Line account type does not match document type';
    end if;
    v_total:=v_total+v_line_total;
    v_count:=v_count+1;
  end loop;
  if v_total<=0 or v_total>9999999999999999.9999 then
    raise exception using errcode='22023',message='Commercial document total is outside supported range';
  end if;

  select pg_catalog.jsonb_build_object(
    'partner_id',v_invoice.partner_id,'document_number',v_invoice.document_number,
    'document_date',v_invoice.document_date,'due_date',v_invoice.due_date,
    'currency',v_invoice.currency,'external_reference',v_invoice.external_reference,
    'notes',v_invoice.notes,'total_amount',v_invoice.total_amount,
    'lines',(select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'account_id',l.account_id,'description',l.description,'quantity',l.quantity,
      'unit_price',l.unit_price,'line_total',l.line_total) order by l.line_number),'[]'::jsonb)
      from public.commercial_invoice_lines l where l.invoice_id=v_invoice.id)
  ) into v_old;

  update public.commercial_invoices i set
    partner_id=p_partner_id,document_number=v_number,document_date=p_document_date,
    due_date=p_due_date,currency=v_currency,
    external_reference=nullif(pg_catalog.btrim(p_external_reference),''),
    notes=nullif(pg_catalog.btrim(p_notes),''),total_amount=v_total
    where i.id=p_invoice_id and i.company_id=p_company_id and i.status='draft';

  delete from public.commercial_invoice_lines l
    where l.invoice_id=p_invoice_id and l.company_id=p_company_id;
  v_count:=0;
  for v_line in select value from pg_catalog.jsonb_array_elements(p_lines)
  loop
    v_count:=v_count+1;
    insert into public.commercial_invoice_lines(
      organization_id,company_id,invoice_id,line_number,account_id,description,
      quantity,unit_price,line_total
    ) values (
      p_organization_id,p_company_id,p_invoice_id,v_count,
      (v_line->>'account_id')::uuid,pg_catalog.btrim(v_line->>'description'),
      (v_line->>'quantity')::numeric,(v_line->>'unit_price')::numeric,
      (v_line->>'line_total')::numeric
    );
  end loop;

  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values (
    p_organization_id,p_company_id,v_actor,'commercial_invoice.draft_updated',
    'commercial_invoice',p_invoice_id,
    pg_catalog.jsonb_build_object(
      'before',v_old,
      'after',pg_catalog.jsonb_build_object(
        'partner_id',p_partner_id,'document_number',v_number,
        'document_date',p_document_date,'due_date',p_due_date,
        'currency',v_currency,'external_reference',nullif(pg_catalog.btrim(p_external_reference),''),
        'notes',nullif(pg_catalog.btrim(p_notes),''),'total_amount',v_total,
        'line_count',v_count,'lines',p_lines
      )
    )
  );
  return query select p_invoice_id,'draft'::text,v_total,v_count;
end;
$function$;

revoke all on function private.update_commercial_invoice_draft(uuid,uuid,uuid,uuid,text,date,date,text,jsonb,text,text)
  from public,anon,authenticated;
grant execute on function private.update_commercial_invoice_draft(uuid,uuid,uuid,uuid,text,date,date,text,jsonb,text,text)
  to authenticated;

create or replace function public.update_commercial_invoice_draft(
  p_organization_id uuid,p_company_id uuid,p_invoice_id uuid,p_partner_id uuid,
  p_document_number text,p_document_date date,p_due_date date,p_currency text,
  p_lines jsonb,p_external_reference text default null,p_notes text default null
)
returns table(invoice_id uuid,status text,total_amount numeric,line_count integer)
language sql
security invoker
set search_path=''
as $function$
  select * from private.update_commercial_invoice_draft(
    p_organization_id,p_company_id,p_invoice_id,p_partner_id,p_document_number,
    p_document_date,p_due_date,p_currency,p_lines,p_external_reference,p_notes
  );
$function$;
revoke all on function public.update_commercial_invoice_draft(uuid,uuid,uuid,uuid,text,date,date,text,jsonb,text,text)
  from public,anon,authenticated;
grant execute on function public.update_commercial_invoice_draft(uuid,uuid,uuid,uuid,text,date,date,text,jsonb,text,text)
  to authenticated;
