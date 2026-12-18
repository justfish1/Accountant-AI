-- Atomic reversal for posted inventory adjustments.
-- Original movements remain in the ledger as history; the offsetting adjustment
-- neutralizes them. Reversed source adjustments stay included in the on-hand view.

alter table public.inventory_adjustments
  add column reversed_at timestamptz,
  add column reversed_by uuid references auth.users(id) on delete restrict,
  add column reversal_adjustment_id uuid;

do $drop_inventory_status_checks$
declare r record;
begin
  for r in
    select conname from pg_catalog.pg_constraint
    where conrelid='public.inventory_adjustments'::regclass
      and contype='c'
      and pg_catalog.pg_get_constraintdef(oid) ilike '%status%'
  loop
    execute pg_catalog.format(
      'alter table public.inventory_adjustments drop constraint %I',
      r.conname
    );
  end loop;
end;
$drop_inventory_status_checks$;

alter table public.inventory_adjustments
  add constraint inventory_adjustments_reversal_state_check check (
    (status='draft' and approved_by is null and approved_at is null
      and posted_by is null and posted_at is null
      and reversed_at is null and reversed_by is null and reversal_adjustment_id is null)
    or (status='approved' and approved_by is not null and approved_at is not null
      and posted_by is null and posted_at is null
      and reversed_at is null and reversed_by is null and reversal_adjustment_id is null)
    or (status='posted' and approved_by is not null and approved_at is not null
      and posted_by is not null and posted_at is not null
      and reversed_at is null and reversed_by is null and reversal_adjustment_id is null)
    or (status='reversed' and approved_by is not null and approved_at is not null
      and posted_by is not null and posted_at is not null
      and reversed_at is not null and reversed_by is not null and reversal_adjustment_id is not null)
  ),
  add constraint inventory_adjustments_reversal_adjustment_fk
    foreign key(company_id,reversal_adjustment_id)
    references public.inventory_adjustments(company_id,id) on delete restrict,
  add constraint inventory_adjustments_reversal_adjustment_unique
    unique(company_id,reversal_adjustment_id);

create table private.inventory_adjustment_reversal_requests (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  adjustment_id uuid not null,
  reversal_adjustment_id uuid,
  requested_by uuid not null references auth.users(id) on delete restrict,
  requested_at timestamptz not null default pg_catalog.now(),
  posted_at timestamptz,
  unique(company_id,adjustment_id),
  unique(company_id,reversal_adjustment_id),
  foreign key(company_id,adjustment_id)
    references public.inventory_adjustments(company_id,id) on delete restrict,
  foreign key(company_id,reversal_adjustment_id)
    references public.inventory_adjustments(company_id,id) on delete restrict
);
revoke all on private.inventory_adjustment_reversal_requests from public,anon,authenticated;

create or replace view public.inventory_on_hand
with (security_invoker=true) as
select l.organization_id,l.company_id,a.warehouse_id,l.item_id,
       sum(case when l.movement_type='receipt' then l.quantity else -l.quantity end)::numeric(20,4) as quantity_on_hand
from public.inventory_adjustment_lines l
join public.inventory_adjustments a on a.id=l.adjustment_id and a.company_id=l.company_id
where a.status in ('posted','reversed')
group by l.organization_id,l.company_id,a.warehouse_id,l.item_id;
grant select on public.inventory_on_hand to authenticated;

create or replace function private.post_inventory_adjustment(p_company_id uuid,p_adjustment_id uuid)
returns table(adjustment_id uuid,status text,posted_line_count integer,journal_entry_id uuid)
language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid:=auth.uid();
 v_org uuid;
 v_warehouse uuid;
 v_journal uuid;
 v_journal_status text;
 v_item record;
 v_current numeric;
 v_count integer;
