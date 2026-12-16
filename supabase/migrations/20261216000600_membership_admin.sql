-- Organization member role administration. Invitations are a separate Auth Admin
-- workflow and are intentionally not implemented by these membership RPCs.
create or replace function private.update_member_role(
  p_organization_id uuid,p_target_user_id uuid,p_new_role text
)
returns table(user_id uuid,role text)
language plpgsql
security definer
set search_path = ''
as $function$
declare v_actor uuid:=auth.uid(); v_actor_role text; v_old_role text;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select m.role into v_actor_role from public.organization_members m
    where m.organization_id=p_organization_id and m.user_id=v_actor;
  if v_actor_role is null or v_actor_role not in ('owner','admin') then
    raise exception using errcode='42501',message='Organization administrator access required';
  end if;
  if p_new_role is null or p_new_role not in ('admin','accountant','approver','auditor') then
    raise exception using errcode='22023',message='Unsupported member role';
  end if;
  if p_new_role='admin' and v_actor_role<>'owner' then
    raise exception using errcode='42501',message='Only an owner can assign administrator role';
  end if;
  select m.role into v_old_role from public.organization_members m
    where m.organization_id=p_organization_id and m.user_id=p_target_user_id for update;
  if v_old_role is null then raise exception using errcode='P0002',message='Organization member not found'; end if;
  if v_old_role='owner' then raise exception using errcode='42501',message='Owner role cannot be changed here'; end if;
  if v_old_role='admin' and v_actor_role<>'owner' then
    raise exception using errcode='42501',message='Only an owner can change an administrator role';
  end if;
  update public.organization_members set role=p_new_role
    where organization_id=p_organization_id and user_id=p_target_user_id;
  insert into public.audit_events(organization_id,actor_user_id,event_type,entity_type,entity_id,details)
    values(p_organization_id,v_actor,'organization_member.role_changed','organization_member',p_target_user_id,
      pg_catalog.jsonb_build_object('old_role',v_old_role,'new_role',p_new_role));
  return query select p_target_user_id,p_new_role;
end;
$function$;

create or replace function private.remove_organization_member(p_organization_id uuid,p_target_user_id uuid)
returns table(user_id uuid,removed boolean)
language plpgsql
security definer
set search_path = ''
as $function$
declare v_actor uuid:=auth.uid(); v_actor_role text; v_target_role text;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select m.role into v_actor_role from public.organization_members m
    where m.organization_id=p_organization_id and m.user_id=v_actor;
  if v_actor_role is null or v_actor_role not in ('owner','admin') then
    raise exception using errcode='42501',message='Organization administrator access required';
  end if;
  select m.role into v_target_role from public.organization_members m
    where m.organization_id=p_organization_id and m.user_id=p_target_user_id for update;
  if v_target_role is null then raise exception using errcode='P0002',message='Organization member not found'; end if;
  if v_target_role='owner' then raise exception using errcode='42501',message='Owner cannot be removed through member administration'; end if;
  if v_target_role='admin' and v_actor_role<>'owner' then
    raise exception using errcode='42501',message='Only an owner can remove an administrator';
  end if;
  delete from public.organization_members where organization_id=p_organization_id and user_id=p_target_user_id;
  insert into public.audit_events(organization_id,actor_user_id,event_type,entity_type,entity_id,details)
    values(p_organization_id,v_actor,'organization_member.removed','organization_member',p_target_user_id,
      pg_catalog.jsonb_build_object('removed_role',v_target_role));
  return query select p_target_user_id,true;
end;
$function$;

revoke all on function private.update_member_role(uuid,uuid,text) from public,anon,authenticated;
revoke all on function private.remove_organization_member(uuid,uuid) from public,anon,authenticated;
grant execute on function private.update_member_role(uuid,uuid,text) to authenticated;
grant execute on function private.remove_organization_member(uuid,uuid) to authenticated;

create or replace function public.update_member_role(p_organization_id uuid,p_target_user_id uuid,p_new_role text)
returns table(user_id uuid,role text)
language sql security invoker set search_path=''
as $function$ select * from private.update_member_role(p_organization_id,p_target_user_id,p_new_role); $function$;

create or replace function public.remove_organization_member(p_organization_id uuid,p_target_user_id uuid)
returns table(user_id uuid,removed boolean)
language sql security invoker set search_path=''
as $function$ select * from private.remove_organization_member(p_organization_id,p_target_user_id); $function$;

revoke all on function public.update_member_role(uuid,uuid,text) from public,anon,authenticated;
revoke all on function public.remove_organization_member(uuid,uuid) from public,anon,authenticated;
grant execute on function public.update_member_role(uuid,uuid,text) to authenticated;
grant execute on function public.remove_organization_member(uuid,uuid) to authenticated;


create or replace function private.list_organization_members(p_organization_id uuid)
returns table(user_id uuid,role text,created_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $function$
declare v_actor uuid:=auth.uid(); v_actor_role text;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select m.role into v_actor_role from public.organization_members m
    where m.organization_id=p_organization_id and m.user_id=v_actor;
  if v_actor_role is null or v_actor_role not in ('owner','admin') then
    raise exception using errcode='42501',message='Organization administrator access required';
  end if;
  return query select m.user_id,m.role,m.created_at
    from public.organization_members m where m.organization_id=p_organization_id
    order by m.created_at,m.user_id;
end;
$function$;

revoke all on function private.list_organization_members(uuid) from public,anon,authenticated;
grant execute on function private.list_organization_members(uuid) to authenticated;

create or replace function public.list_organization_members(p_organization_id uuid)
returns table(user_id uuid,role text,created_at timestamptz)
language sql security invoker set search_path=''
as $function$ select * from private.list_organization_members(p_organization_id); $function$;

revoke all on function public.list_organization_members(uuid) from public,anon,authenticated;
grant execute on function public.list_organization_members(uuid) to authenticated;
