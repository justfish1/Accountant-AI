-- Preserve exact GL history when reversing a posted inventory adjustment.
-- The reversal adjustment receives a draft journal copied from the original journal
-- with debit/credit sides swapped; stock can post only after that journal posts.

create or replace view public.inventory_valuation
with (security_invoker=true) as
select a.organization_id,a.company_id,a.warehouse_id,a.item_id,
  sum(case when a.movement_type='receipt' then a.quantity else -a.quantity end)::numeric(20,4) as quantity_on_hand,
  sum(case when a.movement_type='receipt' then a.extended_cost else -a.extended_cost end)::numeric(20,4) as inventory_value,
  case when sum(case when a.movement_type='receipt' then a.quantity else -a.quantity end)>0
    then round(sum(case when a.movement_type='receipt' then a.extended_cost else -a.extended_cost end) /
      sum(case when a.movement_type='receipt' then a.quantity else -a.quantity end),4)
    else 0::numeric end as weighted_average_unit_cost
from public.inventory_cost_allocations a
join public.inventory_adjustments h on h.id=a.adjustment_id and h.company_id=a.company_id
where h.status in ('posted','reversed')
group by a.organization_id,a.company_id,a.warehouse_id,a.item_id;
grant select on public.inventory_valuation to authenticated;

create or replace function private.create_inventory_adjustment_journal(p_company_id uuid,p_adjustment_id uuid)
returns table(adjustment_id uuid,journal_entry_id uuid,journal_status text,total_cost numeric)
language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid:=auth.uid();
 v_org uuid;
 v_date date;
 v_number text;
 v_warehouse uuid;
 v_period uuid;
 v_line record;
 v_qty numeric;
 v_value numeric;
 v_avg numeric;
 v_cost numeric;
 v_amount numeric;
 v_lines jsonb:='[]'::jsonb;
 v_costs jsonb:='[]'::jsonb;
 v_journal uuid;
 v_original_journal uuid;
 v_original_adjustment uuid;
 v_original_status text;
 v_original_journal_status text;
 v_total numeric:=0;
 v_n integer:=0;
 v_is_reversal boolean:=false;
