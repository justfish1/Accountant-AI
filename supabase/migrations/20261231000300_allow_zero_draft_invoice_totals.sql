-- Draft invoice lines may be temporarily absent during atomic replacement,
-- and deleting the final line must leave a valid zero-total draft.
-- Every non-draft invoice must still have a strictly positive total.
alter table public.commercial_invoices
  drop constraint if exists commercial_invoices_total_amount_check;

alter table public.commercial_invoices
  add constraint commercial_invoices_total_amount_check
  check (total_amount >= 0 and (status = 'draft' or total_amount > 0));
