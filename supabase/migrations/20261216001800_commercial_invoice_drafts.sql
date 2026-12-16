-- Sales invoice and purchase bill draft foundation.
-- No tax calculation, receivable/payable settlement, approval, or journal posting is performed here.
create table if not exists public.commercial_invoices (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  partner_id uuid not null,
  document_type text not null check (document_type in ('sales_invoice','purchase_bill')),
  document_number text not null check (length(btrim(document_number)) between 1 and 80),
  document_date date not null,
  due_date date,
  currency char(3) not null check (currency ~ '^[A-Z]{3}$'),
  external_reference text,
  notes text,
  status text not null default 'draft' check (status in ('draft')),
  total_amount numeric(20,4) not null check (total_amount > 0),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (company_id,id),
  unique (company_id,document_type,document_number),
  foreign key (organization_id,company_id)
    references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,partner_id)
    references public.business_partners(company_id,id) on delete restrict,
  check (due_date is null or due_date >= document_date),
  check (external_reference is null or length(external_reference) <= 120),
  check (notes is null or length(notes) <= 2000)
);

create table if not exists public.commercial_invoice_lines (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  invoice_id uuid not null,
  line_number integer not null check (line_number > 0),
  account_id uuid not null,
  description text not null check (length(btrim(description)) between 1 and 500),
  quantity numeric(20,4) not null check (quantity > 0),
  unit_price numeric(20,4) not null check (unit_price >= 0),
  line_total numeric(20,4) not null check (line_total > 0),
  created_at timestamptz not null default now(),
  unique(invoice_id,line_number),
  foreign key (organization_id,company_id)
    references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,invoice_id)
    references public.commercial_invoices(company_id,id) on delete restrict,
  foreign key (company_id,account_id)
    references public.accounts(company_id,id) on delete restrict,
  check (line_total = round(quantity * unit_price,4))
);

create index if not exists commercial_invoices_company_date_idx
  on public.commercial_invoices(company_id,document_date desc);
create index if not exists commercial_invoices_org_status_idx
  on public.commercial_invoices(organization_id,status,document_type);
create index if not exists commercial_invoice_lines_invoice_idx
  on public.commercial_invoice_lines(company_id,invoice_id,line_number);

alter table public.commercial_invoices enable row level security;
alter table public.commercial_invoice_lines enable row level security;

create policy members_read_commercial_invoices
  on public.commercial_invoices for select to authenticated
  using (exists (
    select 1 from public.organization_members m
    where m.organization_id=commercial_invoices.organization_id
      and m.user_id=(select auth.uid())
  ));
create policy members_read_commercial_invoice_lines
  on public.commercial_invoice_lines for select to authenticated
  using (exists (
    select 1 from public.organization_members m
    where m.organization_id=commercial_invoice_lines.organization_id
      and m.user_id=(select auth.uid())
  ));

revoke all on public.commercial_invoices,public.commercial_invoice_lines from anon,authenticated;
grant select on public.commercial_invoices,public.commercial_invoice_lines to authenticated;
revoke all on public.commercial_invoices,public.commercial_invoice_lines from public;
grant all on public.commercial_invoices,public.commercial_invoice_lines to service_role;

