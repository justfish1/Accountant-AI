begin;

select plan(22);

insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
values
 ('00000000-0000-4000-8000-000000000011','authenticated','authenticated','owner-invite-test@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000012','authenticated','authenticated','admin-invite-test@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000013','authenticated','authenticated','member-invite-test@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000014','authenticated','authenticated','new-invitee@example.invalid','',null,now(),now()),
 ('00000000-0000-4000-8000-000000000015','authenticated','authenticated','wrong-invitee@example.invalid','',now(),now(),now());

insert into public.organizations(id,name) values
 ('10000000-0000-4000-8000-000000000011','Invitation Tenant A'),
 ('10000000-0000-4000-8000-000000000012','Invitation Tenant B');

insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-000000000011','00000000-0000-4000-8000-000000000011','owner'),
 ('10000000-0000-4000-8000-000000000011','00000000-0000-4000-8000-000000000012','admin'),
 ('10000000-0000-4000-8000-000000000011','00000000-0000-4000-8000-000000000013','accountant'),
 ('10000000-0000-4000-8000-000000000012','00000000-0000-4000-8000-000000000015','owner');

set local role authenticated;
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000011',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000011","role":"authenticated"}',true);

select invitation_id as test_invitation_id, role as test_invitation_role
from public.create_organization_invitation(
 '10000000-0000-4000-8000-000000000011','New-Invitee@example.invalid','accountant'
)
\gset

select is(
 :'test_invitation_role'::text,
 'accountant'::text,
 'owner can invite a new email with a permitted role'
);

select is(
 (select count(*)::integer from public.list_organization_invitations('10000000-0000-4000-8000-000000000011')),
 1,
 'owner can list pending invitations'
);

select throws_ok(
 $$select * from public.organization_invitations$$,
 '42501','permission denied for table organization_invitations',
 'authenticated users cannot read invitation records directly'
);

select invitation_id as revoke_invitation_id
from public.create_organization_invitation(
 '10000000-0000-4000-8000-000000000011','cancel-me@example.invalid','auditor'
)
\gset

select is(
 (select revoked from public.revoke_organization_invitation(:'revoke_invitation_id')),
 true,
 'owner can revoke a pending invitation'
);

reset role;
select is(
 (select status from public.organization_invitations where id = :'revoke_invitation_id'),
 'revoked',
 'revocation consumes the invitation'
);
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000011',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000011","role":"authenticated"}',true);

select throws_ok(
 $$select * from public.create_organization_invitation('10000000-0000-4000-8000-000000000011','bad-email','accountant')$$,
 '22023','A valid email address is required','malformed email is rejected'
);

select throws_ok(
 $$select * from public.create_organization_invitation('10000000-0000-4000-8000-000000000011','new-admin@example.invalid','owner')$$,
 '22023','Unsupported invitation role','owner role cannot be invited'
);

select throws_ok(
 $$select * from public.create_organization_invitation('10000000-0000-4000-8000-000000000011','member-invite-test@example.invalid','accountant')$$,
 '23505','Email is already a member of this organization','existing organization member cannot be invited again'
);

select throws_ok(
 $$select * from public.create_organization_invitation('10000000-0000-4000-8000-000000000011','new-invitee@example.invalid','accountant')$$,
 '23505','A pending invitation already exists for this email','duplicate pending invitation is rejected'
);

select throws_ok(
 $$select * from public.create_organization_invitation('10000000-0000-4000-8000-000000000012','cross-tenant@example.invalid','accountant')$$,
 '42501','Organization administrator access required','owner of tenant A cannot invite into tenant B'
);

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000012',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000012","role":"authenticated"}',true);

select is(
 (select role from public.create_organization_invitation('10000000-0000-4000-8000-000000000011','admin-invite@example.invalid','approver')),
 'approver',
 'admin can invite non-admin roles'
);

select throws_ok(
 $$select * from public.create_organization_invitation('10000000-0000-4000-8000-000000000011','admin-role@example.invalid','admin')$$,
 '42501','Only an owner can invite an administrator','admin cannot grant administrator role'
);

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000013',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000013","role":"authenticated"}',true);

select throws_ok(
 $$select * from public.create_organization_invitation('10000000-0000-4000-8000-000000000011','denied@example.invalid','accountant')$$,
 '42501','Organization administrator access required','non-admin member cannot invite'
);

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000011',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000011","role":"authenticated"}',true);

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000014',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000014","role":"authenticated"}',true);

select throws_ok(
 format('select * from public.accept_organization_invitation(%L)', :'test_invitation_id'),
 '42501','A verified email address is required','unverified email cannot accept an invitation'
);

reset role;
update auth.users set email_confirmed_at = now() where id='00000000-0000-4000-8000-000000000014';
insert into public.organization_members(organization_id, user_id, role)
values ('10000000-0000-4000-8000-000000000011','00000000-0000-4000-8000-000000000014','auditor');
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000014',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000014","role":"authenticated"}',true);

select throws_ok(
 format('select * from public.accept_organization_invitation(%L)', :'test_invitation_id'),
 '23505','User is already a member of this organization','acceptance cannot duplicate membership'
);

reset role;
delete from public.organization_members
where organization_id='10000000-0000-4000-8000-000000000011'
  and user_id='00000000-0000-4000-8000-000000000014';
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000014',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000014","role":"authenticated"}',true);

select is(
 (select role from public.accept_organization_invitation(:'test_invitation_id')),
 'accountant',
 'verified invited email can accept the invitation'
);

select is(
 (select role from public.accept_organization_invitation(:'test_invitation_id')),
 'accountant',
 'same authenticated user can safely retry an already accepted invitation'
);

select is(
 (select count(*)::integer from public.organization_members
  where organization_id='10000000-0000-4000-8000-000000000011'
    and user_id='00000000-0000-4000-8000-000000000014' and role='accountant'),
 1,
 'acceptance creates exactly one organization membership'
);

reset role;
select is(
 (select status from public.organization_invitations where id=:'test_invitation_id'),
 'accepted',
 'accepted invitation is consumed'
);

delete from auth.users where id='00000000-0000-4000-8000-000000000014';
select is(
 (select accepted_by is null from public.organization_invitations where id=:'test_invitation_id'),
 true,
 'accepted invitation history survives deletion of the invited account'
);


reset role;
insert into public.organization_invitations(id, organization_id, email, role, invited_by, expires_at)
values
 ('20000000-0000-4000-8000-000000000098','10000000-0000-4000-8000-000000000011','different-email@example.invalid','auditor',
  '00000000-0000-4000-8000-000000000011',now() + interval '1 day'),
 ('20000000-0000-4000-8000-000000000099','10000000-0000-4000-8000-000000000011','wrong-invitee@example.invalid','auditor',
  '00000000-0000-4000-8000-000000000011',now() - interval '1 day');
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000015',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000015","role":"authenticated"}',true);
select throws_ok(
 format('select * from public.accept_organization_invitation(%L)', '20000000-0000-4000-8000-000000000098'),
 '42501','Invitation email does not match the verified account','a different verified email cannot accept the invitation'
);
select throws_ok(
 format('select * from public.accept_organization_invitation(%L)', '20000000-0000-4000-8000-000000000099'),
 '22023','Invitation has expired','expired invitation cannot be accepted'
);

reset role;
select * from finish();
rollback;
