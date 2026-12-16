-- Independent invoice approval and controlled journal-draft generation.
-- The generated journal remains subject to the existing separate journal approval and posting workflow.

alter table public.business_partners
  add column if not exists receivable_account_id uuid,
  add column if not exists payable_account_id uuid;

alter table public.business_partners
  drop constraint if exists business_partners_company_receivable_account_fk,
  add constraint business_partners_company_receivable_account_fk
    foreign key (company_id,receivable_account_id)
    references public.accounts(company_id,id) on delete restrict,
  drop constraint if exists business_partners_company_payable_account_fk,
  add constraint business_partners_company_payable_account_fk
    foreign key (company_id,payable_account_id)
    references public.accounts(company_id,id) on delete restrict;

alter table public.commercial_invoices
  drop constraint if exists commercial_invoices_status_check,
  add constraint commercial_invoices_status_check
    check (status in ('draft','approved','journal_draft_created')),
  add column if not exists approved_by uuid references auth.users(id) on delete set null,
  add column if not exists approved_at timestamptz,
  add column if not exists journal_entry_id uuid;

alter table public.commercial_invoices
  drop constraint if exists commercial_invoices_company_journal_entry_fk,
  add constraint commercial_invoices_company_journal_entry_fk
    foreign key (company_id,journal_entry_id)
    references public.journal_entries(company_id,id) on delete restrict,
  drop constraint if exists commercial_invoices_journal_entry_unique,
  add constraint commercial_invoices_journal_entry_unique unique (journal_entry_id),
  drop constraint if exists commercial_invoices_approval_state_check,
  add constraint commercial_invoices_approval_state_check check (
    (status='draft' and approved_by is null and approved_at is null and journal_entry_id is null)
    or (status='approved' and approved_by is not null and approved_at is not null and journal_entry_id is null)
    or (status='journal_draft_created' and approved_by is not null and approved_at is not null and journal_entry_id is not null)
  );

create or replace function private.set_business_partner_control_accounts(
  p_organization_id uuid,p_company_id uuid,p_partner_id uuid,
  p_receivable_account_id uuid default null,p_payable_account_id uuid default null
)
returns table(partner_id uuid,receivable_account_id uuid,payable_account_id uuid)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_partner public.business_partners%rowtype;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=p_organization_id
    and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting member access required';
  end if;
  select bp.* into v_partner from public.business_partners bp
    where bp.id=p_partner_id and bp.company_id=p_company_id
      and bp.organization_id=p_organization_id and bp.is_active for update;
  if not found then raise exception using errcode='22023',message='Active business partner is unavailable'; end if;
  if v_partner.partner_type in ('customer','both') then
    if p_receivable_account_id is null or not exists(
      select 1 from public.accounts a where a.id=p_receivable_account_id
        and a.company_id=p_company_id and a.organization_id=p_organization_id
        and a.account_type='asset' and a.is_active
    ) then raise exception using errcode='22023',message='Customer requires an active same-company receivable asset account'; end if;
  elsif p_receivable_account_id is not null then
    raise exception using errcode='22023',message='Supplier-only partner cannot have a receivable control account';
  end if;
  if v_partner.partner_type in ('supplier','both') then
    if p_payable_account_id is null or not exists(
      select 1 from public.accounts a where a.id=p_payable_account_id
        and a.company_id=p_company_id and a.organization_id=p_organization_id
        and a.account_type='liability' and a.is_active
    ) then raise exception using errcode='22023',message='Supplier requires an active same-company payable liability account'; end if;
  elsif p_payable_account_id is not null then
    raise exception using errcode='22023',message='Customer-only partner cannot have a payable control account';
  end if;
  update public.business_partners bp set
    receivable_account_id=p_receivable_account_id,
    payable_account_id=p_payable_account_id,updated_at=pg_catalog.now()
    where bp.id=p_partner_id;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(p_organization_id,p_company_id,v_actor,'business_partner.control_accounts_updated',
    'business_partner',p_partner_id,pg_catalog.jsonb_build_object(
      'receivable_account_id',p_receivable_account_id,'payable_account_id',p_payable_account_id));
  return query select bp.id,bp.receivable_account_id,bp.payable_account_id
    from public.business_partners bp where bp.id=p_partner_id;
