-- Inventory foundation: tenant-scoped item/warehouse masters and an audited stock ledger.
-- This is an operational quantity subledger only. Costing and GL journal integration are intentionally separate.
create table public.inventory_items (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  sku text not null check (length(btrim(sku)) between 1 and 80),
  name text not null check (length(btrim(name)) between 1 and 200),
  unit_of_measure text not null check (length(btrim(unit_of_measure)) between 1 and 24),
  is_active boolean not null default true,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique(company_id,id),
  unique(company_id,sku),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict
);
create index inventory_items_company_active_idx on public.inventory_items(company_id,is_active,sku);

create table public.inventory_warehouses (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  code text not null check (length(btrim(code)) between 1 and 40),
  name text not null check (length(btrim(name)) between 1 and 160),
  is_active boolean not null default true,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique(company_id,id),
  unique(company_id,code),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict
);
create index inventory_warehouses_company_active_idx on public.inventory_warehouses(company_id,is_active,code);

create table public.inventory_adjustments (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  warehouse_id uuid not null,
  adjustment_number text not null check (length(btrim(adjustment_number)) between 1 and 80),
  adjustment_date date not null,
  reason text not null check (length(btrim(reason)) between 5 and 500),
  status text not null default 'draft' check (status in ('draft','approved','posted')),
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  approved_by uuid references auth.users(id) on delete restrict,
  approved_at timestamptz,
  posted_by uuid references auth.users(id) on delete restrict,
  posted_at timestamptz,
  unique(company_id,id),
  unique(company_id,adjustment_number),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,warehouse_id) references public.inventory_warehouses(company_id,id) on delete restrict,
  check ((status in ('approved','posted') and approved_by is not null and approved_at is not null)
      or (status='draft' and approved_by is null and approved_at is null)),
  check ((status='posted' and posted_by is not null and posted_at is not null)
      or (status<>'posted' and posted_by is null and posted_at is null))
);
create index inventory_adjustments_company_date_idx on public.inventory_adjustments(company_id,adjustment_date desc);

create table public.inventory_adjustment_lines (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  adjustment_id uuid not null,
  item_id uuid not null,
  line_number integer not null check (line_number>0),
  movement_type text not null check (movement_type in ('receipt','issue')),
  quantity numeric(20,4) not null check (quantity>0 and quantity=round(quantity,4)),
  created_at timestamptz not null default now(),
  unique(adjustment_id,line_number),
  unique(adjustment_id,item_id),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,adjustment_id) references public.inventory_adjustments(company_id,id) on delete restrict,
  foreign key (company_id,item_id) references public.inventory_items(company_id,id) on delete restrict
);
create index inventory_adjustment_lines_item_idx on public.inventory_adjustment_lines(company_id,item_id,adjustment_id);

alter table public.inventory_items enable row level security;
alter table public.inventory_warehouses enable row level security;
alter table public.inventory_adjustments enable row level security;
alter table public.inventory_adjustment_lines enable row level security;
create policy inventory_items_member_read on public.inventory_items for select to authenticated
using (exists(select 1 from public.organization_members m where m.organization_id=inventory_items.organization_id and m.user_id=(select auth.uid())));
create policy inventory_warehouses_member_read on public.inventory_warehouses for select to authenticated
using (exists(select 1 from public.organization_members m where m.organization_id=inventory_warehouses.organization_id and m.user_id=(select auth.uid())));
create policy inventory_adjustments_member_read on public.inventory_adjustments for select to authenticated
using (exists(select 1 from public.organization_members m where m.organization_id=inventory_adjustments.organization_id and m.user_id=(select auth.uid())));
create policy inventory_adjustment_lines_member_read on public.inventory_adjustment_lines for select to authenticated
using (exists(select 1 from public.organization_members m where m.organization_id=inventory_adjustment_lines.organization_id and m.user_id=(select auth.uid())));
revoke insert,update,delete on public.inventory_items,public.inventory_warehouses,public.inventory_adjustments,public.inventory_adjustment_lines from anon,authenticated;
grant select on public.inventory_items,public.inventory_warehouses,public.inventory_adjustments,public.inventory_adjustment_lines to authenticated;

create or replace view public.inventory_on_hand with (security_invoker=true) as
select l.organization_id,l.company_id,a.warehouse_id,l.item_id,
       sum(case when l.movement_type='receipt' then l.quantity else -l.quantity end)::numeric(20,4) as quantity_on_hand