begin
 select a.organization_id,a.warehouse_id,a.journal_entry_id
 into v_org,v_warehouse,v_journal
 from public.inventory_adjustments a
 where a.id=p_adjustment_id and a.company_id=p_company_id and a.status='approved'
 for update;
 if v_org is null then raise exception using errcode='22023',message='Approved inventory adjustment not found'; end if;
 if not exists(
  select 1 from public.organization_members m
  where m.organization_id=v_org and m.user_id=v_actor and m.role in ('owner','admin','accountant')
 ) then
  raise exception using errcode='42501',message='Inventory posting permission required';
 end if;
 if v_journal is null then
  raise exception using errcode='22023',message='Create and post the linked inventory journal before posting stock';
 end if;
 -- Serialize postings and journal-linked costed adjustments per company.
 perform 1 from public.companies c where c.id=p_company_id and c.organization_id=v_org for update;
 select je.status into v_journal_status
 from public.journal_entries je where je.id=v_journal and je.company_id=p_company_id;
 if v_journal_status is distinct from 'posted' then
  raise exception using errcode='22023',message='Linked inventory journal must be posted before stock posting';
 end if;
 if exists(
  select 1 from public.inventory_adjustments a
  where a.company_id=p_company_id and a.status not in ('posted','reversed')
    and a.journal_entry_id is not null and a.id<>p_adjustment_id
 ) then
  raise exception using errcode='55000',message='Resolve the other costed inventory adjustment before posting stock';
 end if;
 select count(*) into v_count
 from public.inventory_adjustment_lines l
 where l.adjustment_id=p_adjustment_id and l.company_id=p_company_id;
 if v_count=0 then raise exception using errcode='22023',message='Adjustment has no lines'; end if;
 for v_item in
  select l.item_id,l.movement_type,l.quantity
  from public.inventory_adjustment_lines l
  where l.adjustment_id=p_adjustment_id and l.company_id=p_company_id
  order by l.item_id
 loop
  if v_item.movement_type='issue' then
   select coalesce(sum(case when l.movement_type='receipt' then l.quantity else -l.quantity end),0)
   into v_current
   from public.inventory_adjustment_lines l
   join public.inventory_adjustments a on a.id=l.adjustment_id and a.company_id=l.company_id
   where a.company_id=p_company_id and a.warehouse_id=v_warehouse
     and a.status in ('posted','reversed') and l.item_id=v_item.item_id;
   if v_current<v_item.quantity then
    raise exception using errcode='22023',message='Insufficient on-hand quantity for inventory issue';
   end if;
  end if;
 end loop;
 update public.inventory_adjustments as ia
 set status='posted',posted_by=v_actor,posted_at=pg_catalog.now()
 where ia.id=p_adjustment_id and ia.company_id=p_company_id and ia.status='approved';
 if not found then raise exception using errcode='40001',message='Adjustment state changed before posting'; end if;
 insert into public.audit_events(
  organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
 ) values(
  v_org,p_company_id,v_actor,'inventory.adjustment_posted','inventory_adjustment',p_adjustment_id,
  pg_catalog.jsonb_build_object('line_count',v_count,'warehouse_id',v_warehouse,'journal_entry_id',v_journal)
 );
 return query select p_adjustment_id,'posted'::text,v_count,v_journal;
end;
$function$;
revoke all on function private.post_inventory_adjustment(uuid,uuid) from public,anon,authenticated;
grant execute on function private.post_inventory_adjustment(uuid,uuid) to authenticated;

create or replace function private.prevent_posted_inventory_adjustment_mutation()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare v_status text; v_id uuid; v_company uuid; v_other_status text;
begin
 if tg_table_name='inventory_adjustments' then
  if old.status in ('posted','reversed') then
   if tg_op='UPDATE' and old.status='posted' and new.status='reversed'
     and new.organization_id is not distinct from old.organization_id
     and new.company_id is not distinct from old.company_id
     and new.warehouse_id is not distinct from old.warehouse_id
     and new.adjustment_number is not distinct from old.adjustment_number
     and new.adjustment_date is not distinct from old.adjustment_date
     and new.reason is not distinct from old.reason
     and new.created_by is not distinct from old.created_by
     and new.created_at is not distinct from old.created_at
     and new.approved_by is not distinct from old.approved_by
     and new.approved_at is not distinct from old.approved_at
     and new.posted_by is not distinct from old.posted_by
     and new.posted_at is not distinct from old.posted_at
     and new.reversed_at is not null and new.reversed_by is not null
     and new.reversal_adjustment_id is not null
     and exists (
       select 1
       from private.inventory_adjustment_reversal_requests req
       join public.inventory_adjustments rev
         on rev.company_id=req.company_id and rev.id=req.reversal_adjustment_id
       where req.company_id=old.company_id and req.adjustment_id=old.id
         and req.reversal_adjustment_id=new.reversal_adjustment_id
         and req.posted_at is null and rev.status='posted'
     ) then
     return new;
   end if;
   raise exception using errcode='55000',message='Posted inventory adjustments are immutable';
  end if;
 else
  if tg_op='INSERT' then
   v_id:=new.adjustment_id; v_company:=new.company_id;
  else
   v_id:=old.adjustment_id; v_company:=old.company_id;
  end if;
  select a.status into v_status from public.inventory_adjustments a where a.id=v_id and a.company_id=v_company;
  if v_status='approved' and tg_op='DELETE' and exists (
    select 1 from private.inventory_adjustment_reversal_requests req
    where req.company_id=v_company and req.reversal_adjustment_id=v_id and req.posted_at is null
  ) then
   return old;
  end if;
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
revoke all on function private.prevent_posted_inventory_adjustment_mutation() from public,anon,authenticated;