end;
$function$;

revoke all on function private.set_business_partner_control_accounts(uuid,uuid,uuid,uuid,uuid)
  from public,anon,authenticated;
grant execute on function private.set_business_partner_control_accounts(uuid,uuid,uuid,uuid,uuid)
  to authenticated;

create or replace function public.set_business_partner_control_accounts(
  p_organization_id uuid,p_company_id uuid,p_partner_id uuid,
  p_receivable_account_id uuid default null,p_payable_account_id uuid default null
)
returns table(partner_id uuid,receivable_account_id uuid,payable_account_id uuid)
language sql security invoker set search_path=''
as $function$ select * from private.set_business_partner_control_accounts(
  p_organization_id,p_company_id,p_partner_id,p_receivable_account_id,p_payable_account_id
); $function$;
revoke all on function public.set_business_partner_control_accounts(uuid,uuid,uuid,uuid,uuid)
  from public,anon,authenticated;
grant execute on function public.set_business_partner_control_accounts(uuid,uuid,uuid,uuid,uuid)
  to authenticated;

create or replace function private.approve_commercial_invoice(p_company_id uuid,p_invoice_id uuid)
returns table(invoice_id uuid,status text,approved_by uuid,approved_at timestamptz)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_creator uuid;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select i.organization_id,i.created_by into v_org,v_creator
    from public.commercial_invoices i where i.id=p_invoice_id and i.company_id=p_company_id for update;
  if v_org is null then raise exception using errcode='P0002',message='Commercial invoice not found'; end if;
  if not exists(select 1 from public.organization_members m where m.organization_id=v_org
    and m.user_id=v_actor and m.role in ('owner','admin','approver')) then
    raise exception using errcode='42501',message='Invoice approval permission required';
  end if;
  if v_creator=v_actor then raise exception using errcode='42501',message='Invoice creator cannot approve their own invoice'; end if;
  update public.commercial_invoices i set status='approved',approved_by=v_actor,approved_at=pg_catalog.now()
    where i.id=p_invoice_id and i.company_id=p_company_id and i.status='draft';
  if not found then raise exception using errcode='22023',message='Only draft invoices can be approved'; end if;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id)
    values(v_org,p_company_id,v_actor,'commercial_invoice.approved','commercial_invoice',p_invoice_id);
  return query select i.id,i.status,i.approved_by,i.approved_at
    from public.commercial_invoices i where i.id=p_invoice_id;
end;
$function$;

revoke all on function private.approve_commercial_invoice(uuid,uuid) from public,anon,authenticated;
grant execute on function private.approve_commercial_invoice(uuid,uuid) to authenticated;
create or replace function public.approve_commercial_invoice(p_company_id uuid,p_invoice_id uuid)
returns table(invoice_id uuid,status text,approved_by uuid,approved_at timestamptz)
language sql security invoker set search_path=''
as $function$ select * from private.approve_commercial_invoice(p_company_id,p_invoice_id); $function$;
revoke all on function public.approve_commercial_invoice(uuid,uuid) from public,anon,authenticated;
grant execute on function public.approve_commercial_invoice(uuid,uuid) to authenticated;

create or replace function private.create_commercial_invoice_journal_draft(
  p_company_id uuid,p_invoice_id uuid
)
returns table(invoice_id uuid,journal_entry_id uuid,status text)
language plpgsql security definer set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid(); v_org uuid; v_partner_id uuid; v_type text;
  v_date date; v_number text; v_total numeric; v_period_id uuid;
  v_receivable uuid; v_payable uuid; v_journal_id uuid;
  v_lines jsonb; v_role text;