begin
 select a.organization_id,a.adjustment_date,a.adjustment_number,a.warehouse_id,a.journal_entry_id
 into v_org,v_date,v_number,v_warehouse,v_journal
 from public.inventory_adjustments a
 where a.id=p_adjustment_id and a.company_id=p_company_id and a.status='approved'
 for update;
 if v_org is null then raise exception using errcode='22023',message='Approved inventory adjustment not found'; end if;
 if not exists(select 1 from public.organization_members m where m.organization_id=v_org
   and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
  raise exception using errcode='42501',message='Inventory costing permission required';
 end if;
 perform 1 from public.companies c where c.id=p_company_id and c.organization_id=v_org for update;

 select req.adjustment_id,orig.journal_entry_id,orig.status,je.status
 into v_original_adjustment,v_original_journal,v_original_status,v_original_journal_status
 from private.inventory_adjustment_reversal_requests req
 join public.inventory_adjustments orig
   on orig.company_id=req.company_id and orig.id=req.adjustment_id
 join public.journal_entries je
   on je.company_id=orig.company_id and je.id=orig.journal_entry_id
 where req.company_id=p_company_id and req.reversal_adjustment_id=p_adjustment_id
   and req.posted_at is null
 for update of req,orig;
 v_is_reversal:=found;

 if v_is_reversal then
   if v_original_status<>'posted' or v_original_journal is null
      or v_original_journal_status<>'posted' then
     raise exception using errcode='55000',message='Original inventory journal must remain posted before its reversal can be costed';
   end if;

   -- Idempotently return the already-created reversal journal.
   if v_journal is not null then
     select je.status,coalesce(sum(jl.debit),0)
       into v_original_journal_status,v_total
       from public.journal_entries je
       join public.journal_entry_lines jl on jl.company_id=je.company_id and jl.journal_entry_id=je.id
       where je.company_id=p_company_id and je.id=v_journal
       group by je.status;
     return query select p_adjustment_id,v_journal,v_original_journal_status,v_total;
     return;
   end if;

   -- Reversal stock lines must still exactly offset the original source lines.
   if (select count(*) from public.inventory_adjustment_lines l
       where l.company_id=p_company_id and l.adjustment_id=v_original_adjustment)
      <> (select count(*) from public.inventory_adjustment_lines l
       where l.company_id=p_company_id and l.adjustment_id=p_adjustment_id)
      or exists (
        select 1
        from public.inventory_adjustment_lines ol
        left join public.inventory_adjustment_lines rl
          on rl.company_id=ol.company_id and rl.adjustment_id=p_adjustment_id and rl.item_id=ol.item_id
        where ol.company_id=p_company_id and ol.adjustment_id=v_original_adjustment
          and (rl.id is null or rl.quantity<>ol.quantity
            or rl.movement_type<>case when ol.movement_type='receipt' then 'issue' else 'receipt' end)
      ) then
     raise exception using errcode='55000',message='Inventory reversal lines must exactly offset the original adjustment';
   end if;

   -- A reversal of a receipt is an issue: ensure both quantity and valued stock
   -- remain sufficient before allowing the exact GL reversal draft to be created.
   if exists (
     select 1
     from public.inventory_adjustment_lines rl
     where rl.company_id=p_company_id and rl.adjustment_id=p_adjustment_id
       and rl.movement_type='issue'
       and not exists (
         select 1
         from public.inventory_cost_allocations ca
         join public.inventory_adjustments h on h.company_id=ca.company_id and h.id=ca.adjustment_id
         where ca.company_id=p_company_id and ca.warehouse_id=v_warehouse
           and ca.item_id=rl.item_id and h.status in ('posted','reversed')
         group by ca.item_id
         having sum(case when ca.movement_type='receipt' then ca.quantity else -ca.quantity end)>=rl.quantity
           and sum(case when ca.movement_type='receipt' then ca.extended_cost else -ca.extended_cost end)>=(
             select coalesce(sum(orig_ca.extended_cost),0)
             from public.inventory_adjustment_lines orig_line
             join public.inventory_cost_allocations orig_ca
               on orig_ca.company_id=orig_line.company_id and orig_ca.adjustment_line_id=orig_line.id
             where orig_line.company_id=p_company_id
               and orig_line.adjustment_id=v_original_adjustment
               and orig_line.item_id=rl.item_id
           )
       )
   ) then
     raise exception using errcode='22023',message='Insufficient valued on-hand stock for inventory issue';
   end if;

   select ap.id into v_period from public.accounting_periods ap
   where ap.company_id=p_company_id and ap.organization_id=v_org and ap.status='open'
     and v_date between ap.starts_on and ap.ends_on
   order by ap.starts_on desc limit 1;
   if v_period is null then
     raise exception using errcode='22023',message='Inventory adjustment date must be inside an open accounting period';
   end if;

   select coalesce(jsonb_agg(
     jsonb_build_object(
       'account_id',l.account_id,
       'debit',l.credit,
       'credit',l.debit,
       'description',coalesce(l.description,'Inventory reversal')
     ) order by l.line_number
   ),'[]'::jsonb),coalesce(sum(l.debit),0),count(*)::integer
   into v_lines,v_total,v_n
   from public.journal_entry_lines l
   where l.company_id=p_company_id and l.journal_entry_id=v_original_journal;
   if v_n<2 or v_total<=0 then
     raise exception using errcode='22023',message='Original inventory journal has no balanced lines to reverse';
   end if;

   select j.entry_id into v_journal
   from private.create_journal_draft(
     v_org,p_company_id,v_period,v_date,
     'Inventory reversal '||v_number||' of '||v_original_adjustment::text,v_lines
   ) j;

   -- Carry the original cost allocations forward exactly, changing only the
   -- stock movement direction and linking them to the new reversal journal.
   insert into public.inventory_cost_allocations(
     organization_id,company_id,adjustment_id,adjustment_line_id,item_id,warehouse_id,
     movement_type,quantity,unit_cost,extended_cost,journal_entry_id
   )
   select orig_ca.organization_id,orig_ca.company_id,p_adjustment_id,rev_line.id,
     orig_ca.item_id,orig_ca.warehouse_id,
     case when orig_ca.movement_type='receipt' then 'issue' else 'receipt' end,
     orig_ca.quantity,orig_ca.unit_cost,orig_ca.extended_cost,v_journal
   from public.inventory_cost_allocations orig_ca
   join public.inventory_adjustment_lines orig_line
     on orig_line.company_id=orig_ca.company_id and orig_line.id=orig_ca.adjustment_line_id
   join public.inventory_adjustment_lines rev_line
     on rev_line.company_id=orig_line.company_id
    and rev_line.adjustment_id=p_adjustment_id and rev_line.item_id=orig_line.item_id
   where orig_ca.company_id=p_company_id and orig_ca.adjustment_id=v_original_adjustment;

   if (select count(*) from public.inventory_cost_allocations ca
       where ca.company_id=p_company_id and ca.adjustment_id=p_adjustment_id)
      <> (select count(*) from public.inventory_adjustment_lines l
       where l.company_id=p_company_id and l.adjustment_id=p_adjustment_id) then
     raise exception using errcode='55000',message='Original inventory cost allocations are incomplete; reversal journal cannot be created';
   end if;

   update public.inventory_adjustments as ia
     set journal_entry_id=v_journal
     where ia.company_id=p_company_id and ia.id=p_adjustment_id and ia.journal_entry_id is null;
   if not found then
     raise exception using errcode='40001',message='Inventory reversal journal linkage changed concurrently';
   end if;

   insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
   values(v_org,p_company_id,v_actor,'inventory.adjustment_reversal_journal_created','inventory_adjustment',p_adjustment_id,
     jsonb_build_object('original_adjustment_id',v_original_adjustment,
       'original_journal_entry_id',v_original_journal,'reversal_journal_entry_id',v_journal,
       'line_count',v_n,'total_cost',v_total,'exact_source_journal_reversal',true));
   return query select p_adjustment_id,v_journal,'draft'::text,v_total;
   return;
 end if;

 if v_journal is not null then
   raise exception using errcode='22023',message='Inventory adjustment already has a linked journal';
 end if;
 if exists(select 1 from public.inventory_adjustments a
   join public.journal_entries je on je.id=a.journal_entry_id and je.company_id=a.company_id
   where a.company_id=p_company_id and a.status not in ('posted','reversed') and a.id<>p_adjustment_id) then
  raise exception using errcode='55000',message='Post the existing costed inventory adjustment before costing another adjustment';
 end if;
 select ap.id into v_period from public.accounting_periods ap
 where ap.company_id=p_company_id and ap.organization_id=v_org and ap.status='open'
   and v_date between ap.starts_on and ap.ends_on
 order by ap.starts_on desc limit 1;
 if v_period is null then raise exception using errcode='22023',message='Inventory adjustment date must be inside an open accounting period'; end if;

 for v_line in
  select l.id,l.item_id,l.movement_type,l.quantity,l.unit_cost,
    i.inventory_asset_account_id,i.cogs_account_id,i.receipt_clearing_account_id
  from public.inventory_adjustment_lines l
  join public.inventory_items i on i.id=l.item_id and i.company_id=l.company_id
  where l.adjustment_id=p_adjustment_id and l.company_id=p_company_id
  order by l.item_id,l.line_number
 loop
  if v_line.inventory_asset_account_id is null or v_line.cogs_account_id is null or v_line.receipt_clearing_account_id is null then
   raise exception using errcode='22023',message='Inventory item account mapping is incomplete';
  end if;
  if v_line.movement_type='receipt' then
   v_cost:=v_line.unit_cost;
   v_amount:=round(v_line.quantity*v_cost,4);
   v_lines:=v_lines || jsonb_build_array(
    jsonb_build_object('account_id',v_line.inventory_asset_account_id,'debit',v_amount,'credit',0,'description','Inventory receipt'),
    jsonb_build_object('account_id',v_line.receipt_clearing_account_id,'debit',0,'credit',v_amount,'description','Inventory receipt clearing'));
  else
   select coalesce(sum(case when ca.movement_type='receipt' then ca.quantity else -ca.quantity end),0),
          coalesce(sum(case when ca.movement_type='receipt' then ca.extended_cost else -ca.extended_cost end),0)
   into v_qty,v_value
   from public.inventory_cost_allocations ca
   join public.inventory_adjustments h on h.id=ca.adjustment_id and h.company_id=ca.company_id
   where ca.company_id=p_company_id and ca.warehouse_id=v_warehouse and ca.item_id=v_line.item_id
     and h.status in ('posted','reversed');
   if v_qty<v_line.quantity or v_qty<=0 or v_value<=0 then
    raise exception using errcode='22023',message='Insufficient valued on-hand stock for inventory issue';
   end if;
   v_avg:=round(v_value/v_qty,4);
   v_cost:=v_avg;
   v_amount:=round(v_line.quantity*v_cost,4);
   v_lines:=v_lines || jsonb_build_array(
    jsonb_build_object('account_id',v_line.cogs_account_id,'debit',v_amount,'credit',0,'description','Cost of goods sold'),
    jsonb_build_object('account_id',v_line.inventory_asset_account_id,'debit',0,'credit',v_amount,'description','Inventory issue'));
  end if;
  v_costs:=v_costs || jsonb_build_array(jsonb_build_object(
   'line_id',v_line.id,'item_id',v_line.item_id,'movement_type',v_line.movement_type,
   'quantity',v_line.quantity,'unit_cost',v_cost,'extended_cost',v_amount));
  v_total:=v_total+v_amount; v_n:=v_n+1;
 end loop;
 if v_n=0 then raise exception using errcode='22023',message='Inventory adjustment has no lines'; end if;
 select j.entry_id into v_journal from private.create_journal_draft(
  v_org,p_company_id,v_period,v_date,'Inventory adjustment '||v_number,v_lines) j;
 for v_line in select value as data from jsonb_array_elements(v_costs) loop
  insert into public.inventory_cost_allocations(organization_id,company_id,adjustment_id,adjustment_line_id,
   item_id,warehouse_id,movement_type,quantity,unit_cost,extended_cost,journal_entry_id)
  values(v_org,p_company_id,p_adjustment_id,(v_line.data->>'line_id')::uuid,(v_line.data->>'item_id')::uuid,
   v_warehouse,v_line.data->>'movement_type',(v_line.data->>'quantity')::numeric,(v_line.data->>'unit_cost')::numeric,
   (v_line.data->>'extended_cost')::numeric,v_journal);
 end loop;
 update public.inventory_adjustments as ia
   set journal_entry_id=v_journal
   where ia.id=p_adjustment_id and ia.company_id=p_company_id;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(v_org,p_company_id,v_actor,'inventory.adjustment_journal_created','inventory_adjustment',p_adjustment_id,
  jsonb_build_object('journal_entry_id',v_journal,'line_count',v_n,'total_cost',v_total));
 return query select p_adjustment_id,v_journal,'draft'::text,v_total;
end;
$function$;

revoke all on function private.create_inventory_adjustment_journal(uuid,uuid) from public,anon,authenticated;
grant execute on function private.create_inventory_adjustment_journal(uuid,uuid) to authenticated;


-- Cancelling an unposted inventory reversal must also remove its linked
-- reversal journal draft and copied cost allocations. A posted journal is
-- never cancellable through this workflow.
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
  v_journal_status text;
  v_original record;
begin
  if v_actor is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;

  select req.id,req.organization_id,req.reversal_adjustment_id,rev.journal_entry_id
    into v_request
    from private.inventory_adjustment_reversal_requests req
    join public.inventory_adjustments rev
      on rev.company_id=req.company_id and rev.id=req.reversal_adjustment_id
    where req.company_id=p_company_id and req.adjustment_id=p_adjustment_id
      and req.posted_at is null
    for update of req,rev;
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

  if v_request.journal_entry_id is not null then
    select je.status into v_journal_status
      from public.journal_entries je
      where je.company_id=p_company_id and je.id=v_request.journal_entry_id
      for update;
    if not found or v_journal_status not in ('draft','approved') then
      raise exception using errcode='55000',message='A posted inventory reversal journal cannot be cancelled';
    end if;

    delete from public.inventory_cost_allocations ca
      where ca.company_id=p_company_id and ca.adjustment_id=v_request.reversal_adjustment_id;

    update public.inventory_adjustments a
      set journal_entry_id=null
      where a.company_id=p_company_id and a.id=v_request.reversal_adjustment_id
        and a.status in ('draft','approved');
    if not found then
      raise exception using errcode='40001',message='Inventory reversal journal link changed concurrently';
    end if;

    delete from public.journal_entry_lines jl
      where jl.company_id=p_company_id and jl.journal_entry_id=v_request.journal_entry_id;
    delete from public.journal_entries je
      where je.company_id=p_company_id and je.id=v_request.journal_entry_id
        and je.status in ('draft','approved');
    if not found then
      raise exception using errcode='40001',message='Unposted inventory reversal journal could not be cancelled';
    end if;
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
    pg_catalog.jsonb_build_object(
      'cancelled_reversal_adjustment_id',v_request.reversal_adjustment_id,
      'cancelled_reversal_journal_entry_id',v_request.journal_entry_id
    )
  );

  return query select p_adjustment_id,'cancelled'::text,v_request.reversal_adjustment_id;
end;
$function$;

revoke all on function private.cancel_inventory_adjustment_reversal(uuid,uuid) from public,anon,authenticated;
grant execute on function private.cancel_inventory_adjustment_reversal(uuid,uuid) to authenticated;