create or replace function private.create_inventory_adjustment_reversal(
  p_company_id uuid,
  p_adjustment_id uuid,
  p_reversal_number text,
  p_reversal_date date,
  p_reason text
)
returns table(adjustment_id uuid,status text,reversal_adjustment_id uuid,line_count integer)
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_original record;
  v_reversal_id uuid;
  v_count integer;
begin
  if v_actor is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;

  select a.organization_id,a.warehouse_id,a.adjustment_number,a.adjustment_date,a.status,
         a.reversed_at,a.reversal_adjustment_id
    into v_original
    from public.inventory_adjustments a
    where a.company_id=p_company_id and a.id=p_adjustment_id
    for update;
  if not found or v_original.status<>'posted'
     or v_original.reversed_at is not null
     or v_original.reversal_adjustment_id is not null
     or exists (
       select 1 from private.inventory_adjustment_reversal_requests req
       where req.company_id=p_company_id and req.adjustment_id=p_adjustment_id
     )
     or exists (
       select 1 from private.inventory_adjustment_reversal_requests req
       where req.company_id=p_company_id and req.reversal_adjustment_id=p_adjustment_id
     ) then
    raise exception using errcode='55000',message='Only an original posted inventory adjustment without a pending reversal can be reversed';
  end if;

  if not exists (
    select 1 from public.organization_members m
    where m.organization_id=v_original.organization_id
      and m.user_id=v_actor and m.role in ('owner','admin','accountant')
  ) then
    raise exception using errcode='42501',message='Inventory reversal permission required';
  end if;

  if p_reversal_number is null or length(btrim(p_reversal_number)) not between 1 and 80
     or p_reversal_date is null or p_reversal_date<v_original.adjustment_date
     or p_reason is null or length(btrim(p_reason)) not between 5 and 500 then
    raise exception using errcode='22023',message='Invalid inventory reversal number, date or reason';
  end if;

  select count(*)::integer into v_count
    from public.inventory_adjustment_lines l
    where l.company_id=p_company_id and l.adjustment_id=p_adjustment_id;
  if v_count<1 then
    raise exception using errcode='22023',message='Posted inventory adjustment has no lines';
  end if;

  insert into public.inventory_adjustments(
    organization_id,company_id,warehouse_id,adjustment_number,adjustment_date,reason,created_by
  ) values (
    v_original.organization_id,p_company_id,v_original.warehouse_id,
    btrim(p_reversal_number),p_reversal_date,btrim(p_reason),v_actor
  ) returning id into v_reversal_id;

  insert into public.inventory_adjustment_lines(
    organization_id,company_id,adjustment_id,item_id,line_number,movement_type,quantity,unit_cost
  )
  select l.organization_id,l.company_id,v_reversal_id,l.item_id,l.line_number,
         case when l.movement_type='receipt' then 'issue' else 'receipt' end,
         l.quantity,case when l.movement_type='issue' then ca.unit_cost else null end
  from public.inventory_adjustment_lines l
  left join public.inventory_cost_allocations ca
    on ca.company_id=l.company_id and ca.adjustment_line_id=l.id
  where l.company_id=p_company_id and l.adjustment_id=p_adjustment_id
  order by l.line_number;

  insert into private.inventory_adjustment_reversal_requests(
    organization_id,company_id,adjustment_id,reversal_adjustment_id,requested_by
  ) values (
    v_original.organization_id,p_company_id,p_adjustment_id,v_reversal_id,v_actor
  );

  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values (
    v_original.organization_id,p_company_id,v_actor,
    'inventory.adjustment_reversal_draft_created','inventory_adjustment',p_adjustment_id,
    pg_catalog.jsonb_build_object('original_adjustment_number',v_original.adjustment_number,
      'reversal_adjustment_id',v_reversal_id,'reversal_number',btrim(p_reversal_number),
      'line_count',v_count)
  );

  return query select p_adjustment_id,'reversal_draft_created'::text,v_reversal_id,v_count;
