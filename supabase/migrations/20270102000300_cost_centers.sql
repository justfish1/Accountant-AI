-- Cost centers: an optional dimension on revenue and expense journal lines.
-- Lines are tagged while the entry is a draft, so approval and posting freeze the tag.
create table public.cost_centers (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  code text not null check (code=btrim(code) and length(code) between 1 and 30),
  name text not null check (length(btrim(name)) between 1 and 160),
  is_active boolean not null default true,
  created_by uuid not null,
  created_at timestamptz not null default now(),
  unique (company_id,code),
  unique (company_id,id),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict
);
alter table public.cost_centers enable row level security;
revoke all on public.cost_centers from anon,authenticated;
grant select on public.cost_centers to authenticated;
create policy cost_centers_member_read on public.cost_centers for select to authenticated
  using (exists(select 1 from public.organization_members m
    where m.organization_id=cost_centers.organization_id and m.user_id=(select auth.uid())));

alter table public.journal_entry_lines add column cost_center_id uuid;
alter table public.journal_entry_lines add constraint journal_entry_lines_cost_center_fk
  foreign key (company_id,cost_center_id) references public.cost_centers(company_id,id) on delete restrict;

-- A reversal must cancel the same cost center as the line it reverses.
create or replace function private.copy_reversal_cost_center()
returns trigger language plpgsql security definer set search_path=''
as $function$
begin
  if new.cost_center_id is null then
    select o.cost_center_id into new.cost_center_id
    from public.journal_entries e
    join public.journal_entry_lines o on o.company_id=e.company_id and o.journal_entry_id=e.reversal_of_entry_id
    where e.id=new.journal_entry_id and e.company_id=new.company_id
      and o.line_number=new.line_number and o.account_id=new.account_id;
  end if;
  return new;
end;
$function$;
revoke all on function private.copy_reversal_cost_center() from public,anon,authenticated;
create trigger copy_reversal_cost_center before insert on public.journal_entry_lines
  for each row execute function private.copy_reversal_cost_center();

create or replace function private.create_cost_center(p_company_id uuid,p_code text,p_name text)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_id uuid;
begin
  select c.organization_id into v_org from public.companies c where c.id=p_company_id;
  if v_org is null or v_actor is null or not exists(select 1 from public.organization_members m
    where m.organization_id=v_org and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;
  insert into public.cost_centers(organization_id,company_id,code,name,created_by)
  values(v_org,p_company_id,btrim(p_code),btrim(p_name),v_actor) returning id into v_id;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id)
  values(v_org,p_company_id,v_actor,'cost_center.created','cost_center',v_id);
  return v_id;
end;
$function$;

create or replace function private.set_journal_line_cost_center(p_company_id uuid,p_line_id uuid,p_cost_center_id uuid)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_entry uuid; v_status text; v_reversal uuid; v_type text;
begin
  select e.organization_id,e.id into v_org,v_entry
  from public.journal_entry_lines l
  join public.journal_entries e on e.id=l.journal_entry_id and e.company_id=l.company_id
  where l.id=p_line_id and l.company_id=p_company_id;
  if v_org is null or v_actor is null or not exists(select 1 from public.organization_members m
    where m.organization_id=v_org and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;
  -- Lock the entry so it cannot be approved while the line changes.
  select e.status,e.reversal_of_entry_id into v_status,v_reversal
    from public.journal_entries e where e.id=v_entry for update;
  select a.account_type into v_type from public.journal_entry_lines l
    join public.accounts a on a.id=l.account_id and a.company_id=l.company_id
    where l.id=p_line_id;
  if v_status<>'draft' or v_reversal is not null then
    raise exception using errcode='22023',message='Cost centers can only change on original draft entries';
  end if;
  if v_type not in ('revenue','expense') then
    raise exception using errcode='22023',message='Cost centers apply to revenue and expense lines only';
  end if;
  if p_cost_center_id is not null and not exists(select 1 from public.cost_centers c
    where c.id=p_cost_center_id and c.company_id=p_company_id and c.is_active) then
    raise exception using errcode='22023',message='Cost center not available';
  end if;
  update public.journal_entry_lines set cost_center_id=p_cost_center_id where id=p_line_id;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_org,p_company_id,v_actor,'journal_entry.cost_center_set','journal_entry',v_entry,
    pg_catalog.jsonb_build_object('line_id',p_line_id,'cost_center_id',p_cost_center_id));
  return p_line_id;
end;
$function$;

create or replace function public.create_cost_center(p_company_id uuid,p_code text,p_name text)
returns uuid language sql security invoker set search_path=''
as $function$ select private.create_cost_center($1,$2,$3); $function$;
create or replace function public.set_journal_line_cost_center(p_company_id uuid,p_line_id uuid,p_cost_center_id uuid)
returns uuid language sql security invoker set search_path=''
as $function$ select private.set_journal_line_cost_center($1,$2,$3); $function$;

create or replace function public.get_draft_cost_center_lines(p_company_id uuid)
returns table(line_id uuid,entry_number bigint,entry_date date,description text,account_code text,account_name text,
  debit numeric,credit numeric,cost_center_id uuid)
language sql stable security invoker set search_path=''
as $function$
  select l.id,e.entry_number,e.entry_date,e.description,a.code,a.name,l.debit,l.credit,l.cost_center_id
  from public.journal_entries e
  join public.journal_entry_lines l on l.company_id=e.company_id and l.journal_entry_id=e.id
  join public.accounts a on a.company_id=l.company_id and a.id=l.account_id
  where e.company_id=$1 and e.status='draft' and e.reversal_of_entry_id is null
    and a.account_type in ('revenue','expense')
  order by e.entry_number desc,l.line_number limit 200;
$function$;

create or replace function public.get_cost_center_report(p_company_id uuid,p_from date,p_to date)
returns table(cost_center_id uuid,code text,name text,revenue numeric,expense numeric,net numeric)
language sql stable security invoker set search_path=''
as $function$
  select c.id,c.code,c.name,
    coalesce(sum(l.credit-l.debit) filter(where a.account_type='revenue'),0),
    coalesce(sum(l.debit-l.credit) filter(where a.account_type='expense'),0),
    coalesce(sum(l.credit-l.debit),0)
  from public.journal_entries e
  join public.journal_entry_lines l on l.company_id=e.company_id and l.journal_entry_id=e.id
  join public.accounts a on a.company_id=l.company_id and a.id=l.account_id
  left join public.cost_centers c on c.company_id=l.company_id and c.id=l.cost_center_id
  where e.company_id=$1 and e.status='posted' and e.entry_date between $2 and $3
    and a.account_type in ('revenue','expense')
  group by c.id,c.code,c.name
  order by c.code nulls last;
$function$;

do $grants$
declare f text;
begin
  foreach f in array array[
    'private.create_cost_center(uuid,text,text)','public.create_cost_center(uuid,text,text)',
    'private.set_journal_line_cost_center(uuid,uuid,uuid)','public.set_journal_line_cost_center(uuid,uuid,uuid)',
    'public.get_draft_cost_center_lines(uuid)','public.get_cost_center_report(uuid,date,date)'] loop
    execute 'revoke all on function '||f||' from public,anon,authenticated';
    execute 'grant execute on function '||f||' to authenticated';
  end loop;
end $grants$;
