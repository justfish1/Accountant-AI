-- Link sales invoices to inventory issues so cost of goods sold is traceable to the sale.
-- The issue is an ordinary inventory adjustment: it keeps independent approval, the
-- weighted-average COGS journal and posting. Several issues per invoice allow partial delivery.
create table public.commercial_invoice_stock_issues (
  adjustment_id uuid primary key,
  organization_id uuid not null,
  company_id uuid not null,
  invoice_id uuid not null,
  created_by uuid not null,
  created_at timestamptz not null default now(),
  foreign key (company_id,adjustment_id) references public.inventory_adjustments(company_id,id) on delete restrict,
  foreign key (invoice_id) references public.commercial_invoices(id) on delete restrict
);
create index commercial_invoice_stock_issues_invoice_idx on public.commercial_invoice_stock_issues(company_id,invoice_id);
alter table public.commercial_invoice_stock_issues enable row level security;
revoke all on public.commercial_invoice_stock_issues from anon,authenticated;
grant select on public.commercial_invoice_stock_issues to authenticated;
create policy invoice_stock_issues_member_read on public.commercial_invoice_stock_issues for select to authenticated
  using (exists(select 1 from public.organization_members m
    where m.organization_id=commercial_invoice_stock_issues.organization_id and m.user_id=(select auth.uid())));

create or replace function private.create_sales_invoice_stock_issue(
  p_company_id uuid,p_invoice_id uuid,p_warehouse_id uuid,p_issue_number text,p_issue_date date,p_lines jsonb
) returns uuid
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_type text; v_status text; v_date date; v_number text; v_lines jsonb; v_adjustment uuid;
begin
  select i.organization_id,i.document_type,i.status,i.document_date,i.document_number
    into v_org,v_type,v_status,v_date,v_number
    from public.commercial_invoices i where i.id=p_invoice_id and i.company_id=p_company_id for update;
  if v_org is null or v_actor is null or not exists(select 1 from public.organization_members m
    where m.organization_id=v_org and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Inventory permission required';
  end if;
  if v_type<>'sales_invoice' or v_status not in ('approved','journal_draft_created') then
    raise exception using errcode='22023',message='Stock can only be issued for an approved sales invoice';
  end if;
  if p_issue_date is null or p_issue_date<v_date then
    raise exception using errcode='22023',message='Issue date cannot be before the invoice date';
  end if;
  if p_lines is null or pg_catalog.jsonb_typeof(p_lines)<>'array' then
    raise exception using errcode='22023',message='Invalid inventory adjustment details';
  end if;
  -- Only item and quantity are taken from the caller; every line is an issue at average cost.
  select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'item_id',l->>'item_id','movement_type','issue','quantity',l->>'quantity'))
    into v_lines from pg_catalog.jsonb_array_elements(p_lines) l;
  select a.adjustment_id into v_adjustment from private.create_inventory_adjustment(
    v_org,p_company_id,p_warehouse_id,p_issue_number,p_issue_date,
    'Stock issue for sales invoice '||v_number,v_lines) a;
  insert into public.commercial_invoice_stock_issues(adjustment_id,organization_id,company_id,invoice_id,created_by)
  values(v_adjustment,v_org,p_company_id,p_invoice_id,v_actor);
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_org,p_company_id,v_actor,'commercial_invoice.stock_issue_drafted','commercial_invoice',p_invoice_id,
    pg_catalog.jsonb_build_object('adjustment_id',v_adjustment));
  return v_adjustment;
end;
$function$;
create or replace function public.create_sales_invoice_stock_issue(
  p_company_id uuid,p_invoice_id uuid,p_warehouse_id uuid,p_issue_number text,p_issue_date date,p_lines jsonb
) returns uuid language sql security invoker set search_path=''
as $function$ select private.create_sales_invoice_stock_issue($1,$2,$3,$4,$5,$6); $function$;
revoke all on function private.create_sales_invoice_stock_issue(uuid,uuid,uuid,text,date,jsonb) from public,anon,authenticated;
revoke all on function public.create_sales_invoice_stock_issue(uuid,uuid,uuid,text,date,jsonb) from public,anon,authenticated;
grant execute on function private.create_sales_invoice_stock_issue(uuid,uuid,uuid,text,date,jsonb) to authenticated;
grant execute on function public.create_sales_invoice_stock_issue(uuid,uuid,uuid,text,date,jsonb) to authenticated;
