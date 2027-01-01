-- Enforce business_partners.credit_limit when a sales invoice is approved.
-- A limit of 0 means "no limit". Exposure counts every approved or journalled
-- sales invoice of the customer, less posted receipts and posted credit notes,
-- plus posted debit notes. Drafts, voided and reversed invoices do not count.
create or replace function private.enforce_customer_credit_limit()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_limit numeric;
  v_exposure numeric;
begin
  -- Row lock serialises concurrent approvals for the same customer.
  select bp.credit_limit into v_limit
    from public.business_partners bp
    where bp.id=new.partner_id and bp.company_id=new.company_id
    for no key update;
  if coalesce(v_limit,0)=0 then return new; end if;

  select coalesce(sum(
      i.total_amount
      - coalesce((select sum(a.amount)
          from public.commercial_payment_allocations a
          join public.commercial_payments p on p.id=a.payment_id and p.company_id=a.company_id
          join public.journal_entries je on je.id=p.journal_entry_id and je.company_id=p.company_id
          where a.invoice_id=i.id and a.company_id=i.company_id
            and p.status='journal_draft_created' and je.status='posted'),0)
      - coalesce((select sum(case when n.note_type='sales_credit_note' then n.total_amount else -n.total_amount end)
          from public.commercial_credit_debit_notes n
          join public.journal_entries je on je.id=n.journal_entry_id and je.company_id=n.company_id
          where n.source_invoice_id=i.id and n.company_id=i.company_id
            and n.status='journal_draft_created' and je.status='posted'),0)
    ),0) into v_exposure
  from public.commercial_invoices i
  where i.company_id=new.company_id and i.partner_id=new.partner_id
    and i.document_type='sales_invoice' and i.id<>new.id
    and i.status in ('approved','journal_draft_created');

  if v_exposure+new.total_amount>v_limit then
    raise exception using errcode='22023',message='Customer credit limit exceeded';
  end if;
  return new;
end;
$function$;
revoke all on function private.enforce_customer_credit_limit() from public,anon,authenticated;

create trigger enforce_customer_credit_limit
  before update of status on public.commercial_invoices
  for each row
  when (old.status='draft' and new.status='approved' and new.document_type='sales_invoice')
  execute function private.enforce_customer_credit_limit();
