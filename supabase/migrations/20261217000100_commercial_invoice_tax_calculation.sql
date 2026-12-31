-- Apply configured tax codes to draft commercial invoice lines.
-- The invoice stores immutable tax-rate/category/account snapshots for later audit.
-- Reverse-charge treatment and jurisdictional tax return rules are intentionally excluded.
alter table public.commercial_invoices
  add column subtotal_amount numeric(20,4) not null default 0,
  add column tax_total_amount numeric(20,4) not null default 0,
  add column tax_calculated_at timestamptz;
update public.commercial_invoices
 set subtotal_amount=total_amount,tax_total_amount=0
 where subtotal_amount=0 and total_amount>0;

alter table public.commercial_invoice_lines
  add column tax_code_id uuid references public.company_tax_codes(id) on delete restrict,
  add column tax_code_snapshot text,
  add column tax_category_snapshot text,
  add column tax_rate_percent numeric(9,6) not null default 0,
  add column tax_amount numeric(20,4) not null default 0,
  add column tax_account_id uuid,
  add constraint commercial_invoice_lines_tax_account_fk
    foreign key (company_id,tax_account_id) references public.accounts(company_id,id) on delete restrict,
  add constraint commercial_invoice_lines_tax_snapshot_check check (
    (tax_code_id is null and tax_code_snapshot is null and tax_category_snapshot is null
      and tax_rate_percent=0 and tax_amount=0 and tax_account_id is null)
    or (tax_code_id is not null and tax_code_snapshot is not null
      and tax_category_snapshot is not null and tax_rate_percent between 0 and 100
      and tax_amount>=0 and tax_account_id is not null)
  );

create index commercial_invoice_lines_tax_code_idx
 on public.commercial_invoice_lines(company_id,tax_code_id) where tax_code_id is not null;

create or replace function private.recalculate_commercial_invoice_totals()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
declare v_invoice_id uuid;
begin
  v_invoice_id:=case when tg_op='DELETE' then old.invoice_id else new.invoice_id end;
  if exists(select 1 from public.commercial_invoice_lines l where l.invoice_id=v_invoice_id) then
   update public.commercial_invoices i
    set subtotal_amount=coalesce((select sum(l.line_total) from public.commercial_invoice_lines l
        where l.company_id=i.company_id and l.invoice_id=i.id),0),
        tax_total_amount=coalesce((select sum(l.tax_amount) from public.commercial_invoice_lines l
        where l.company_id=i.company_id and l.invoice_id=i.id),0),
        total_amount=coalesce((select sum(l.line_total+l.tax_amount) from public.commercial_invoice_lines l
        where l.company_id=i.company_id and l.invoice_id=i.id),0)
    where i.id=v_invoice_id;
  end if;
  return case when tg_op='DELETE' then old else new end;
end;
$function$;
revoke all on function private.recalculate_commercial_invoice_totals() from public,anon,authenticated;
create trigger commercial_invoice_line_recalculate_totals
 after insert or update or delete on public.commercial_invoice_lines
 for each row execute function private.recalculate_commercial_invoice_totals();

create or replace function private.apply_commercial_invoice_tax(
 p_company_id uuid,p_invoice_id uuid,p_line_tax jsonb
) returns table(invoice_id uuid,subtotal_amount numeric,tax_total_amount numeric,total_amount numeric,line_count integer)
language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid:=auth.uid();
 v_org uuid; v_type text; v_doc_date date; v_status text;
 v_role text; v_item jsonb; v_line_id uuid; v_tax_code_id uuid;
 v_line public.commercial_invoice_lines%rowtype;
 v_code public.company_tax_codes%rowtype;
 v_tax_account_id uuid; v_tax_amount numeric;
 v_expected integer; v_processed integer:=0; v_seen uuid[]:=array[]::uuid[];