from public.inventory_adjustment_lines l
join public.inventory_adjustments a on a.id=l.adjustment_id and a.company_id=l.company_id
where a.status='posted'
group by l.organization_id,l.company_id,a.warehouse_id,l.item_id;
grant select on public.inventory_on_hand to authenticated;

create schema if not exists private;
revoke all on schema private from public,anon;
grant usage on schema private to authenticated;

create or replace function private.create_inventory_adjustment(
 p_organization_id uuid,p_company_id uuid,p_warehouse_id uuid,p_adjustment_number text,
 p_adjustment_date date,p_reason text,p_lines jsonb
) returns table(adjustment_id uuid,status text,line_count integer)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_id uuid; v_line jsonb; v_item uuid; v_type text; v_qty numeric; v_n integer:=0;
begin
 if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
 if not exists(select 1 from public.organization_members m where m.organization_id=p_organization_id and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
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
  exception when others then raise exception using errcode='22023',message='Invalid inventory line'; end;
  if v_type not in ('receipt','issue') or v_qty<=0 or v_qty<>round(v_qty,4)
   or not exists(select 1 from public.inventory_items i where i.id=v_item and i.company_id=p_company_id and i.organization_id=p_organization_id and i.is_active) then
   raise exception using errcode='22023',message='Inventory line must reference an active company item with a positive quantity';
  end if;
  insert into public.inventory_adjustment_lines(organization_id,company_id,adjustment_id,item_id,line_number,movement_type,quantity)
  values(p_organization_id,p_company_id,v_id,v_item,v_n+1,v_type,v_qty);
  v_n:=v_n+1;
 end loop;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(p_organization_id,p_company_id,v_actor,'inventory.adjustment_draft_created','inventory_adjustment',v_id,
   pg_catalog.jsonb_build_object('adjustment_number',btrim(p_adjustment_number),'line_count',v_n));
 return query select v_id,'draft'::text,v_n;
end;
$function$;

create or replace function private.approve_inventory_adjustment(p_company_id uuid,p_adjustment_id uuid)
returns table(adjustment_id uuid,status text,approved_by uuid)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_creator uuid;
begin
 select a.organization_id,a.created_by into v_org,v_creator from public.inventory_adjustments a
 where a.id=p_adjustment_id and a.company_id=p_company_id and a.status='draft' for update;
 if v_org is null then raise exception using errcode='22023',message='Draft inventory adjustment not found'; end if;
 if not exists(select 1 from public.organization_members m where m.organization_id=v_org and m.user_id=v_actor and m.role in ('owner','admin','approver')) then
  raise exception using errcode='42501',message='Approval permission required';
 end if;
 if v_creator=v_actor then raise exception using errcode='42501',message='Adjustment creator cannot approve their own adjustment'; end if;
 update public.inventory_adjustments as ia set status='approved',approved_by=v_actor,approved_at=pg_catalog.now()
 where ia.id=p_adjustment_id and ia.company_id=p_company_id and ia.status='draft';
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id)
 values(v_org,p_company_id,v_actor,'inventory.adjustment_approved','inventory_adjustment',p_adjustment_id);
 return query select p_adjustment_id,'approved'::text,v_actor;
end;
$function$;

