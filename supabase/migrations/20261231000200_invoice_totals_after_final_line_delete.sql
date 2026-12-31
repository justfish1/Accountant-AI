-- Keep commercial invoice totals correct when the final draft line is deleted.
-- The original trigger skipped recalculation when no lines remained, leaving stale totals.
create or replace function private.recalculate_commercial_invoice_totals()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_invoice_id uuid;
begin
  if tg_op='DELETE' then
    v_invoice_id:=old.invoice_id;
  elsif tg_op='UPDATE' and old.invoice_id is distinct from new.invoice_id then
    update public.commercial_invoices i
     set subtotal_amount=coalesce((select sum(l.line_total) from public.commercial_invoice_lines l
         where l.company_id=i.company_id and l.invoice_id=i.id),0),
         tax_total_amount=coalesce((select sum(l.tax_amount) from public.commercial_invoice_lines l
         where l.company_id=i.company_id and l.invoice_id=i.id),0),
         total_amount=coalesce((select sum(l.line_total+l.tax_amount) from public.commercial_invoice_lines l
         where l.company_id=i.company_id and l.invoice_id=i.id),0)
     where i.id=old.invoice_id;
    v_invoice_id:=new.invoice_id;
  else
    v_invoice_id:=new.invoice_id;
  end if;
  update public.commercial_invoices i
   set subtotal_amount=coalesce((select sum(l.line_total) from public.commercial_invoice_lines l
       where l.company_id=i.company_id and l.invoice_id=i.id),0),
       tax_total_amount=coalesce((select sum(l.tax_amount) from public.commercial_invoice_lines l
       where l.company_id=i.company_id and l.invoice_id=i.id),0),
       total_amount=coalesce((select sum(l.line_total+l.tax_amount) from public.commercial_invoice_lines l
       where l.company_id=i.company_id and l.invoice_id=i.id),0)
   where i.id=v_invoice_id;
  return case when tg_op='DELETE' then old else new end;
end;
$function$;
revoke all on function private.recalculate_commercial_invoice_totals() from public,anon,authenticated;
