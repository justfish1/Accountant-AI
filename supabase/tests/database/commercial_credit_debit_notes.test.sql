begin;
select plan(10);

select ok(to_regclass('public.commercial_credit_debit_notes') is not null,
  'commercial credit/debit note header table exists');
select ok(to_regclass('public.commercial_credit_debit_note_lines') is not null,
  'commercial credit/debit note lines table exists');
select ok((select c.relrowsecurity from pg_catalog.pg_class c
  where c.oid='public.commercial_credit_debit_notes'::regclass),
  'credit/debit note headers enforce row-level security');
select ok((select c.relrowsecurity from pg_catalog.pg_class c
  where c.oid='public.commercial_credit_debit_note_lines'::regclass),
  'credit/debit note lines enforce row-level security');
select ok(not has_table_privilege('authenticated','public.commercial_credit_debit_notes','INSERT')
  and not has_table_privilege('authenticated','public.commercial_credit_debit_notes','UPDATE')
  and not has_table_privilege('authenticated','public.commercial_credit_debit_notes','DELETE'),
  'authenticated clients cannot directly mutate note headers');
select ok(not has_table_privilege('authenticated','public.commercial_credit_debit_note_lines','INSERT')
  and not has_table_privilege('authenticated','public.commercial_credit_debit_note_lines','UPDATE')
  and not has_table_privilege('authenticated','public.commercial_credit_debit_note_lines','DELETE'),
  'authenticated clients cannot directly mutate note lines');

select ok(to_regprocedure('public.create_commercial_credit_debit_note(uuid,uuid,uuid,text,text,date,text,jsonb,text)') is not null,
  'authenticated draft creation RPC is installed');
select ok(to_regprocedure('public.approve_commercial_credit_debit_note(uuid,uuid)') is not null,
  'independent approval RPC is installed');
select ok(to_regprocedure('public.void_commercial_credit_debit_note_draft(uuid,uuid,text)') is not null,
  'reason-required draft void RPC is installed');
select ok(to_regprocedure('public.create_commercial_credit_debit_note_journal_draft(uuid,uuid)') is not null,
  'separate journal-draft RPC is installed');

select * from finish();
rollback;
