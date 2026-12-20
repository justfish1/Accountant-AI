-- Secure organization invitations with Auth Admin delivery and verified-email acceptance.
-- Invitation rows are never directly exposed through the Data API.

create table public.organization_invitations (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  email text not null check (
    email = lower(btrim(email))
    and email ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
    and length(email) <= 254
  ),
  role text not null check (role in ('admin', 'accountant', 'approver', 'auditor')),
  invited_by uuid not null references auth.users(id) on delete restrict,
  status text not null default 'pending'
    check (status in ('pending', 'accepted', 'revoked')),
  expires_at timestamptz not null default (now() + interval '7 days'),
  accepted_by uuid references auth.users(id) on delete set null,
  accepted_at timestamptz,
  created_at timestamptz not null default now(),
  check (
    (status = 'accepted' and accepted_by is not null and accepted_at is not null)
    or (status <> 'accepted' and accepted_by is null and accepted_at is null)
  )
);

create unique index organization_invitations_pending_email_uidx
  on public.organization_invitations (organization_id, email)
  where status = 'pending';
create index organization_invitations_org_created_idx
  on public.organization_invitations (organization_id, created_at desc);
create index organization_invitations_inviter_idx
  on public.organization_invitations (invited_by, created_at desc);

alter table public.organization_invitations enable row level security;
revoke all privileges on public.organization_invitations from public, anon, authenticated;