begin
 if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
 select i.organization_id,i.document_type,i.document_date,i.status
  into v_org,v_type,v_doc_date,v_status
  from public.commercial_invoices i
  where i.id=p_invoice_id and i.company_id=p_company_id for update;
 if v_org is null then raise exception using errcode='P0002',message='Commercial invoice not found'; end if;
 select m.role into v_role from public.organization_members m
  where m.organization_id=v_org and m.user_id=v_actor;
 if v_role is null or v_role not in ('owner','admin','accountant') then
  raise exception using errcode='42501',message='Accounting access required to calculate invoice tax';
 end if;
 if v_status<>'draft' then
  raise exception using errcode='22023',message='Tax can only be applied to a draft invoice';
 end if;
 select count(*)::integer into v_expected from public.commercial_invoice_lines l
  where l.company_id=p_company_id and l.invoice_id=p_invoice_id;
 if v_expected<1 or p_line_tax is null or pg_catalog.jsonb_typeof(p_line_tax)<>'array'
   or pg_catalog.jsonb_array_length(p_line_tax)<>v_expected then
  raise exception using errcode='22023',message='A tax code must be supplied for every invoice line';
 end if;

 for v_item in select value from pg_catalog.jsonb_array_elements(p_line_tax)
 loop
  begin
   v_line_id:=(v_item->>'line_id')::uuid;
   v_tax_code_id:=(v_item->>'tax_code_id')::uuid;
  exception when others then
   raise exception using errcode='22023',message='Invalid invoice line tax mapping';
  end;
  if v_line_id is null or v_tax_code_id is null or v_line_id=any(v_seen) then
   raise exception using errcode='22023',message='Each invoice line must have one unique tax mapping';
  end if;
  v_seen:=pg_catalog.array_append(v_seen,v_line_id);
  select l.* into v_line from public.commercial_invoice_lines l
   where l.id=v_line_id and l.company_id=p_company_id and l.invoice_id=p_invoice_id;
  if not found then raise exception using errcode='22023',message='Tax mapping references a line outside this invoice'; end if;
  select tc.* into v_code from public.company_tax_codes tc
   where tc.id=v_tax_code_id and tc.company_id=p_company_id and tc.organization_id=v_org
    and tc.is_active and tc.effective_from<=v_doc_date
    and (tc.effective_to is null or tc.effective_to>=v_doc_date);
  if not found then raise exception using errcode='22023',message='Tax code is inactive or not effective on invoice date'; end if;
  if v_code.tax_category='reverse_charge' then
   raise exception using errcode='22023',message='Reverse-charge tax requires a separate dual-sided workflow';
  end if;
  if v_type='sales_invoice' then
   if v_code.tax_type not in ('output','both') then
    raise exception using errcode='22023',message='Sales invoice requires an output tax code';
   end if;
   v_tax_account_id:=v_code.output_tax_account_id;
   if not exists(select 1 from public.accounts a where a.id=v_tax_account_id
    and a.company_id=p_company_id and a.organization_id=v_org
    and a.account_type='liability' and a.is_active) then
    raise exception using errcode='22023',message='Output tax account is missing or inactive';
   end if;
  else
   if v_code.tax_type not in ('input','both') then
    raise exception using errcode='22023',message='Purchase bill requires an input tax code';
   end if;
   v_tax_account_id:=v_code.input_tax_account_id;
   if not exists(select 1 from public.accounts a where a.id=v_tax_account_id
    and a.company_id=p_company_id and a.organization_id=v_org
    and a.account_type='asset' and a.is_active) then
    raise exception using errcode='22023',message='Input tax account is missing or inactive';
   end if;
  end if;
  v_tax_amount:=pg_catalog.round(v_line.line_total*v_code.rate_percent/100,4);
  update public.commercial_invoice_lines l set
   tax_code_id=v_code.id,tax_code_snapshot=v_code.code,
   tax_category_snapshot=v_code.tax_category,tax_rate_percent=v_code.rate_percent,
   tax_amount=v_tax_amount,tax_account_id=v_tax_account_id
   where l.id=v_line_id and l.company_id=p_company_id;
  v_processed:=v_processed+1;
 end loop;
 if v_processed<>v_expected then
  raise exception using errcode='22023',message='Tax calculation did not cover every invoice line';
 end if;
 update public.commercial_invoices i set tax_calculated_at=pg_catalog.now()
  where i.id=p_invoice_id and i.company_id=p_company_id and i.status='draft';
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(v_org,p_company_id,v_actor,'commercial_invoice.tax_calculated','commercial_invoice',p_invoice_id,
  pg_catalog.jsonb_build_object('line_count',v_processed,'tax_total_amount',
   (select sum(l.tax_amount) from public.commercial_invoice_lines l where l.invoice_id=p_invoice_id)));
 return query select i.id,i.subtotal_amount,i.tax_total_amount,i.total_amount,v_processed
  from public.commercial_invoices i where i.id=p_invoice_id and i.company_id=p_company_id;
