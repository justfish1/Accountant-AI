-- Configurable, effective-dated tax code foundation.
-- Rates are deliberately tenant-configured; this migration does not assert statutory Egyptian rates.
create table public.company_tax_codes (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null,
 company_id uuid not null,
 code text not null check (code ~ '^[A-Z0-9][A-Z0-9_-]{0,39}$'),
 name text not null check (length(btrim(name)) between 1 and 160),
 tax_type text not null check (tax_type in ('output','input','both')),
 tax_category text not null check (tax_category in ('standard','reduced','zero_rated','exempt','out_of_scope','reverse_charge')),
 rate_percent numeric(9,6) not null check (rate_percent between 0 and 100),
 output_tax_account_id uuid,
 input_tax_account_id uuid,
 effective_from date not null,
 effective_to date,
 is_active boolean not null default true,
 created_by uuid not null references auth.users(id) on delete restrict,
 updated_by uuid not null references auth.users(id) on delete restrict,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 constraint company_tax_codes_company_code_start_key unique(company_id,code,effective_from),
 foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
 foreign key (company_id,output_tax_account_id) references public.accounts(company_id,id) on delete restrict,
 foreign key (company_id,input_tax_account_id) references public.accounts(company_id,id) on delete restrict,
 check (effective_to is null or effective_to>=effective_from),
 check ((tax_type in ('output','both') and output_tax_account_id is not null)
     or (tax_type='input' and output_tax_account_id is null)),
 check ((tax_type in ('input','both') and input_tax_account_id is not null)
     or (tax_type='output' and input_tax_account_id is null)),
 check (tax_category not in ('zero_rated','exempt','out_of_scope') or rate_percent=0)
);
create index company_tax_codes_company_active_idx
 on public.company_tax_codes(company_id,is_active,code,effective_from desc);
alter table public.company_tax_codes enable row level security;
create policy company_tax_codes_member_read on public.company_tax_codes for select to authenticated
 using (exists(select 1 from public.organization_members m
  where m.organization_id=company_tax_codes.organization_id and m.user_id=(select auth.uid())));
revoke all on public.company_tax_codes from anon,authenticated,public;
grant select on public.company_tax_codes to authenticated;
grant all on public.company_tax_codes to service_role;

create or replace function private.set_company_tax_code(
 p_organization_id uuid,p_company_id uuid,p_tax_code_id uuid,
 p_code text,p_name text,p_tax_type text,p_tax_category text,p_rate_percent numeric,
 p_output_tax_account_id uuid,p_input_tax_account_id uuid,
 p_effective_from date,p_effective_to date,p_is_active boolean
) returns table(tax_code_id uuid,code text,tax_type text,tax_category text,rate_percent numeric,
 output_tax_account_id uuid,input_tax_account_id uuid,effective_from date,effective_to date,is_active boolean)
language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid:=auth.uid();
 v_code text:=pg_catalog.upper(pg_catalog.btrim(p_code));
 v_old jsonb;
 v_id uuid;
 v_org uuid;