create or replace function private.create_commercial_invoice_draft(
  p_organization_id uuid,
  p_company_id uuid,
  p_partner_id uuid,
  p_document_type text,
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
  v_partner public.business_partners%rowtype;
  v_invoice_id uuid;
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
begin
  if v_actor is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;
  select m.role into v_role from public.organization_members m
    where m.organization_id=p_organization_id and m.user_id=v_actor;
  if v_role is null or v_role not in ('owner','admin','accountant') then
    raise exception using errcode='42501',message='Accounting member access required';
  end if;
  if not exists(select 1 from public.companies c
    where c.id=p_company_id and c.organization_id=p_organization_id) then
    raise exception using errcode='42501',message='Company does not belong to organization';
  end if;
  if p_document_type is null or p_document_type not in ('sales_invoice','purchase_bill') then
    raise exception using errcode='22023',message='Unsupported commercial document type';
  end if;
  select bp.* into v_partner from public.business_partners bp
    where bp.id=p_partner_id and bp.company_id=p_company_id
      and bp.organization_id=p_organization_id and bp.is_active
    for key share;
  if not found then
    raise exception using errcode='22023',message='Active business partner is unavailable';
  end if;
  if (p_document_type='sales_invoice' and v_partner.partner_type not in ('customer','both'))
    or (p_document_type='purchase_bill' and v_partner.partner_type not in ('supplier','both')) then
    raise exception using errcode='22023',message='Partner type does not match document type';
  end if;
  if v_number is null or length(v_number) not between 1 and 80 then
    raise exception using errcode='22023',message='Document number is required';
  end if;
  if p_document_date is null or (p_due_date is not null and p_due_date<p_document_date) then
    raise exception using errcode='22023',message='Invalid document dates';
  end if;
  if v_currency is null or v_currency !~ '^[A-Z]{3}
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
    if (p_document_type='sales_invoice' and v_account_type<>'revenue')
      or (p_document_type='purchase_bill' and v_account_type not in ('expense','asset')) then
      raise exception using errcode='22023',message='Line account type does not match document type';
    end if;
    v_total:=v_total+v_line_total;
    v_count:=v_count+1;
  end loop;
  if v_total<=0 or v_total>9999999999999999.9999 then
    raise exception using errcode='22023',message='Commercial document total is outside supported range';
  end if;

  insert into public.commercial_invoices(
    organization_id,company_id,partner_id,document_type,document_number,
    document_date,due_date,currency,external_reference,notes,total_amount,created_by
  ) values (
    p_organization_id,p_company_id,p_partner_id,p_document_type,v_number,
    p_document_date,p_due_date,v_currency,nullif(pg_catalog.btrim(p_external_reference),''),
    nullif(pg_catalog.btrim(p_notes),''),v_total,v_actor
  ) returning id into v_invoice_id;

  v_count:=0;
  for v_line in select value from pg_catalog.jsonb_array_elements(p_lines)
  loop
    v_count:=v_count+1;
    insert into public.commercial_invoice_lines(
      organization_id,company_id,invoice_id,line_number,account_id,description,
      quantity,unit_price,line_total
    ) values (
      p_organization_id,p_company_id,v_invoice_id,v_count,
      (v_line->>'account_id')::uuid,pg_catalog.btrim(v_line->>'description'),
      (v_line->>'quantity')::numeric,(v_line->>'unit_price')::numeric,
      (v_line->>'line_total')::numeric
    );
  end loop;

  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values (
    p_organization_id,p_company_id,v_actor,'commercial_invoice.draft_created',
    'commercial_invoice',v_invoice_id,
    pg_catalog.jsonb_build_object('document_type',p_document_type,
      'document_number',v_number,'partner_id',p_partner_id,
      'line_count',v_count,'total_amount',v_total,'currency',v_currency)
  );
  return query select v_invoice_id,'draft'::text,v_total,v_count;
end;
$function$;

revoke all on function private.create_commercial_invoice_draft(uuid,uuid,uuid,text,text,date,date,text,jsonb,text,text)
  from public,anon,authenticated;
grant execute on function private.create_commercial_invoice_draft(uuid,uuid,uuid,text,text,date,date,text,jsonb,text,text)
  to authenticated;

create or replace function public.create_commercial_invoice_draft(
  p_organization_id uuid,p_company_id uuid,p_partner_id uuid,p_document_type text,
  p_document_number text,p_document_date date,p_due_date date,p_currency text,
  p_lines jsonb,p_external_reference text default null,p_notes text default null
)
returns table(invoice_id uuid,status text,total_amount numeric,line_count integer)
language sql
security invoker
set search_path=''
as $function$
  select * from private.create_commercial_invoice_draft(
    p_organization_id,p_company_id,p_partner_id,p_document_type,p_document_number,
    p_document_date,p_due_date,p_currency,p_lines,p_external_reference,p_notes
  );
$function$;

revoke all on function public.create_commercial_invoice_draft(uuid,uuid,uuid,text,text,date,date,text,jsonb,text,text)
  from public,anon,authenticated;
grant execute on function public.create_commercial_invoice_draft(uuid,uuid,uuid,text,text,date,date,text,jsonb,text,text)
  to authenticated;
 or v_currency<>v_partner.currency then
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
    if v_quantity<=0 or v_unit_price<0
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
    if (p_document_type='sales_invoice' and v_account_type<>'revenue')
      or (p_document_type='purchase_bill' and v_account_type not in ('expense','asset')) then
      raise exception using errcode='22023',message='Line account type does not match document type';
    end if;
    v_total:=v_total+v_line_total;
    v_count:=v_count+1;
  end loop;
  if v_total<=0 or v_total>9999999999999999.9999 then
    raise exception using errcode='22023',message='Commercial document total is outside supported range';
  end if;

  insert into public.commercial_invoices(
    organization_id,company_id,partner_id,document_type,document_number,
    document_date,due_date,currency,external_reference,notes,total_amount,created_by
  ) values (
    p_organization_id,p_company_id,p_partner_id,p_document_type,v_number,
    p_document_date,p_due_date,v_currency,nullif(pg_catalog.btrim(p_external_reference),''),
    nullif(pg_catalog.btrim(p_notes),''),v_total,v_actor
  ) returning id into v_invoice_id;

  v_count:=0;
  for v_line in select value from pg_catalog.jsonb_array_elements(p_lines)
  loop
    v_count:=v_count+1;
    insert into public.commercial_invoice_lines(
      organization_id,company_id,invoice_id,line_number,account_id,description,
      quantity,unit_price,line_total
    ) values (
      p_organization_id,p_company_id,v_invoice_id,v_count,
      (v_line->>'account_id')::uuid,pg_catalog.btrim(v_line->>'description'),
      (v_line->>'quantity')::numeric,(v_line->>'unit_price')::numeric,
      (v_line->>'line_total')::numeric
    );
  end loop;

  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values (
    p_organization_id,p_company_id,v_actor,'commercial_invoice.draft_created',
    'commercial_invoice',v_invoice_id,
    pg_catalog.jsonb_build_object('document_type',p_document_type,
      'document_number',v_number,'partner_id',p_partner_id,
      'line_count',v_count,'total_amount',v_total,'currency',v_currency)
  );
  return query select v_invoice_id,'draft'::text,v_total,v_count;
end;
$function$;

revoke all on function private.create_commercial_invoice_draft(uuid,uuid,uuid,text,text,date,date,text,jsonb,text,text)
  from public,anon,authenticated;
grant execute on function private.create_commercial_invoice_draft(uuid,uuid,uuid,text,text,date,date,text,jsonb,text,text)
  to authenticated;

create or replace function public.create_commercial_invoice_draft(
  p_organization_id uuid,p_company_id uuid,p_partner_id uuid,p_document_type text,
  p_document_number text,p_document_date date,p_due_date date,p_currency text,
  p_lines jsonb,p_external_reference text default null,p_notes text default null
)
returns table(invoice_id uuid,status text,total_amount numeric,line_count integer)
language sql
security invoker
set search_path=''
as $function$
  select * from private.create_commercial_invoice_draft(
    p_organization_id,p_company_id,p_partner_id,p_document_type,p_document_number,
    p_document_date,p_due_date,p_currency,p_lines,p_external_reference,p_notes
  );
$function$;

revoke all on function public.create_commercial_invoice_draft(uuid,uuid,uuid,text,text,date,date,text,jsonb,text,text)
  from public,anon,authenticated;
grant execute on function public.create_commercial_invoice_draft(uuid,uuid,uuid,text,text,date,date,text,jsonb,text,text)
  to authenticated;