end;
$function$;
revoke all on function private.create_inventory_adjustment_reversal(uuid,uuid,text,date,text) from public,anon,authenticated;
grant execute on function private.create_inventory_adjustment_reversal(uuid,uuid,text,date,text) to authenticated;

create or replace function private.apply_inventory_adjustment_reversal()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_request record;
  v_original record;
  v_actor uuid:=auth.uid();
begin
  if new.status<>'posted' or old.status='posted' then
    return new;
  end if;

  select req.* into v_request
    from private.inventory_adjustment_reversal_requests req
    where req.company_id=new.company_id
      and req.reversal_adjustment_id=new.id
      and req.posted_at is null
    for update;
  if not found then return new; end if;

  select a.* into v_original
    from public.inventory_adjustments a
    where a.company_id=new.company_id and a.id=v_request.adjustment_id
    for update;
  if not found or v_original.status<>'posted'
     or v_original.reversed_at is not null
     or v_original.reversal_adjustment_id is not null
     or new.warehouse_id is distinct from v_original.warehouse_id
     or new.adjustment_date<v_original.adjustment_date then
    raise exception using errcode='55000',message='Original inventory adjustment is no longer eligible for reversal';
  end if;

  if (select count(*) from public.inventory_adjustment_lines l
      where l.company_id=new.company_id and l.adjustment_id=v_original.id)
     <> (select count(*) from public.inventory_adjustment_lines l
      where l.company_id=new.company_id and l.adjustment_id=new.id)
     or exists (
       select 1
       from public.inventory_adjustment_lines ol
       left join public.inventory_adjustment_lines rl
         on rl.company_id=ol.company_id and rl.adjustment_id=new.id and rl.item_id=ol.item_id
       where ol.company_id=new.company_id and ol.adjustment_id=v_original.id
         and (rl.id is null or rl.line_number<>ol.line_number or rl.quantity<>ol.quantity
           or rl.movement_type<>case when ol.movement_type='receipt' then 'issue' else 'receipt' end)
     )
     or exists (
       select 1
       from public.inventory_adjustment_lines rl
       left join public.inventory_adjustment_lines ol
         on ol.company_id=rl.company_id and ol.adjustment_id=v_original.id and ol.item_id=rl.item_id
       where rl.company_id=new.company_id and rl.adjustment_id=new.id and ol.id is null
     ) then
    raise exception using errcode='55000',message='Inventory reversal lines must exactly offset the original adjustment';
  end if;

  update public.inventory_adjustments a
    set status='reversed',reversed_at=pg_catalog.now(),reversed_by=v_actor,
        reversal_adjustment_id=new.id
    where a.company_id=new.company_id and a.id=v_original.id and a.status='posted';
  if not found then
    raise exception using errcode='40001',message='Inventory adjustment state changed concurrently';
  end if;

  update private.inventory_adjustment_reversal_requests req
    set posted_at=pg_catalog.now()
    where req.id=v_request.id and req.posted_at is null;

  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values (
    v_request.organization_id,new.company_id,v_actor,
    'inventory.adjustment_reversed','inventory_adjustment',v_original.id,
    pg_catalog.jsonb_build_object('original_adjustment_id',v_original.id,
      'reversal_adjustment_id',new.id)
  );
  return new;
end;
$function$;
revoke all on function private.apply_inventory_adjustment_reversal() from public,anon,authenticated;

create trigger inventory_adjustment_reversal_after_post
after update of status on public.inventory_adjustments
for each row
when(new.status='posted' and old.status is distinct from 'posted')
execute function private.apply_inventory_adjustment_reversal();

create or replace function private.cancel_inventory_adjustment_reversal(
  p_company_id uuid,
  p_adjustment_id uuid
)
returns table(adjustment_id uuid,status text,cancelled_reversal_adjustment_id uuid)
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_request record;
  v_reversal_status text;
  v_original record;