begin
 if v_actor is null or not exists(select 1 from public.organization_members m
  where m.organization_id=p_organization_id and m.user_id=v_actor
   and m.role in ('owner','admin','accountant')) then
  raise exception using errcode='42501',message='Tax configuration permission required';
 end if;
 if not exists(select 1 from public.companies c where c.id=p_company_id and c.organization_id=p_organization_id) then
  raise exception using errcode='22023',message='Company does not belong to organization';
 end if;
 if v_code is null or length(v_code) not between 1 and 40 then
  raise exception using errcode='22023',message='Invalid tax code configuration';
 end if;
 if pg_catalog.translate(v_code,'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-','')<>''
  or pg_catalog.strpos('ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789',pg_catalog.left(v_code,1))=0 then
  raise exception using errcode='22023',message='Invalid tax code configuration';
 end if;
 if p_name is null or length(pg_catalog.btrim(p_name)) not between 1 and 160 then
  raise exception using errcode='22023',message='Invalid tax code configuration';
 end if;
 if p_tax_type is null or p_tax_type not in ('output','input','both') then
  raise exception using errcode='22023',message='Invalid tax code configuration';
 end if;
 if p_tax_category is null or p_tax_category not in ('standard','reduced','zero_rated','exempt','out_of_scope','reverse_charge') then
  raise exception using errcode='22023',message='Invalid tax code configuration';
 end if;
 if p_rate_percent is null or p_rate_percent<0 or p_rate_percent>100 then
  raise exception using errcode='22023',message='Invalid tax code configuration';
 end if;
 if p_effective_from is null or (p_effective_to is not null and p_effective_to<p_effective_from) then
  raise exception using errcode='22023',message='Invalid tax code configuration';
 end if;
 if p_tax_category in ('zero_rated','exempt','out_of_scope') and p_rate_percent<>0 then
  raise exception using errcode='22023',message='Invalid tax code configuration';
 end if;
 if p_tax_type in ('output','both') then
  if p_output_tax_account_id is null or not exists(select 1 from public.accounts a
   where a.id=p_output_tax_account_id and a.company_id=p_company_id
    and a.organization_id=p_organization_id and a.account_type='liability' and a.is_active) then
   raise exception using errcode='22023',message='Output tax requires an active same-company liability account';
  end if;
 elsif p_output_tax_account_id is not null then
  raise exception using errcode='22023',message='Input-only tax code cannot have an output tax account';
 end if;
 if p_tax_type in ('input','both') then
  if p_input_tax_account_id is null or not exists(select 1 from public.accounts a
   where a.id=p_input_tax_account_id and a.company_id=p_company_id
    and a.organization_id=p_organization_id and a.account_type='asset' and a.is_active) then
   raise exception using errcode='22023',message='Input tax requires an active same-company asset account';
  end if;
 elsif p_input_tax_account_id is not null then
  raise exception using errcode='22023',message='Output-only tax code cannot have an input tax account';
 end if;

 perform 1 from public.companies c where c.id=p_company_id and c.organization_id=p_organization_id for update;
 if p_tax_code_id is not null then
  select tc.organization_id,pg_catalog.jsonb_build_object('code',tc.code,'name',tc.name,
   'tax_type',tc.tax_type,'tax_category',tc.tax_category,'rate_percent',tc.rate_percent,
   'output_tax_account_id',tc.output_tax_account_id,'input_tax_account_id',tc.input_tax_account_id,
   'effective_from',tc.effective_from,'effective_to',tc.effective_to,'is_active',tc.is_active)
   into v_org,v_old from public.company_tax_codes tc
   where tc.id=p_tax_code_id and tc.company_id=p_company_id for update;
  if v_org is null or v_org<>p_organization_id then
   raise exception using errcode='22023',message='Tax code was not found for this company';
  end if;
 end if;
 if exists(select 1 from public.company_tax_codes tc
  where tc.company_id=p_company_id and tc.code=v_code
   and (p_tax_code_id is null or tc.id<>p_tax_code_id)
   and tc.effective_from<=coalesce(p_effective_to,'infinity'::date)
   and coalesce(tc.effective_to,'infinity'::date)>=p_effective_from) then
  raise exception using errcode='23505',message='Tax code effective dates cannot overlap';
 end if;

 if p_tax_code_id is null then
  insert into public.company_tax_codes(organization_id,company_id,code,name,tax_type,tax_category,
   rate_percent,output_tax_account_id,input_tax_account_id,effective_from,effective_to,is_active,created_by,updated_by)
  values(p_organization_id,p_company_id,v_code,pg_catalog.btrim(p_name),p_tax_type,p_tax_category,
   p_rate_percent,p_output_tax_account_id,p_input_tax_account_id,p_effective_from,p_effective_to,
   coalesce(p_is_active,true),v_actor,v_actor) returning id into v_id;
 else
  update public.company_tax_codes tc set code=v_code,name=pg_catalog.btrim(p_name),tax_type=p_tax_type,
   tax_category=p_tax_category,rate_percent=p_rate_percent,output_tax_account_id=p_output_tax_account_id,
   input_tax_account_id=p_input_tax_account_id,effective_from=p_effective_from,effective_to=p_effective_to,
   is_active=coalesce(p_is_active,true),updated_by=v_actor,updated_at=pg_catalog.now()
   where tc.id=p_tax_code_id and tc.company_id=p_company_id returning id into v_id;
 end if;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(p_organization_id,p_company_id,v_actor,
  case when p_tax_code_id is null then 'tax.tax_code_created' else 'tax.tax_code_updated' end,
  'company_tax_code',v_id,pg_catalog.jsonb_build_object('before',v_old,'after',pg_catalog.jsonb_build_object(
   'code',v_code,'name',pg_catalog.btrim(p_name),'tax_type',p_tax_type,'tax_category',p_tax_category,
   'rate_percent',p_rate_percent,'output_tax_account_id',p_output_tax_account_id,
   'input_tax_account_id',p_input_tax_account_id,'effective_from',p_effective_from,
   'effective_to',p_effective_to,'is_active',coalesce(p_is_active,true))));
 return query select tc.id,tc.code,tc.tax_type,tc.tax_category,tc.rate_percent,
  tc.output_tax_account_id,tc.input_tax_account_id,tc.effective_from,tc.effective_to,tc.is_active
  from public.company_tax_codes tc where tc.id=v_id;