create or replace function private.post_inventory_adjustment(p_company_id uuid,p_adjustment_id uuid)
returns table(adjustment_id uuid,status text,posted_line_count integer)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_warehouse uuid; v_item record; v_current numeric; v_needed numeric; v_count integer;
begin
 select a.organization_id,a.warehouse_id into v_org,v_warehouse from public.inventory_adjustments a
 where a.id=p_adjustment_id and a.company_id=p_company_id and a.status='approved' for update;
 if v_org is null then raise exception using errcode='22023',message='Approved inventory adjustment not found'; end if;
 if not exists(select 1 from public.organization_members m where m.organization_id=v_org and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
  raise exception using errcode='42501',message='Inventory posting permission required';
 end if;
 -- Serialize all postings for a company to prevent concurrent issues from producing negative stock.
 perform 1 from public.companies c where c.id=p_company_id and c.organization_id=v_org for update;
 select count(*) into v_count from public.inventory_adjustment_lines l where l.adjustment_id=p_adjustment_id and l.company_id=p_company_id;
 if v_count=0 then raise exception using errcode='22023',message='Adjustment has no lines'; end if;
 for v_item in select l.item_id,l.movement_type,l.quantity from public.inventory_adjustment_lines l
   where l.adjustment_id=p_adjustment_id and l.company_id=p_company_id order by l.item_id
 loop
  if v_item.movement_type='issue' then
   select coalesce(sum(case when l.movement_type='receipt' then l.quantity else -l.quantity end),0)
    into v_current from public.inventory_adjustment_lines l
    join public.inventory_adjustments a on a.id=l.adjustment_id and a.company_id=l.company_id
    where a.company_id=p_company_id and a.warehouse_id=v_warehouse and a.status='posted' and l.item_id=v_item.item_id;
   if v_current<v_item.quantity then raise exception using errcode='22023',message='Insufficient on-hand quantity for inventory issue'; end if;
  end if;
 end loop;
 update public.inventory_adjustments as ia set status='posted',posted_by=v_actor,posted_at=pg_catalog.now()
 where ia.id=p_adjustment_id and ia.company_id=p_company_id and ia.status='approved';
 if not found then raise exception using errcode='40001',message='Adjustment state changed before posting'; end if;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(v_org,p_company_id,v_actor,'inventory.adjustment_posted','inventory_adjustment',p_adjustment_id,
  pg_catalog.jsonb_build_object('line_count',v_count,'warehouse_id',v_warehouse));
 return query select p_adjustment_id,'posted'::text,v_count;
end;
$function$;

create or replace function private.prevent_posted_inventory_adjustment_mutation()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare v_status text; v_id uuid; v_company uuid; v_other_status text;
begin
 if tg_table_name='inventory_adjustments' then
  v_status:=old.status;
  if v_status='posted' then
   raise exception using errcode='55000',message='Posted inventory adjustments are immutable';
  end if;
 else
  if tg_op='INSERT' then
   v_id:=new.adjustment_id; v_company:=new.company_id;
  else
   v_id:=old.adjustment_id; v_company:=old.company_id;
  end if;
  select a.status into v_status from public.inventory_adjustments a where a.id=v_id and a.company_id=v_company;
  if v_status is distinct from 'draft' then
   raise exception using errcode='55000',message='Inventory adjustment lines can only change while the adjustment is a draft';
  end if;
  if tg_op='UPDATE' and (new.adjustment_id is distinct from old.adjustment_id or new.company_id is distinct from old.company_id) then
   select a.status into v_other_status from public.inventory_adjustments a where a.id=new.adjustment_id and a.company_id=new.company_id;
   if v_other_status is distinct from 'draft' then
    raise exception using errcode='55000',message='Inventory adjustment lines can only move to a draft adjustment';
   end if;
  end if;
 end if;
 if tg_op='DELETE' then return old; else return new; end if;
end;
$function$;
create trigger prevent_posted_inventory_adjustment_mutation before update or delete on public.inventory_adjustments
for each row execute function private.prevent_posted_inventory_adjustment_mutation();
create trigger prevent_posted_inventory_line_mutation before insert or update or delete on public.inventory_adjustment_lines
for each row execute function private.prevent_posted_inventory_adjustment_mutation();

revoke all on function private.create_inventory_adjustment(uuid,uuid,uuid,text,date,text,jsonb) from public,anon,authenticated;
revoke all on function private.approve_inventory_adjustment(uuid,uuid) from public,anon,authenticated;
revoke all on function private.post_inventory_adjustment(uuid,uuid) from public,anon,authenticated;
revoke all on function private.prevent_posted_inventory_adjustment_mutation() from public,anon,authenticated;
grant execute on function private.create_inventory_adjustment(uuid,uuid,uuid,text,date,text,jsonb) to authenticated;
grant execute on function private.approve_inventory_adjustment(uuid,uuid) to authenticated;
grant execute on function private.post_inventory_adjustment(uuid,uuid) to authenticated;
create or replace function public.create_inventory_adjustment(p_organization_id uuid,p_company_id uuid,p_warehouse_id uuid,p_adjustment_number text,p_adjustment_date date,p_reason text,p_lines jsonb)
returns table(adjustment_id uuid,status text,line_count integer) language sql security invoker set search_path=''
as $function$ select * from private.create_inventory_adjustment($1,$2,$3,$4,$5,$6,$7); $function$;
create or replace function public.approve_inventory_adjustment(p_company_id uuid,p_adjustment_id uuid)
returns table(adjustment_id uuid,status text,approved_by uuid) language sql security invoker set search_path=''
as $function$ select * from private.approve_inventory_adjustment($1,$2); $function$;
create or replace function public.post_inventory_adjustment(p_company_id uuid,p_adjustment_id uuid)
returns table(adjustment_id uuid,status text,posted_line_count integer) language sql security invoker set search_path=''
as $function$ select * from private.post_inventory_adjustment($1,$2); $function$;
revoke all on function public.create_inventory_adjustment(uuid,uuid,uuid,text,date,text,jsonb) from public,anon,authenticated;
revoke all on function public.approve_inventory_adjustment(uuid,uuid) from public,anon,authenticated;
revoke all on function public.post_inventory_adjustment(uuid,uuid) from public,anon,authenticated;
grant execute on function public.create_inventory_adjustment(uuid,uuid,uuid,text,date,text,jsonb) to authenticated;
grant execute on function public.approve_inventory_adjustment(uuid,uuid) to authenticated;
grant execute on function public.post_inventory_adjustment(uuid,uuid) to authenticated;


create or replace function private.create_inventory_item(
 p_organization_id uuid,p_company_id uuid,p_sku text,p_name text,p_unit_of_measure text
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
 if p_sku is null or length(btrim(p_sku)) not between 1 and 80 or p_name is null
   or length(btrim(p_name)) not between 1 and 200 or p_unit_of_measure is null
   or length(btrim(p_unit_of_measure)) not between 1 and 24 then
  raise exception using errcode='22023',message='Invalid inventory item details';
 end if;
 insert into public.inventory_items(organization_id,company_id,sku,name,unit_of_measure,created_by)
 values(p_organization_id,p_company_id,btrim(p_sku),btrim(p_name),btrim(p_unit_of_measure),v_actor)
 returning id into v_id;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(p_organization_id,p_company_id,v_actor,'inventory.item_created','inventory_item',v_id,
  pg_catalog.jsonb_build_object('sku',btrim(p_sku),'unit_of_measure',btrim(p_unit_of_measure)));
 return query select i.id,i.sku,i.name,i.unit_of_measure from public.inventory_items i where i.id=v_id;
end;
$function$;

create or replace function private.create_inventory_warehouse(
 p_organization_id uuid,p_company_id uuid,p_code text,p_name text
) returns table(warehouse_id uuid,code text,name text)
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
 if p_code is null or length(btrim(p_code)) not between 1 and 40 or p_name is null
   or length(btrim(p_name)) not between 1 and 160 then
  raise exception using errcode='22023',message='Invalid inventory warehouse details';
 end if;
 insert into public.inventory_warehouses(organization_id,company_id,code,name,created_by)
 values(p_organization_id,p_company_id,btrim(p_code),btrim(p_name),v_actor)
 returning id into v_id;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(p_organization_id,p_company_id,v_actor,'inventory.warehouse_created','inventory_warehouse',v_id,
  pg_catalog.jsonb_build_object('code',btrim(p_code)));
 return query select w.id,w.code,w.name from public.inventory_warehouses w where w.id=v_id;
end;
$function$;

revoke all on function private.create_inventory_item(uuid,uuid,text,text,text) from public,anon,authenticated;
revoke all on function private.create_inventory_warehouse(uuid,uuid,text,text) from public,anon,authenticated;
grant execute on function private.create_inventory_item(uuid,uuid,text,text,text) to authenticated;
grant execute on function private.create_inventory_warehouse(uuid,uuid,text,text) to authenticated;
create or replace function public.create_inventory_item(p_organization_id uuid,p_company_id uuid,p_sku text,p_name text,p_unit_of_measure text)
returns table(item_id uuid,sku text,name text,unit_of_measure text) language sql security invoker set search_path=''
as $function$ select * from private.create_inventory_item($1,$2,$3,$4,$5); $function$;
create or replace function public.create_inventory_warehouse(p_organization_id uuid,p_company_id uuid,p_code text,p_name text)
returns table(warehouse_id uuid,code text,name text) language sql security invoker set search_path=''
as $function$ select * from private.create_inventory_warehouse($1,$2,$3,$4); $function$;
revoke all on function public.create_inventory_item(uuid,uuid,text,text,text) from public,anon,authenticated;
revoke all on function public.create_inventory_warehouse(uuid,uuid,text,text) from public,anon,authenticated;
grant execute on function public.create_inventory_item(uuid,uuid,text,text,text) to authenticated;
grant execute on function public.create_inventory_warehouse(uuid,uuid,text,text) to authenticated;
