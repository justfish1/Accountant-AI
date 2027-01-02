-- Period VAT summary from posted entries, in base currency.
-- Security invoker: row level security limits rows to the caller's organization.
create or replace function public.get_vat_report(p_company_id uuid,p_from date,p_to date)
returns jsonb language sql stable security invoker set search_path=''
as $function$
with entries as (
  -- Invoice journals count positively; posted reversals count negatively in their own period.
  select i.id as invoice_id,i.document_type,i.exchange_rate,1 as sign
  from public.commercial_invoices i
  join public.journal_entries je on je.id=i.journal_entry_id and je.company_id=i.company_id
  where i.company_id=p_company_id and je.status in ('posted','reversed') and je.entry_date between p_from and p_to
  union all
  select i.id,i.document_type,i.exchange_rate,-1
  from public.commercial_invoices i
  join public.journal_entries r on r.reversal_of_entry_id=i.journal_entry_id and r.company_id=i.company_id
  where i.company_id=p_company_id and r.status in ('posted','reversed') and r.entry_date between p_from and p_to
), invoice_lines as (
  select case when e.document_type='sales_invoice' then 'output' else 'input' end as direction,
    l.tax_code_snapshot as code,l.tax_category_snapshot as category,l.tax_rate_percent as rate,
    sum(e.sign*round(l.line_total*coalesce(e.exchange_rate,1),4)) as base_amount,
    sum(e.sign*round(l.tax_amount*coalesce(e.exchange_rate,1),4)) as tax_amount
  from entries e
  join public.commercial_invoice_lines l on l.invoice_id=e.invoice_id and l.company_id=p_company_id
  group by 1,2,3,4
), tax_accounts as (
  select output_tax_account_id as account_id,'output' as direction from public.company_tax_codes
   where company_id=p_company_id and output_tax_account_id is not null
  union
  select input_tax_account_id,'input' from public.company_tax_codes
   where company_id=p_company_id and input_tax_account_id is not null
), ledger as (
  select t.direction,
    sum(case when t.direction='output' then l.credit-l.debit else l.debit-l.credit end) as amount
  from tax_accounts t
  join public.journal_entry_lines l on l.account_id=t.account_id and l.company_id=p_company_id
  join public.journal_entries je on je.id=l.journal_entry_id and je.company_id=p_company_id
  where je.status in ('posted','reversed') and je.entry_date between p_from and p_to
  group by t.direction
)
select pg_catalog.jsonb_build_object(
  'lines',coalesce((select pg_catalog.jsonb_agg(pg_catalog.to_jsonb(x) order by x.direction desc,x.code)
    from invoice_lines x),'[]'::jsonb),
  'output_tax',coalesce((select sum(tax_amount) from invoice_lines where direction='output'),0),
  'input_tax',coalesce((select sum(tax_amount) from invoice_lines where direction='input'),0),
  'ledger_output_tax',coalesce((select amount from ledger where direction='output'),0),
  'ledger_input_tax',coalesce((select amount from ledger where direction='input'),0),
  'notes',coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'note_number',n.note_number,'note_type',n.note_type,'note_date',n.note_date,
      'total_amount',n.total_amount,'currency',n.currency) order by n.note_date,n.note_number)
    from public.commercial_credit_debit_notes n
    join public.journal_entries je on je.id=n.journal_entry_id and je.company_id=n.company_id
    where n.company_id=p_company_id and je.status in ('posted','reversed')
      and je.entry_date between p_from and p_to),'[]'::jsonb)
);
$function$;
revoke all on function public.get_vat_report(uuid,date,date) from public,anon,authenticated;
grant execute on function public.get_vat_report(uuid,date,date) to authenticated;
