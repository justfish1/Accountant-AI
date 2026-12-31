-- Prevent the generic journal reversal path from desynchronizing operational subledgers.
-- Until each module exposes an atomic, audited reversal workflow, linked journals
-- must be reversed only through a module-specific workflow (or remain unreversed).
create or replace function private.prevent_generic_reversal_of_subledger_journal()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_linked boolean := false;
  v_inventory_table oid;
begin
  if new.reversal_of_entry_id is null then
    return new;
  end if;

  select
    exists (
      select 1 from public.commercial_invoices i
      where i.company_id = new.company_id
        and i.journal_entry_id = new.reversal_of_entry_id
    )
    or exists (
      select 1 from public.commercial_payments p
      where p.company_id = new.company_id
        and p.journal_entry_id = new.reversal_of_entry_id
    )
    or exists (
      select 1 from public.commercial_credit_debit_notes n
      where n.company_id = new.company_id
        and n.journal_entry_id = new.reversal_of_entry_id
    )
    or exists (
      select 1 from public.fixed_asset_depreciation_runs r
      where r.company_id = new.company_id
        and r.journal_entry_id = new.reversal_of_entry_id
    )
    or exists (
      select 1
      from public.bank_reconciliation_matches m
      join public.journal_entry_lines jl
        on jl.id = m.journal_entry_line_id
       and jl.company_id = m.company_id
      where m.company_id = new.company_id
        and m.voided_at is null
        and jl.journal_entry_id = new.reversal_of_entry_id
    )
  into v_linked;

  -- Inventory GL linkage is delivered on a parallel feature branch. Check
  -- the column at runtime so this guard also migrates cleanly before that
  -- branch is integrated, without compiling against a missing column.
  v_inventory_table := pg_catalog.to_regclass('public.inventory_adjustments');
  if not v_linked
     and v_inventory_table is not null
     and exists (
       select 1
       from pg_catalog.pg_attribute a
       where a.attrelid = v_inventory_table
         and a.attname = 'journal_entry_id'
         and a.attnum > 0
         and not a.attisdropped
     )
  then
    execute
      'select exists (
         select 1
         from public.inventory_adjustments a
         where a.company_id = $1
           and a.journal_entry_id = $2
       )'
      into v_linked
      using new.company_id, new.reversal_of_entry_id;
  end if;

  if v_linked then
    raise exception using
      errcode = '55000',
      message = 'Journal entry is linked to an operational subledger; use a module-specific reversal workflow';
  end if;

  return new;
end;
$function$;

revoke all on function private.prevent_generic_reversal_of_subledger_journal() from public, anon, authenticated;

drop trigger if exists journal_entries_block_generic_subledger_reversal on public.journal_entries;
create trigger journal_entries_block_generic_subledger_reversal
before insert or update of reversal_of_entry_id
on public.journal_entries
for each row
execute function private.prevent_generic_reversal_of_subledger_journal();