end;
$function$;
revoke all on function private.apply_commercial_invoice_tax(uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function private.apply_commercial_invoice_tax(uuid,uuid,jsonb) to authenticated;
create or replace function public.apply_commercial_invoice_tax(
 p_company_id uuid,p_invoice_id uuid,p_line_tax jsonb
) returns table(invoice_id uuid,subtotal_amount numeric,tax_total_amount numeric,total_amount numeric,line_count integer)
language sql security invoker set search_path=''
as $function$ select * from private.apply_commercial_invoice_tax(p_company_id,p_invoice_id,p_line_tax); $function$;
revoke all on function public.apply_commercial_invoice_tax(uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.apply_commercial_invoice_tax(uuid,uuid,jsonb) to authenticated;

-- An invoice cannot be approved until every line has a saved tax treatment.
create or replace function private.approve_commercial_invoice(p_company_id uuid,p_invoice_id uuid)
returns table(invoice_id uuid,status text,approved_by uuid,approved_at timestamptz)
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_org uuid; v_creator uuid; v_tax_at timestamptz;
begin
 if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
 select i.organization_id,i.created_by,i.tax_calculated_at into v_org,v_creator,v_tax_at
  from public.commercial_invoices i where i.id=p_invoice_id and i.company_id=p_company_id for update;
 if v_org is null then raise exception using errcode='P0002',message='Commercial invoice not found'; end if;
 if not exists(select 1 from public.organization_members m where m.organization_id=v_org
  and m.user_id=v_actor and m.role in ('owner','admin','approver')) then
  raise exception using errcode='42501',message='Invoice approval permission required';
 end if;
 if v_creator=v_actor then raise exception using errcode='42501',message='Invoice creator cannot approve their own invoice'; end if;
 if exists(select 1 from public.company_tax_codes tc where tc.company_id=p_company_id)
  and (v_tax_at is null or exists(select 1 from public.commercial_invoice_lines l
   where l.invoice_id=p_invoice_id and l.company_id=p_company_id and l.tax_code_id is null)) then
  raise exception using errcode='22023',message='Tax calculation must be completed before invoice approval';
 end if;
 update public.commercial_invoices i set status='approved',approved_by=v_actor,approved_at=pg_catalog.now()
  where i.id=p_invoice_id and i.company_id=p_company_id and i.status='draft';
 if not found then raise exception using errcode='22023',message='Only draft invoices can be approved'; end if;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id)
 values(v_org,p_company_id,v_actor,'commercial_invoice.approved','commercial_invoice',p_invoice_id);
 return query select i.id,i.status,i.approved_by,i.approved_at from public.commercial_invoices i where i.id=p_invoice_id;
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

-- Build tax postings into the existing draft journal. Journal approval/posting stay separate.
create or replace function private.create_commercial_invoice_journal_draft(p_company_id uuid,p_invoice_id uuid)
returns table(invoice_id uuid,journal_entry_id uuid,status text)
language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid:=auth.uid(); v_org uuid; v_partner_id uuid; v_type text;
 v_date date; v_number text; v_total numeric; v_period_id uuid;
 v_receivable uuid; v_payable uuid; v_journal_id uuid; v_lines jsonb; v_role text;
begin
 if v_actor is null then raise exception using errcode='42501',message='Authentication required'; end if;
 select i.organization_id,i.partner_id,i.document_type,i.document_date,i.document_number,
  i.total_amount,bp.receivable_account_id,bp.payable_account_id
  into v_org,v_partner_id,v_type,v_date,v_number,v_total,v_receivable,v_payable
  from public.commercial_invoices i join public.business_partners bp
   on bp.id=i.partner_id and bp.company_id=i.company_id
  where i.id=p_invoice_id and i.company_id=p_company_id and i.status='approved'
   and i.journal_entry_id is null and bp.is_active for update of i,bp;
 if v_org is null then raise exception using errcode='22023',message='Approved invoice without a journal draft was not found'; end if;
 if exists(select 1 from public.company_tax_codes tc where tc.company_id=p_company_id)
  and not exists(select 1 from public.commercial_invoices i where i.id=p_invoice_id
   and i.tax_calculated_at is not null and not exists(select 1 from public.commercial_invoice_lines l
    where l.invoice_id=i.id and l.tax_code_id is null)) then
  raise exception using errcode='22023',message='Invoice tax calculation is incomplete';
 end if;
 select m.role into v_role from public.organization_members m where m.organization_id=v_org and m.user_id=v_actor;
 if v_role is null or v_role not in ('owner','admin','accountant') then
  raise exception using errcode='42501',message='Accounting access required to create journal draft';
 end if;
 if v_type='sales_invoice' and (v_receivable is null or not exists(select 1 from public.accounts a
  where a.id=v_receivable and a.company_id=p_company_id and a.organization_id=v_org
   and a.account_type='asset' and a.is_active)) then
  raise exception using errcode='22023',message='Customer receivable control account is missing or inactive';
 end if;
 if v_type='purchase_bill' and (v_payable is null or not exists(select 1 from public.accounts a
  where a.id=v_payable and a.company_id=p_company_id and a.organization_id=v_org
   and a.account_type='liability' and a.is_active)) then
  raise exception using errcode='22023',message='Supplier payable control account is missing or inactive';
 end if;
 select ap.id into v_period_id from public.accounting_periods ap
  where ap.company_id=p_company_id and ap.organization_id=v_org and ap.status='open'
   and v_date between ap.starts_on and ap.ends_on order by ap.starts_on desc limit 1;
 if v_period_id is null then raise exception using errcode='22023',message='Invoice date is not inside an open accounting period'; end if;
 if v_type='sales_invoice' then
  select pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
    'account_id',v_receivable,'description','Accounts receivable - '||v_number,'debit',v_total,'credit',0))
   || coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'account_id',l.account_id,'description',l.description,'debit',0,'credit',l.line_total)
      order by l.line_number) from public.commercial_invoice_lines l
      where l.invoice_id=p_invoice_id and l.company_id=p_company_id),'[]'::jsonb)
   || coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'account_id',t.tax_account_id,'description','Output tax - '||v_number,'debit',0,'credit',t.tax_amount))
      from (select l.tax_account_id,sum(l.tax_amount) tax_amount
       from public.commercial_invoice_lines l where l.invoice_id=p_invoice_id
        and l.company_id=p_company_id and l.tax_amount>0 group by l.tax_account_id) t),'[]'::jsonb)
   into v_lines;
 else
  select coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'account_id',l.account_id,'description',l.description,'debit',l.line_total,'credit',0)
      order by l.line_number) from public.commercial_invoice_lines l
      where l.invoice_id=p_invoice_id and l.company_id=p_company_id),'[]'::jsonb)
   || coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'account_id',t.tax_account_id,'description','Input tax - '||v_number,'debit',t.tax_amount,'credit',0))
      from (select l.tax_account_id,sum(l.tax_amount) tax_amount
       from public.commercial_invoice_lines l where l.invoice_id=p_invoice_id
        and l.company_id=p_company_id and l.tax_amount>0 group by l.tax_account_id) t),'[]'::jsonb)
   || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'account_id',v_payable,'description','Accounts payable - '||v_number,'debit',0,'credit',v_total))
   into v_lines;
 end if;
 select d.entry_id into v_journal_id from public.create_journal_draft(
  v_org,p_company_id,v_period_id,v_date,
  case when v_type='sales_invoice' then 'Sales invoice ' else 'Purchase bill ' end||v_number,v_lines) d;
 if v_journal_id is null then raise exception using errcode='22023',message='Journal draft creation could not be confirmed'; end if;
 update public.commercial_invoices i set status='journal_draft_created',journal_entry_id=v_journal_id
  where i.id=p_invoice_id and i.company_id=p_company_id and i.status='approved' and i.journal_entry_id is null;
 if not found then raise exception using errcode='40001',message='Invoice state changed during journal creation'; end if;
 insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
 values(v_org,p_company_id,v_actor,'commercial_invoice.journal_draft_created','commercial_invoice',p_invoice_id,
  pg_catalog.jsonb_build_object('journal_entry_id',v_journal_id,'tax_included',true));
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


-- Serialize overlapping effective-date checks for the same company/code, including direct writes.
create or replace function private.guard_company_tax_code_overlap()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
begin
 perform pg_catalog.pg_advisory_xact_lock(
  pg_catalog.hashtextextended(new.company_id::text||':'||new.code,0));
 if exists(select 1 from public.company_tax_codes tc
  where tc.company_id=new.company_id and tc.code=new.code and tc.id<>coalesce(new.id,'00000000-0000-0000-0000-000000000000'::uuid)
   and tc.effective_from<=coalesce(new.effective_to,'infinity'::date)
   and coalesce(tc.effective_to,'infinity'::date)>=new.effective_from) then
  raise exception using errcode='23505',message='Tax code effective dates cannot overlap';
 end if;
 return new;
end;
$function$;
revoke all on function private.guard_company_tax_code_overlap() from public,anon,authenticated;
create trigger company_tax_codes_prevent_overlapping_periods
 before insert or update on public.company_tax_codes
 for each row execute function private.guard_company_tax_code_overlap();
