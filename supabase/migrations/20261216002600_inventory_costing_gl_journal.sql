-- Inventory costing and controlled GL integration.
-- Uses moving weighted-average cost per warehouse/item. Costed adjustments require
-- a linked, separately approved and posted journal before the quantity subledger posts.
alter table public.inventory_items
  add column inventory_asset_account_id uuid,
  add column cogs_account_id uuid,
  add column receipt_clearing_account_id uuid;
alter table public.inventory_items
  add constraint inventory_items_asset_account_fk
    foreign key (company_id,inventory_asset_account_id) references public.accounts(company_id,id) on delete restrict,
  add constraint inventory_items_cogs_account_fk
    foreign key (company_id,cogs_account_id) references public.accounts(company_id,id) on delete restrict,
  add constraint inventory_items_receipt_account_fk
    foreign key (company_id,receipt_clearing_account_id) references public.accounts(company_id,id) on delete restrict;

alter table public.inventory_adjustments add column journal_entry_id uuid;
alter table public.inventory_adjustments
  add constraint inventory_adjustments_journal_fk
  foreign key (company_id,journal_entry_id) references public.journal_entries(company_id,id) on delete restrict;
create unique index inventory_adjustments_journal_uidx
  on public.inventory_adjustments(company_id,journal_entry_id) where journal_entry_id is not null;

create table public.inventory_cost_allocations (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  adjustment_id uuid not null,
  adjustment_line_id uuid not null unique,
  item_id uuid not null,
  warehouse_id uuid not null,
  movement_type text not null check (movement_type in ('receipt','issue')),
  quantity numeric(20,4) not null check (quantity>0),
  unit_cost numeric(20,4) not null check (unit_cost>=0),
  extended_cost numeric(20,4) not null check (extended_cost>=0),
  journal_entry_id uuid not null,
  created_at timestamptz not null default now(),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,adjustment_id) references public.inventory_adjustments(company_id,id) on delete restrict,
  foreign key (company_id,adjustment_line_id) references public.inventory_adjustment_lines(company_id,id) on delete restrict,
  foreign key (company_id,item_id) references public.inventory_items(company_id,id) on delete restrict,
  foreign key (company_id,warehouse_id) references public.inventory_warehouses(company_id,id) on delete restrict,
  foreign key (company_id,journal_entry_id) references public.journal_entries(company_id,id) on delete restrict
);
alter table public.inventory_cost_allocations enable row level security;
create policy inventory_cost_allocations_member_read on public.inventory_cost_allocations for select to authenticated
using (exists(select 1 from public.organization_members m where m.organization_id=inventory_cost_allocations.organization_id and m.user_id=(select auth.uid())));
revoke all on public.inventory_cost_allocations from anon,authenticated;
grant select on public.inventory_cost_allocations to authenticated;

create or replace view public.inventory_valuation with (security_invoker=true) as
select a.organization_id,a.company_id,a.warehouse_id,a.item_id,
  sum(case when a.movement_type='receipt' then a.quantity else -a.quantity end)::numeric(20,4) as quantity_on_hand,
  sum(case when a.movement_type='receipt' then a.extended_cost else -a.extended_cost end)::numeric(20,4) as inventory_value,
  case when sum(case when a.movement_type='receipt' then a.quantity else -a.quantity end)>0
    then round(sum(case when a.movement_type='receipt' then a.extended_cost else -a.extended_cost end) /
      sum(case when a.movement_type='receipt' then a.quantity else -a.quantity end),4)
    else 0::numeric end as weighted_average_unit_cost
from public.inventory_cost_allocations a
join public.inventory_adjustments h on h.id=a.adjustment_id and h.company_id=a.company_id
where h.status='posted'
group by a.organization_id,a.company_id,a.warehouse_id,a.item_id;
grant select on public.inventory_valuation to authenticated;