end;
$function$;
revoke all on function private.set_company_tax_code(uuid,uuid,uuid,text,text,text,text,numeric,uuid,uuid,date,date,boolean)
 from public,anon,authenticated;
grant execute on function private.set_company_tax_code(uuid,uuid,uuid,text,text,text,text,numeric,uuid,uuid,date,date,boolean)
 to authenticated;
create or replace function public.set_company_tax_code(
 p_organization_id uuid,p_company_id uuid,p_tax_code_id uuid,
 p_code text,p_name text,p_tax_type text,p_tax_category text,p_rate_percent numeric,
 p_output_tax_account_id uuid,p_input_tax_account_id uuid,
 p_effective_from date,p_effective_to date,p_is_active boolean
) returns table(tax_code_id uuid,code text,tax_type text,tax_category text,rate_percent numeric,
 output_tax_account_id uuid,input_tax_account_id uuid,effective_from date,effective_to date,is_active boolean)
language sql security invoker set search_path=''
as $function$ select * from private.set_company_tax_code($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13); $function$;
revoke all on function public.set_company_tax_code(uuid,uuid,uuid,text,text,text,text,numeric,uuid,uuid,date,date,boolean)
 from public,anon,authenticated;
grant execute on function public.set_company_tax_code(uuid,uuid,uuid,text,text,text,text,numeric,uuid,uuid,date,date,boolean)
 to authenticated;

  or p_name is null or length(pg_catalog.btrim(p_name)) not between 1 and 160
  or p_tax_type is null or p_tax_type not in ('output','input','both')
  or p_tax_category is null or p_tax_category not in ('standard','reduced','zero_rated','exempt','out_of_scope','reverse_charge')
  or p_rate_percent is null or p_rate_percent<0 or p_rate_percent>100
  or p_effective_from is null or (p_effective_to is not null and p_effective_to<p_effective_from)
  or (p_tax_category in ('zero_rated','exempt','out_of_scope') and p_rate_percent<>0)
 then raise exception using errcode='22023',message='Invalid tax code configuration'; end if;
 if p_tax_type in ('output','both') then
  if p_output_tax_account_id is null or not exists(select 1 from public.accounts a
   where a.id=p_output_tax_account_id and a.company_id=p_company_id
    and a.organization_id=p_organization_id and a.account_type='liability' and a.is_active) then
   raise exception using errcode='22023',message='Output tax requires an active same-company liability account';
  end if;
 elsif p_output_tax_account_id is not null then
  raise exception using errcode='22023',message='Input-only tax code cannot have an output tax account';
 end if;
 if p_tax_type in ('input','both') then
  if p_input_tax_account_id is null or not exists(select 1 from public.accounts a
   where a.id=p_input_tax_account_id and a.company_id=p_company_id
    and a.organization_id=p_organization_id and a.account_type='asset' and a.is_active) then
   raise exception using errcode='22023',message='Input tax requires an active same-company asset account';
  end if;
 elsif p_input_tax_account_id is not null then
  raise exception using errcode='22023',message='Output-only tax code cannot have an input tax account';
 end if;

 perform 1 from public.companies c where c.id=p_company_id and c.organization_id=p_organization_id for update;
 if p_tax_code_id is not null then
  select tc.organization_id,pg_catalog.jsonb_build_object('code',tc.code,'name',tc.name,
   'tax_type',tc.tax_type,'tax_category',tc.tax_category,'rate_percent',tc.rate_percent,
   'output_tax_account_id',tc.output_tax_account_id,'input_tax_account_id',tc.input_tax_account_id,
   'effective_from',tc.effective_from,'effective_to',tc.effective_to,'is_active',tc.is_active)
   into v_org,v_old from public.company_tax_codes tc
   where tc.id=p_tax_code_id and tc.company_id=p_company_id for update;
  if v_org is null or v_org<>p_organization_id then
   raise exception using errcode='22023',message='Tax code was not found for this company';
  end if;
 end if;
 if exists(select 1 from public.company_tax_codes tc
  where tc.company_id=p_company_id and tc.code=v_code
   and (p_tax_code_id is null or tc.id<>p_tax_code_id)
   and tc.effective_from<=coalesce(p_effective_to,'infinity'::date)
   and coalesce(tc.effective_to,'infinity'::date)>=p_effective_from) then
  raise exception using errcode='23505',message='Tax code effective dates cannot overlap';
 end if;

 if p_tax_code_id is null then
  insert into public.company_tax_codes(organization_id,company_id,code,name,tax_type,tax_category,
   rate_percent,output_tax_account_id,input_tax_account_id,effective_from,effective_to,is_active,created_by,updated_by)
  values(p_organization_id,p_company_id,v_code,pg_catalog.btrim(p_name),p_tax_type,p_tax_category,
   p_rate_percent,p_output_tax_account_id,p_input_tax_account_id,p_effective_from,p_effective_to,
   coalesce(p_is_active,true),v_actor,v_actor) returning id into v_id;
 else
  update public.company_tax_codes tc set code=v_code,name=pg_catalog.btrim(p_name),tax_type=p_tax_type,
   tax_category=p_tax_category,rate_percent=p_rate_percent,output_tax_account_id=p_output_tax_account_id,
   input_tax_account_id=p_input_tax_account_id,effective_from=p_effective_from,effective_to=p_effective_to,
   is_active=coalesce(p_is_active,true),updated_by=v_actor,updated_at=pg_catalog.now()
   where tc.id=p_tax_code_id and tc.company_id=p_company_id returning id into v_id;
 end if;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(p_organization_id,p_company_id,v_actor,
  case when p_tax_code_id is null then 'tax.tax_code_created' else 'tax.tax_code_updated' end,
  'company_tax_code',v_id,pg_catalog.jsonb_build_object('before',v_old,'after',pg_catalog.jsonb_build_object(
   'code',v_code,'name',pg_catalog.btrim(p_name),'tax_type',p_tax_type,'tax_category',p_tax_category,
   'rate_percent',p_rate_percent,'output_tax_account_id',p_output_tax_account_id,
   'input_tax_account_id',p_input_tax_account_id,'effective_from',p_effective_from,
   'effective_to',p_effective_to,'is_active',coalesce(p_is_active,true))));
 return query select tc.id,tc.code,tc.tax_type,tc.tax_category,tc.rate_percent,
  tc.output_tax_account_id,tc.input_tax_account_id,tc.effective_from,tc.effective_to,tc.is_active
  from public.company_tax_codes tc where tc.id=v_id;
