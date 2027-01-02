-- Period-end revaluation of open foreign-currency receivables and payables.
create table public.fx_revaluations (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  company_id uuid not null,
  as_of date not null,
  rates jsonb not null,
  journal_entry_id uuid not null,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  foreign key (organization_id,company_id) references public.companies(organization_id,id) on delete restrict,
  foreign key (company_id,journal_entry_id) references public.journal_entries(company_id,id) on delete restrict
);
create index fx_revaluations_company_idx on public.fx_revaluations(company_id,as_of desc);
create index fx_revaluations_entry_idx on public.fx_revaluations(company_id,journal_entry_id);
alter table public.fx_revaluations enable row level security;
create policy fx_revaluations_read on public.fx_revaluations for select to authenticated
  using (exists(select 1 from public.organization_members m
    where m.organization_id=fx_revaluations.organization_id and m.user_id=(select auth.uid())));
revoke all on public.fx_revaluations from public,anon,authenticated;
grant select on public.fx_revaluations to authenticated;
grant all on public.fx_revaluations to service_role;

create or replace function private.create_fx_revaluation(p_company_id uuid,p_as_of date,p_rates jsonb)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid(); v_org uuid; v_period uuid; v_accounts public.company_fx_accounts%rowtype;
  v_missing text; v_lines jsonb; v_gain numeric; v_loss numeric; v_entry uuid; v_id uuid;
begin
  select c.organization_id into v_org from public.companies c where c.id=p_company_id for update;
  if v_actor is null or v_org is null or not exists(select 1 from public.organization_members m
    where m.organization_id=v_org and m.user_id=v_actor and m.role in ('owner','admin','accountant')) then
    raise exception using errcode='42501',message='Accounting access required';
  end if;
  if p_as_of is null or p_rates is null or pg_catalog.jsonb_typeof(p_rates)<>'object'
    or exists(select 1 from pg_catalog.jsonb_each_text(p_rates) r
      where r.value !~ '^[0-9]{1,9}(\.[0-9]{1,8})?$' or r.value::numeric<=0) then
    raise exception using errcode='22023',message='Invalid revaluation date or rates';
  end if;
  -- One live revaluation per date: redo only after reversing it on the same date.
  if exists(select 1 from public.fx_revaluations f where f.company_id=p_company_id and f.as_of=p_as_of
    and not exists(select 1 from public.journal_entries r where r.company_id=p_company_id
      and r.reversal_of_entry_id=f.journal_entry_id and r.status='posted' and r.entry_date=f.as_of)) then
    raise exception using errcode='22023',message='A revaluation already exists for this date';
  end if;
  select a.* into v_accounts from public.company_fx_accounts a where a.company_id=p_company_id;
  if not found then raise exception using errcode='22023',message='Set the exchange gain and loss accounts first'; end if;
  select ap.id into v_period from public.accounting_periods ap where ap.company_id=p_company_id
    and ap.status='open' and p_as_of between ap.starts_on and ap.ends_on order by ap.starts_on desc limit 1;
  if v_period is null then raise exception using errcode='22023',message='Entry date must be inside an open accounting period'; end if;

  with effective as (
    -- Journals posted by the date and not reversed by it.
    select je.id from public.journal_entries je where je.company_id=p_company_id
      and je.status in ('posted','reversed') and je.entry_date<=p_as_of
      and not exists(select 1 from public.journal_entries r where r.company_id=p_company_id
        and r.reversal_of_entry_id=je.id and r.status in ('posted','reversed') and r.entry_date<=p_as_of)
  ), open_documents as (
    select i.currency,i.exchange_rate,i.document_type,
      case when i.document_type='sales_invoice' then bp.receivable_account_id else bp.payable_account_id end as account_id,
      i.total_amount
      -coalesce((select sum(a.amount) from public.commercial_payment_allocations a
        join public.commercial_payments p on p.id=a.payment_id and p.company_id=a.company_id
        where a.company_id=p_company_id and a.invoice_id=i.id and p.status='journal_draft_created'
          and p.journal_entry_id in (select id from effective)),0)
      +coalesce((select sum(case when n.note_type like '%debit_note' then n.total_amount else -n.total_amount end)
        from public.commercial_credit_debit_notes n where n.company_id=p_company_id and n.source_invoice_id=i.id
          and n.journal_entry_id in (select id from effective)),0) as outstanding
    from public.commercial_invoices i
    join public.business_partners bp on bp.id=i.partner_id and bp.company_id=i.company_id
    join public.companies c on c.id=i.company_id
    where i.company_id=p_company_id and i.currency<>c.base_currency and i.exchange_rate is not null
      and i.journal_entry_id in (select id from effective)
  ), differences as (
    -- Positive means a debit to the control account.
    select d.account_id,d.currency,
      (case when d.document_type='sales_invoice' then 1 else -1 end)
        *(round(d.outstanding*(p_rates->>d.currency::text)::numeric,4)-round(d.outstanding*d.exchange_rate,4)) as amount
    from open_documents d where d.outstanding>0
  ), per_account as (
    select account_id,sum(amount) as amount from differences group by account_id having sum(amount)<>0
  )
  select (select pg_catalog.string_agg(distinct currency::text,', ') from differences where amount is null),
    (select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('account_id',account_id,
        'description','Currency revaluation '||p_as_of,
        'debit',greatest(amount,0),'credit',greatest(-amount,0))) from per_account),
    (select coalesce(sum(amount),0) from per_account where amount>0),
    (select coalesce(-sum(amount),0) from per_account where amount<0)
  into v_missing,v_lines,v_gain,v_loss;

  if v_missing is not null then
    raise exception using errcode='22023',message='A closing rate is missing for an open currency';
  end if;
  if v_lines is null then raise exception using errcode='22023',message='There is no exchange difference to record'; end if;
  if v_gain>0 then v_lines:=v_lines||pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
    'account_id',v_accounts.gain_account_id,'description','Unrealised exchange gain','debit',0,'credit',v_gain)); end if;
  if v_loss>0 then v_lines:=v_lines||pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
    'account_id',v_accounts.loss_account_id,'description','Unrealised exchange loss','debit',v_loss,'credit',0)); end if;

  select d.entry_id into v_entry from public.create_journal_draft(
    v_org,p_company_id,v_period,p_as_of,'Currency revaluation '||p_as_of,v_lines) d;
  if v_entry is null then raise exception using errcode='22023',message='Journal draft creation could not be confirmed'; end if;
  insert into public.fx_revaluations(organization_id,company_id,as_of,rates,journal_entry_id,created_by)
  values(v_org,p_company_id,p_as_of,p_rates,v_entry,v_actor) returning id into v_id;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_org,p_company_id,v_actor,'fx_revaluation.created','fx_revaluation',v_id,
    pg_catalog.jsonb_build_object('as_of',p_as_of,'rates',p_rates,'journal_entry_id',v_entry));
  return v_id;
end;
$function$;
create or replace function public.create_fx_revaluation(p_company_id uuid,p_as_of date,p_rates jsonb)
returns uuid language sql security invoker set search_path=''
as $function$ select private.create_fx_revaluation($1,$2,$3); $function$;
revoke all on function private.create_fx_revaluation(uuid,date,jsonb),public.create_fx_revaluation(uuid,date,jsonb) from public,anon,authenticated;
grant execute on function private.create_fx_revaluation(uuid,date,jsonb),public.create_fx_revaluation(uuid,date,jsonb) to authenticated;