-- New overload keeps the original catalog RPC backward compatible; unconfigured items
-- cannot be costed or posted until this overload is used or mappings are configured.
create or replace function private.create_inventory_item(
 p_organization_id uuid,p_company_id uuid,p_sku text,p_name text,p_unit_of_measure text,
 p_inventory_asset_account_id uuid,p_cogs_account_id uuid,p_receipt_clearing_account_id uuid
) returns table(item_id uuid,sku text,name text,unit_of_measure text)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_id uuid;
begin
 if v_actor is null or not exists(select 1 from public.organization_members m where m.organization_id=p_organization_id
   and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
  raise exception using errcode='42501',message='Inventory permission required';
 end if;
 if not exists(select 1 from public.companies c where c.id=p_company_id and c.organization_id=p_organization_id) then
  raise exception using errcode='22023',message='Company does not belong to organization';
 end if;
 if not exists(select 1 from public.accounts a where a.id=p_inventory_asset_account_id and a.company_id=p_company_id
   and a.organization_id=p_organization_id and a.is_active and a.account_type='asset')
 or not exists(select 1 from public.accounts a where a.id=p_cogs_account_id and a.company_id=p_company_id
   and a.organization_id=p_organization_id and a.is_active and a.account_type='expense')
 or not exists(select 1 from public.accounts a where a.id=p_receipt_clearing_account_id and a.company_id=p_company_id
   and a.organization_id=p_organization_id and a.is_active and a.account_type='liability') then
  raise exception using errcode='22023',message='Inventory requires active same-company asset, expense and liability accounts';
 end if;
 if p_sku is null or length(btrim(p_sku)) not between 1 and 80 or p_name is null
   or length(btrim(p_name)) not between 1 and 200 or p_unit_of_measure is null
   or length(btrim(p_unit_of_measure)) not between 1 and 24 then
  raise exception using errcode='22023',message='Invalid inventory item details';
 end if;
 insert into public.inventory_items(organization_id,company_id,sku,name,unit_of_measure,created_by,
   inventory_asset_account_id,cogs_account_id,receipt_clearing_account_id)
 values(p_organization_id,p_company_id,btrim(p_sku),btrim(p_name),btrim(p_unit_of_measure),v_actor,
   p_inventory_asset_account_id,p_cogs_account_id,p_receipt_clearing_account_id)
 returning id into v_id;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(p_organization_id,p_company_id,v_actor,'inventory.item_created','inventory_item',v_id,
   pg_catalog.jsonb_build_object('sku',btrim(p_sku),'unit_of_measure',btrim(p_unit_of_measure),'account_mapping',true));
 return query select i.id,i.sku,i.name,i.unit_of_measure from public.inventory_items i where i.id=v_id;
end;
$function$;
revoke all on function private.create_inventory_item(uuid,uuid,text,text,text,uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function private.create_inventory_item(uuid,uuid,text,text,text,uuid,uuid,uuid) to authenticated;
create or replace function public.create_inventory_item(
 p_organization_id uuid,p_company_id uuid,p_sku text,p_name text,p_unit_of_measure text,
 p_inventory_asset_account_id uuid,p_cogs_account_id uuid,p_receipt_clearing_account_id uuid
) returns table(item_id uuid,sku text,name text,unit_of_measure text)
language sql security invoker set search_path=''
as $function$ select * from private.create_inventory_item($1,$2,$3,$4,$5,$6,$7,$8); $function$;
revoke all on function public.create_inventory_item(uuid,uuid,text,text,text,uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.create_inventory_item(uuid,uuid,text,text,text,uuid,uuid,uuid) to authenticated;

-- Rebuild the draft RPC to capture receipt unit costs. Issue costs are allocated only
-- when a journal draft is created, using the current moving weighted average.
create or replace function private.create_inventory_adjustment(
 p_organization_id uuid,p_company_id uuid,p_warehouse_id uuid,p_adjustment_number text,
 p_adjustment_date date,p_reason text,p_lines jsonb
) returns table(adjustment_id uuid,status text,line_count integer)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_id uuid; v_line jsonb; v_item uuid; v_type text; v_qty numeric; v_cost numeric; v_n integer:=0;
begin
 if v_actor is null or not exists(select 1 from public.organization_members m where m.organization_id=p_organization_id and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
  raise exception using errcode='42501',message='Inventory permission required';
 end if;
 if not exists(select 1 from public.companies c join public.inventory_warehouses w on w.company_id=c.id
   where c.id=p_company_id and c.organization_id=p_organization_id and w.id=p_warehouse_id and w.is_active) then
  raise exception using errcode='22023',message='Active warehouse does not belong to this company';
 end if;
 if p_adjustment_number is null or length(btrim(p_adjustment_number)) not between 1 and 80
   or p_adjustment_date is null or p_reason is null or length(btrim(p_reason)) not between 5 and 500
   or p_lines is null or pg_catalog.jsonb_typeof(p_lines)<>'array'
   or pg_catalog.jsonb_array_length(p_lines)<1 or pg_catalog.jsonb_array_length(p_lines)>200 then
  raise exception using errcode='22023',message='Invalid inventory adjustment details';
 end if;
 insert into public.inventory_adjustments(organization_id,company_id,warehouse_id,adjustment_number,adjustment_date,reason,created_by)
 values(p_organization_id,p_company_id,p_warehouse_id,btrim(p_adjustment_number),p_adjustment_date,btrim(p_reason),v_actor)
 returning id into v_id;
 for v_line in select value from pg_catalog.jsonb_array_elements(p_lines) loop
  begin
   v_item:=(v_line->>'item_id')::uuid; v_type:=v_line->>'movement_type'; v_qty:=(v_line->>'quantity')::numeric;
   v_cost:=nullif(v_line->>'unit_cost','')::numeric;
  exception when others then raise exception using errcode='22023',message='Invalid inventory line'; end;
  if v_type not in ('receipt','issue') or v_qty<=0 or v_qty<>round(v_qty,4)
   or not exists(select 1 from public.inventory_items i where i.id=v_item and i.company_id=p_company_id and i.organization_id=p_organization_id and i.is_active
     and i.inventory_asset_account_id is not null and i.cogs_account_id is not null and i.receipt_clearing_account_id is not null)
   or (v_type='receipt' and (v_cost is null or v_cost<=0 or v_cost<>round(v_cost,4)))
   or (v_type='issue' and v_cost is not null) then
   raise exception using errcode='22023',message='Receipt lines require a positive unit cost; issue lines use the moving average cost';
  end if;
  insert into public.inventory_adjustment_lines(organization_id,company_id,adjustment_id,item_id,line_number,movement_type,quantity)
  values(p_organization_id,p_company_id,v_id,v_item,v_n+1,v_type,v_qty);
  if v_type='receipt' then
   insert into public.inventory_cost_allocations(organization_id,company_id,adjustment_id,adjustment_line_id,item_id,warehouse_id,movement_type,quantity,unit_cost,extended_cost,journal_entry_id)
   values(p_organization_id,p_company_id,v_id,
     (select l.id from public.inventory_adjustment_lines l where l.adjustment_id=v_id and l.item_id=v_item),
     v_item,p_warehouse_id,'receipt',v_qty,v_cost,round(v_qty*v_cost,4),'00000000-0000-4000-8000-000000000000');
  end if;
  v_n:=v_n+1;
 end loop;
 -- Receipt allocations are staged with a null journal until journal creation.
 delete from public.inventory_cost_allocations where adjustment_id=v_id;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(p_organization_id,p_company_id,v_actor,'inventory.adjustment_draft_created','inventory_adjustment',v_id,
   pg_catalog.jsonb_build_object('adjustment_number',btrim(p_adjustment_number),'line_count',v_n));
 return query select v_id,'draft'::text,v_n;
end;
$function$;