create or replace function private.create_organization_invitation(
  p_organization_id uuid,
  p_email text,
  p_role text
)
returns table(invitation_id uuid, email text, role text, expires_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_actor_role text;
  v_email text;
  v_invitation_id uuid;
  v_expires_at timestamptz;
begin
  if v_actor is null then
    raise exception using errcode = '42501', message = 'Authentication required';
  end if;

  select m.role into v_actor_role
  from public.organization_members m
  where m.organization_id = p_organization_id and m.user_id = v_actor
  for update;

  if v_actor_role is null or v_actor_role not in ('owner', 'admin') then
    raise exception using errcode = '42501', message = 'Organization administrator access required';
  end if;

  v_email := pg_catalog.lower(pg_catalog.btrim(p_email));
  if v_email is null or pg_catalog.length(v_email) > 254
     or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
    raise exception using errcode = '22023', message = 'A valid email address is required';
  end if;

  if p_role is null or p_role not in ('admin', 'accountant', 'approver', 'auditor') then
    raise exception using errcode = '22023', message = 'Unsupported invitation role';
  end if;
  if p_role = 'admin' and v_actor_role <> 'owner' then
    raise exception using errcode = '42501', message = 'Only an owner can invite an administrator';
  end if;

  if exists (
    select 1
    from public.organization_members m
    join auth.users u on u.id = m.user_id
    where m.organization_id = p_organization_id
      and pg_catalog.lower(u.email) = v_email
  ) then
    raise exception using errcode = '23505', message = 'Email is already a member of this organization';
  end if;

  if exists (
    select 1 from public.organization_invitations i
    where i.organization_id = p_organization_id
      and i.email = v_email
      and i.status = 'pending'
      and i.expires_at > pg_catalog.now()
  ) then
    raise exception using errcode = '23505', message = 'A pending invitation already exists for this email';
  end if;

  update public.organization_invitations i
  set status = 'revoked'
  where i.organization_id = p_organization_id
    and i.email = v_email
    and i.status = 'pending'
    and i.expires_at <= pg_catalog.now();

  insert into public.organization_invitations(organization_id, email, role, invited_by)
  values (p_organization_id, v_email, p_role, v_actor)
  returning id, organization_invitations.expires_at
  into v_invitation_id, v_expires_at;

  insert into public.audit_events(organization_id, actor_user_id, event_type, entity_type, entity_id, details)
  values (
    p_organization_id, v_actor, 'organization_invitation.created',
    'organization_invitation', v_invitation_id,
    pg_catalog.jsonb_build_object('role', p_role, 'expires_at', v_expires_at)
  );

  return query select v_invitation_id, v_email, p_role, v_expires_at;
end;
$function$;

create or replace function private.list_organization_invitations(p_organization_id uuid)
returns table(invitation_id uuid, email text, role text, status text, expires_at timestamptz, created_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null or not exists (
    select 1 from public.organization_members m
    where m.organization_id = p_organization_id
      and m.user_id = v_actor
      and m.role in ('owner', 'admin')
  ) then
    raise exception using errcode = '42501', message = 'Organization administrator access required';
  end if;

  return query
  select i.id, i.email, i.role, i.status, i.expires_at, i.created_at
  from public.organization_invitations i
  where i.organization_id = p_organization_id
    and i.status = 'pending'
  order by i.created_at desc, i.id;
end;
$function$;

create or replace function private.revoke_organization_invitation(p_invitation_id uuid)
returns table(invitation_id uuid, revoked boolean)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_org_id uuid;
  v_actor_role text;
  v_invited_role text;
begin
  if v_actor is null then
    raise exception using errcode = '42501', message = 'Authentication required';
  end if;

  select i.organization_id, i.role into v_org_id, v_invited_role
  from public.organization_invitations i
  where i.id = p_invitation_id and i.status = 'pending'
  for update;

  if v_org_id is null then
    raise exception using errcode = 'P0002', message = 'Pending invitation not found';
  end if;

  select m.role into v_actor_role
  from public.organization_members m
  where m.organization_id = v_org_id and m.user_id = v_actor;

  if v_actor_role is null or v_actor_role not in ('owner', 'admin') then
    raise exception using errcode = '42501', message = 'Organization administrator access required';
  end if;
  if v_invited_role = 'admin' and v_actor_role <> 'owner' then
    raise exception using errcode = '42501', message = 'Only an owner can revoke an administrator invitation';
  end if;

  update public.organization_invitations set status = 'revoked'
  where id = p_invitation_id and status = 'pending';

  insert into public.audit_events(organization_id, actor_user_id, event_type, entity_type, entity_id, details)
  values (
    v_org_id, v_actor, 'organization_invitation.revoked',
    'organization_invitation', p_invitation_id,
    pg_catalog.jsonb_build_object('role', v_invited_role)
  );

  return query select p_invitation_id, true;
end;
$function$;

create or replace function private.accept_organization_invitation(p_invitation_id uuid)
returns table(organization_id uuid, role text)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_email text;
  v_confirmed_at timestamptz;
  v_org_id uuid;
  v_invited_email text;
  v_role text;
begin
  if v_actor is null then
    raise exception using errcode = '42501', message = 'Authentication required';
  end if;

  select pg_catalog.lower(u.email), u.email_confirmed_at
  into v_email, v_confirmed_at
  from auth.users u where u.id = v_actor;

  if v_email is null or v_confirmed_at is null then
    raise exception using errcode = '42501', message = 'A verified email address is required';
  end if;

  -- Idempotent retries are safe when the same authenticated user already consumed this invite.
  select i.organization_id, i.role
  into v_org_id, v_role
  from public.organization_invitations i
  where i.id = p_invitation_id
    and i.status = 'accepted'
    and i.accepted_by = v_actor;
  if v_org_id is not null then
    return query select v_org_id, v_role;
    return;
  end if;

  select i.organization_id, i.email, i.role
  into v_org_id, v_invited_email, v_role
  from public.organization_invitations i
  where i.id = p_invitation_id
    and i.status = 'pending'
  for update;

  if v_org_id is null then
    -- Another request may have accepted the row while this request waited for its lock.
    select i.organization_id, i.role
    into v_org_id, v_role
    from public.organization_invitations i
    where i.id = p_invitation_id
      and i.status = 'accepted'
      and i.accepted_by = v_actor;
    if v_org_id is not null then
      return query select v_org_id, v_role;
      return;
    end if;
    raise exception using errcode = 'P0002', message = 'Pending invitation not found';
  end if;
  if v_invited_email <> v_email then
    raise exception using errcode = '42501', message = 'Invitation email does not match the verified account';
  end if;
  if exists (
    select 1 from public.organization_invitations i
    where i.id = p_invitation_id and i.expires_at <= pg_catalog.now()
  ) then
    raise exception using errcode = '22023', message = 'Invitation has expired';
  end if;
  if exists (
    select 1 from public.organization_members m
    where m.organization_id = v_org_id and m.user_id = v_actor
  ) then
    raise exception using errcode = '23505', message = 'User is already a member of this organization';
  end if;

  insert into public.organization_members(organization_id, user_id, role)
  values (v_org_id, v_actor, v_role);

  update public.organization_invitations
  set status = 'accepted', accepted_by = v_actor, accepted_at = pg_catalog.now()
  where id = p_invitation_id;

  insert into public.audit_events(organization_id, actor_user_id, event_type, entity_type, entity_id, details)
  values (
    v_org_id, v_actor, 'organization_invitation.accepted',
    'organization_invitation', p_invitation_id,
    pg_catalog.jsonb_build_object('role', v_role)
  );

  return query select v_org_id, v_role;
end;
$function$;

revoke all on function private.create_organization_invitation(uuid, text, text) from public, anon, authenticated;
revoke all on function private.list_organization_invitations(uuid) from public, anon, authenticated;
revoke all on function private.revoke_organization_invitation(uuid) from public, anon, authenticated;
revoke all on function private.accept_organization_invitation(uuid) from public, anon, authenticated;
grant execute on function private.create_organization_invitation(uuid, text, text) to authenticated;
grant execute on function private.list_organization_invitations(uuid) to authenticated;
grant execute on function private.revoke_organization_invitation(uuid) to authenticated;
grant execute on function private.accept_organization_invitation(uuid) to authenticated;

create or replace function public.create_organization_invitation(p_organization_id uuid, p_email text, p_role text)
returns table(invitation_id uuid, email text, role text, expires_at timestamptz)
language sql security invoker set search_path = ''
as $function$ select * from private.create_organization_invitation(p_organization_id, p_email, p_role); $function$;

create or replace function public.list_organization_invitations(p_organization_id uuid)
returns table(invitation_id uuid, email text, role text, status text, expires_at timestamptz, created_at timestamptz)
language sql security invoker set search_path = ''
as $function$ select * from private.list_organization_invitations(p_organization_id); $function$;

create or replace function public.revoke_organization_invitation(p_invitation_id uuid)
returns table(invitation_id uuid, revoked boolean)
language sql security invoker set search_path = ''
as $function$ select * from private.revoke_organization_invitation(p_invitation_id); $function$;

create or replace function public.accept_organization_invitation(p_invitation_id uuid)
returns table(organization_id uuid, role text)
language sql security invoker set search_path = ''
as $function$ select * from private.accept_organization_invitation(p_invitation_id); $function$;

revoke all on function public.create_organization_invitation(uuid, text, text) from public, anon, authenticated;
revoke all on function public.list_organization_invitations(uuid) from public, anon, authenticated;
revoke all on function public.revoke_organization_invitation(uuid) from public, anon, authenticated;
revoke all on function public.accept_organization_invitation(uuid) from public, anon, authenticated;
grant execute on function public.create_organization_invitation(uuid, text, text) to authenticated;
grant execute on function public.list_organization_invitations(uuid) to authenticated;
grant execute on function public.revoke_organization_invitation(uuid) to authenticated;
grant execute on function public.accept_organization_invitation(uuid) to authenticated;