end;
$function$;
revoke all on function private.set_company_tax_code(uuid,uuid,uuid,text,text,text,text,numeric,uuid,uuid,date,date,boolean)
 from public,anon,authenticated;
grant execute on function private.set_company_tax_code(uuid,uuid,uuid,text,text,text,text,numeric,uuid,uuid,date,date,boolean)
 to authenticated;
create or replace function public.set_company_tax_code(
 p_organization_id uuid,p_company_id uuid,p_tax_code_id uuid,
 p_code text,p_name text,p_tax_type text,p_tax_category text,p_rate_percent numeric,
 p_output_tax_account_id uuid,p_input_tax_account_id uuid,
 p_effective_from date,p_effective_to date,p_is_active boolean
) returns table(tax_code_id uuid,code text,tax_type text,tax_category text,rate_percent numeric,
 output_tax_account_id uuid,input_tax_account_id uuid,effective_from date,effective_to date,is_active boolean)
language sql security invoker set search_path=''
as $function$ select * from private.set_company_tax_code($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13); $function$;
revoke all on function public.set_company_tax_code(uuid,uuid,uuid,text,text,text,text,numeric,uuid,uuid,date,date,boolean)
 from public,anon,authenticated;
grant execute on function public.set_company_tax_code(uuid,uuid,uuid,text,text,text,text,numeric,uuid,uuid,date,date,boolean)
 to authenticated;
