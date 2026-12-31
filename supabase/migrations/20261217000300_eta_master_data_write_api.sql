-- Authenticated, audited creation and pending-draft editing for ETA master data.
-- Approved mappings are immutable; all submitted codes remain taxpayer-provided.
create or replace function private.save_eta_master_data_mapping(
  p_company_id uuid,
  p_mapping_kind text,
  p_payload jsonb,
  p_mapping_id uuid default null
) returns table(mapping_kind text,mapping_id uuid,status text)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_org uuid;
  v_role text;
  v_id uuid;
  v_row_org uuid;
  v_row_creator uuid;
  v_branch text;
  v_issuer text;
  v_taxpayer text;
  v_legal text;
  v_activity text;
  v_address jsonb;
  v_partner uuid;
  v_party_type text;
  v_party_id text;
  v_item uuid;
  v_item_type text;
  v_item_code text;
  v_unit text;
  v_tax uuid;
  v_tax_type text;
  v_sub_type text;
  v_allowed text[];
begin
  if v_actor is null then
    raise exception using errcode='42501',message='Authentication required';
  end if;
  select c.organization_id into v_org
    from public.companies c where c.id=p_company_id;
  if v_org is null then
    raise exception using errcode='42501',message='Company access denied';
  end if;
  select m.role into v_role from public.organization_members m
    where m.organization_id=v_org and m.user_id=v_actor;
  if v_role is null or v_role not in ('owner','admin','accountant') then
    raise exception using errcode='42501',message='ETA mapping edit permission required';
  end if;
  if p_mapping_kind is null or p_mapping_kind not in ('company_profile','partner','item','tax') then
    raise exception using errcode='22023',message='Unsupported ETA mapping kind';
  end if;
  if p_payload is null or pg_catalog.jsonb_typeof(p_payload)<>'object' then
    raise exception using errcode='22023',message='ETA mapping payload must be an object';
  end if;

  if p_mapping_kind='company_profile' then
    v_allowed := array['branch_code','issuer_type','taxpayer_id','legal_name','taxpayer_activity_code','address'];
    if not (p_payload ?& v_allowed) or (p_payload - v_allowed) <> '{}'::jsonb then
      raise exception using errcode='22023',message='Invalid company profile fields';
    end if;
    v_branch := pg_catalog.btrim(p_payload->>'branch_code');
    v_issuer := pg_catalog.btrim(p_payload->>'issuer_type');
    v_taxpayer := pg_catalog.btrim(p_payload->>'taxpayer_id');
    v_legal := pg_catalog.btrim(p_payload->>'legal_name');
    v_activity := pg_catalog.btrim(p_payload->>'taxpayer_activity_code');
    v_address := p_payload->'address';
    if v_branch is null or length(v_branch) not between 1 and 40
      or v_issuer is null or v_issuer not in ('B','F')
      or v_taxpayer is null or length(v_taxpayer) not between 1 and 80
      or v_legal is null or length(v_legal) not between 2 and 200
      or v_activity is null or length(v_activity) not between 1 and 20
      or v_address is null or pg_catalog.jsonb_typeof(v_address)<>'object'
      or (select count(*) from pg_catalog.jsonb_object_keys(v_address))>24
      or exists(select 1 from pg_catalog.jsonb_each(v_address) a
        where length(a.key) not between 1 and 64 or pg_catalog.jsonb_typeof(a.value)<>'string'
          or length(pg_catalog.btrim(a.value #>> '{}')) not between 1 and 500) then
      raise exception using errcode='22023',message='Invalid company profile values';
    end if;
  elsif p_mapping_kind='partner' then
    v_allowed := array['partner_id','eta_party_type','eta_party_id','legal_name','address'];
    if not (p_payload ?& v_allowed) or (p_payload - v_allowed) <> '{}'::jsonb then
      raise exception using errcode='22023',message='Invalid partner mapping fields';
    end if;
    v_partner := (p_payload->>'partner_id')::uuid;
    v_party_type := pg_catalog.btrim(p_payload->>'eta_party_type');
    v_party_id := pg_catalog.btrim(p_payload->>'eta_party_id');
    v_legal := pg_catalog.btrim(p_payload->>'legal_name');
    v_address := p_payload->'address';
    if v_party_type is null or length(v_party_type) not between 1 and 10
      or v_party_id is null or length(v_party_id) not between 1 and 80
      or v_legal is null or length(v_legal) not between 2 and 200
      or v_address is null or pg_catalog.jsonb_typeof(v_address)<>'object'
      or (select count(*) from pg_catalog.jsonb_object_keys(v_address))>24
      or exists(select 1 from pg_catalog.jsonb_each(v_address) a
        where length(a.key) not between 1 and 64 or pg_catalog.jsonb_typeof(a.value)<>'string'
          or length(pg_catalog.btrim(a.value #>> '{}')) not between 1 and 500)
      or v_party_type not in ('B','F','P')
      or not exists(select 1 from public.business_partners bp where bp.id=v_partner and bp.company_id=p_company_id and bp.is_active) then
      raise exception using errcode='22023',message='Partner mapping must reference a partner in this company and include verified ETA party details';
    end if;
  elsif p_mapping_kind='item' then
    v_allowed := array['item_id','eta_item_type','eta_item_code','eta_unit_type'];
    if not (p_payload ?& v_allowed) or (p_payload - v_allowed) <> '{}'::jsonb then
      raise exception using errcode='22023',message='Invalid item mapping fields';
    end if;
    v_item := (p_payload->>'item_id')::uuid;
    v_item_type := pg_catalog.upper(pg_catalog.btrim(p_payload->>'eta_item_type'));
    v_item_code := pg_catalog.btrim(p_payload->>'eta_item_code');
    v_unit := pg_catalog.btrim(p_payload->>'eta_unit_type');
    if v_item_type is null or v_item_type not in ('GS1','EGS') or v_item_code is null or length(v_item_code) not between 1 and 100
      or v_unit is null or length(v_unit) not between 1 and 10
      or not exists(select 1 from public.inventory_items i where i.id=v_item and i.company_id=p_company_id and i.is_active) then
      raise exception using errcode='22023',message='Item mapping must reference an active item in this company and contain explicit ETA codes';
    end if;
  else
    v_allowed := array['tax_code_id','eta_tax_type','eta_sub_type'];
    if not (p_payload ?& v_allowed) or (p_payload - v_allowed) <> '{}'::jsonb then
      raise exception using errcode='22023',message='Invalid tax mapping fields';
    end if;
    v_tax := (p_payload->>'tax_code_id')::uuid;
    v_tax_type := pg_catalog.btrim(p_payload->>'eta_tax_type');
    v_sub_type := pg_catalog.btrim(p_payload->>'eta_sub_type');
    if v_tax_type is null or length(v_tax_type) not between 1 and 10
      or v_sub_type is null or length(v_sub_type) not between 1 and 10
      or not exists(select 1 from public.company_tax_codes tc where tc.id=v_tax and tc.company_id=p_company_id and tc.is_active) then
      raise exception using errcode='22023',message='Tax mapping must reference an active tax code in this company and contain explicit ETA codes';
    end if;
  end if;

  if p_mapping_id is not null then
    if p_mapping_kind='company_profile' then
      select x.organization_id,x.created_by into v_row_org,v_row_creator from public.eta_company_profiles x
        where x.id=p_mapping_id and x.company_id=p_company_id and x.status='pending' for update;
    elsif p_mapping_kind='partner' then
      select x.organization_id,x.created_by into v_row_org,v_row_creator from public.eta_partner_mappings x
        where x.id=p_mapping_id and x.company_id=p_company_id and x.status='pending' for update;
    elsif p_mapping_kind='item' then
      select x.organization_id,x.created_by into v_row_org,v_row_creator from public.eta_item_mappings x
        where x.id=p_mapping_id and x.company_id=p_company_id and x.status='pending' for update;
    else
      select x.organization_id,x.created_by into v_row_org,v_row_creator from public.eta_tax_mappings x
        where x.id=p_mapping_id and x.company_id=p_company_id and x.status='pending' for update;
    end if;
    if v_row_org is null then
      raise exception using errcode='P0002',message='Pending ETA mapping not found';
    end if;
    if v_row_creator<>v_actor then
      raise exception using errcode='42501',message='Only the mapping creator can edit a pending mapping';
    end if;
    if p_mapping_kind='company_profile' then
      update public.eta_company_profiles as target set branch_code=v_branch,issuer_type=v_issuer,taxpayer_id=v_taxpayer,
        legal_name=v_legal,taxpayer_activity_code=v_activity,address=v_address,updated_at=pg_catalog.now()
        where target.id=p_mapping_id and target.company_id=p_company_id and target.status='pending';
    elsif p_mapping_kind='partner' then
      update public.eta_partner_mappings as target set partner_id=v_partner,eta_party_type=v_party_type,eta_party_id=v_party_id,
        legal_name=v_legal,address=v_address,updated_at=pg_catalog.now()
        where target.id=p_mapping_id and target.company_id=p_company_id and target.status='pending';
    elsif p_mapping_kind='item' then
      update public.eta_item_mappings as target set item_id=v_item,eta_item_type=v_item_type,eta_item_code=v_item_code,
        eta_unit_type=v_unit,updated_at=pg_catalog.now()
        where target.id=p_mapping_id and target.company_id=p_company_id and target.status='pending';
    else
      update public.eta_tax_mappings as target set tax_code_id=v_tax,eta_tax_type=v_tax_type,eta_sub_type=v_sub_type,
        updated_at=pg_catalog.now()
        where target.id=p_mapping_id and target.company_id=p_company_id and target.status='pending';
    end if;
    v_id:=p_mapping_id;
  else
    if p_mapping_kind='company_profile' then
      insert into public.eta_company_profiles(organization_id,company_id,branch_code,issuer_type,taxpayer_id,legal_name,taxpayer_activity_code,address,created_by)
      values(v_org,p_company_id,v_branch,v_issuer,v_taxpayer,v_legal,v_activity,v_address,v_actor) returning id into v_id;
    elsif p_mapping_kind='partner' then
      insert into public.eta_partner_mappings(organization_id,company_id,partner_id,eta_party_type,eta_party_id,legal_name,address,created_by)
      values(v_org,p_company_id,v_partner,v_party_type,v_party_id,v_legal,v_address,v_actor) returning id into v_id;
    elsif p_mapping_kind='item' then
      insert into public.eta_item_mappings(organization_id,company_id,item_id,eta_item_type,eta_item_code,eta_unit_type,created_by)
      values(v_org,p_company_id,v_item,v_item_type,v_item_code,v_unit,v_actor) returning id into v_id;
    else
      insert into public.eta_tax_mappings(organization_id,company_id,tax_code_id,eta_tax_type,eta_sub_type,created_by)
      values(v_org,p_company_id,v_tax,v_tax_type,v_sub_type,v_actor) returning id into v_id;
    end if;
  end if;

  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_org,p_company_id,v_actor,
    case when p_mapping_id is null then 'eta.master_data_mapping.created' else 'eta.master_data_mapping.updated' end,
    'eta_'||p_mapping_kind||'_mapping',v_id,
    pg_catalog.jsonb_build_object('mapping_kind',p_mapping_kind,'status','pending'));
  return query select p_mapping_kind,v_id,'pending'::text;
exception
  when invalid_text_representation then
    raise exception using errcode='22023',message='Invalid UUID in ETA mapping payload';
end;
$function$;

revoke all on function private.save_eta_master_data_mapping(uuid,text,jsonb,uuid) from public,anon,authenticated;
grant execute on function private.save_eta_master_data_mapping(uuid,text,jsonb,uuid) to authenticated;

create or replace function public.save_eta_master_data_mapping(
  p_company_id uuid,p_mapping_kind text,p_payload jsonb,p_mapping_id uuid default null
) returns table(mapping_kind text,mapping_id uuid,status text)
language sql
security invoker
set search_path = ''
as $function$
  select * from private.save_eta_master_data_mapping(p_company_id,p_mapping_kind,p_payload,p_mapping_id);
$function$;

revoke all on function public.save_eta_master_data_mapping(uuid,text,jsonb,uuid) from public,anon,authenticated;
grant execute on function public.save_eta_master_data_mapping(uuid,text,jsonb,uuid) to authenticated;