begin
  if v_actor is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;

  select req.id,req.organization_id,req.reversal_adjustment_id
    into v_request
    from private.inventory_adjustment_reversal_requests req
    where req.company_id=p_company_id and req.adjustment_id=p_adjustment_id
      and req.posted_at is null;
  if not found or v_request.reversal_adjustment_id is null then
    raise exception using errcode='P0002',message='Pending inventory adjustment reversal draft not found';
  end if;

  select a.status into v_reversal_status
    from public.inventory_adjustments a
    where a.company_id=p_company_id and a.id=v_request.reversal_adjustment_id
    for update;
  if not found or v_reversal_status not in ('draft','approved') then
    raise exception using errcode='55000',message='Only an unposted inventory reversal adjustment can be cancelled';
  end if;

  perform 1 from public.companies c
    where c.id=p_company_id and c.organization_id=v_request.organization_id
    for update;

  perform 1 from private.inventory_adjustment_reversal_requests req
    where req.id=v_request.id and req.posted_at is null
    for update;
  if not found then
    raise exception using errcode='40001',message='Inventory reversal request changed concurrently';
  end if;

  select a.organization_id,a.status,a.reversed_at,a.reversal_adjustment_id
    into v_original
    from public.inventory_adjustments a
    where a.company_id=p_company_id and a.id=p_adjustment_id
    for update;
  if not found or v_original.status<>'posted'
     or v_original.reversed_at is not null or v_original.reversal_adjustment_id is not null then
    raise exception using errcode='55000',message='Original inventory adjustment is no longer eligible for reversal cancellation';
  end if;

  if not exists (
    select 1 from public.organization_members m
    where m.organization_id=v_original.organization_id
      and m.user_id=v_actor and m.role in ('owner','admin','accountant')
  ) then
    raise exception using errcode='42501',message='Inventory reversal permission required';
  end if;

  -- The line guard permits deletion from an approved reversal only while its
  -- private request is still pending.
  delete from public.inventory_adjustment_lines l
    where l.company_id=p_company_id and l.adjustment_id=v_request.reversal_adjustment_id;

  delete from private.inventory_adjustment_reversal_requests req
    where req.id=v_request.id and req.posted_at is null;
  if not found then
    raise exception using errcode='40001',message='Inventory reversal request could not be cancelled';
  end if;

  delete from public.inventory_adjustments a
    where a.company_id=p_company_id and a.id=v_request.reversal_adjustment_id
      and a.status in ('draft','approved');
  if not found then
    raise exception using errcode='40001',message='Inventory reversal adjustment could not be cancelled';
  end if;

  insert into public.audit_events(
    organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details
  ) values (
    v_original.organization_id,p_company_id,v_actor,
    'inventory.adjustment_reversal_draft_cancelled','inventory_adjustment',p_adjustment_id,
    pg_catalog.jsonb_build_object('cancelled_reversal_adjustment_id',v_request.reversal_adjustment_id)
  );

  return query select p_adjustment_id,'cancelled'::text,v_request.reversal_adjustment_id;
end;
$function$;
revoke all on function private.cancel_inventory_adjustment_reversal(uuid,uuid) from public,anon,authenticated;
grant execute on function private.cancel_inventory_adjustment_reversal(uuid,uuid) to authenticated;

create or replace function public.create_inventory_adjustment_reversal(
 p_company_id uuid,p_adjustment_id uuid,p_reversal_number text,p_reversal_date date,p_reason text
)
returns table(adjustment_id uuid,status text,reversal_adjustment_id uuid,line_count integer)
language sql security invoker set search_path=''
as $function$
 select * from private.create_inventory_adjustment_reversal($1,$2,$3,$4,$5);
$function$;
revoke all on function public.create_inventory_adjustment_reversal(uuid,uuid,text,date,text) from public,anon,authenticated;
grant execute on function public.create_inventory_adjustment_reversal(uuid,uuid,text,date,text) to authenticated;

create or replace function public.cancel_inventory_adjustment_reversal(
 p_company_id uuid,p_adjustment_id uuid
)
returns table(adjustment_id uuid,status text,cancelled_reversal_adjustment_id uuid)
language sql security invoker set search_path=''
as $function$
 select * from private.cancel_inventory_adjustment_reversal($1,$2);
$function$;
revoke all on function public.cancel_inventory_adjustment_reversal(uuid,uuid) from public,anon,authenticated;
grant execute on function public.cancel_inventory_adjustment_reversal(uuid,uuid) to authenticated;