begin
  if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
  select i.organization_id,i.partner_id,i.document_type,i.document_date,i.document_number,
    i.total_amount,bp.receivable_account_id,bp.payable_account_id
    into v_org,v_partner_id,v_type,v_date,v_number,v_total,v_receivable,v_payable
    from public.commercial_invoices i
    join public.business_partners bp on bp.id=i.partner_id and bp.company_id=i.company_id
    where i.id=p_invoice_id and i.company_id=p_company_id and i.status='approved'
      and i.journal_entry_id is null and bp.is_active
    for update of i,bp;
  if v_org is null then raise exception using errcode='22023',message='Approved invoice without a journal draft was not found'; end if;
  select m.role into v_role from public.organization_members m
    where m.organization_id=v_org and m.user_id=v_actor;
  if v_role is null or v_role not in ('owner','admin','accountant') then
    raise exception using errcode='42501',message='Accounting access required to create journal draft';
  end if;
  if v_type='sales_invoice' and (v_receivable is null or not exists(
    select 1 from public.accounts a where a.id=v_receivable and a.company_id=p_company_id
      and a.organization_id=v_org and a.account_type='asset' and a.is_active
  )) then raise exception using errcode='22023',message='Customer receivable control account is missing or inactive'; end if;
  if v_type='purchase_bill' and (v_payable is null or not exists(
    select 1 from public.accounts a where a.id=v_payable and a.company_id=p_company_id
      and a.organization_id=v_org and a.account_type='liability' and a.is_active
  )) then raise exception using errcode='22023',message='Supplier payable control account is missing or inactive'; end if;
  select ap.id into v_period_id from public.accounting_periods ap
    where ap.company_id=p_company_id and ap.organization_id=v_org and ap.status='open'
      and v_date between ap.starts_on and ap.ends_on
    order by ap.starts_on desc limit 1;
  if v_period_id is null then raise exception using errcode='22023',message='Invoice date is not inside an open accounting period'; end if;

  if v_type='sales_invoice' then
    select pg_catalog.jsonb_build_array(
      pg_catalog.jsonb_build_object('account_id',v_receivable,'description','Accounts receivable - '||v_number,
        'debit',v_total,'credit',0)
    ) || coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'account_id',l.account_id,'description',l.description,'debit',0,'credit',l.line_total
    ) order by l.line_number),'[]'::jsonb)
    into v_lines from public.commercial_invoice_lines l
      where l.invoice_id=p_invoice_id and l.company_id=p_company_id;
  else
    select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'account_id',l.account_id,'description',l.description,'debit',l.line_total,'credit',0
    ) order by l.line_number),'[]'::jsonb) ||
      pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
        'account_id',v_payable,'description','Accounts payable - '||v_number,
        'debit',0,'credit',v_total))
    into v_lines from public.commercial_invoice_lines l
      where l.invoice_id=p_invoice_id and l.company_id=p_company_id;
  end if;

  select d.entry_id into v_journal_id from public.create_journal_draft(
    v_org,p_company_id,v_period_id,v_date,
    case when v_type='sales_invoice' then 'Sales invoice ' else 'Purchase bill ' end || v_number,
    v_lines
  ) d;
  if v_journal_id is null then raise exception using errcode='22023',message='Journal draft creation could not be confirmed'; end if;
  update public.commercial_invoices i set status='journal_draft_created',journal_entry_id=v_journal_id
    where i.id=p_invoice_id and i.company_id=p_company_id and i.status='approved' and i.journal_entry_id is null;
  if not found then raise exception using errcode='40001',message='Invoice state changed during journal creation'; end if;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
    values(v_org,p_company_id,v_actor,'commercial_invoice.journal_draft_created',
      'commercial_invoice',p_invoice_id,pg_catalog.jsonb_build_object('journal_entry_id',v_journal_id));
  return query select p_invoice_id,v_journal_id,'journal_draft_created'::text;
end;
$function$;

revoke all on function private.create_commercial_invoice_journal_draft(uuid,uuid) from public,anon,authenticated;
grant execute on function private.create_commercial_invoice_journal_draft(uuid,uuid) to authenticated;
create or replace function public.create_commercial_invoice_journal_draft(p_company_id uuid,p_invoice_id uuid)
returns table(invoice_id uuid,journal_entry_id uuid,status text)
language sql security invoker set search_path=''
as $function$ select * from private.create_commercial_invoice_journal_draft(p_company_id,p_invoice_id); $function$;
revoke all on function public.create_commercial_invoice_journal_draft(uuid,uuid) from public,anon,authenticated;
grant execute on function public.create_commercial_invoice_journal_draft(uuid,uuid) to authenticated;
