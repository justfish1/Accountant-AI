-- Settle net salaries from a cash or bank account, as a draft journal.
alter table public.payroll_runs add column payment_journal_entry_id uuid;
alter table public.payroll_runs add constraint payroll_runs_payment_entry_fk
  foreign key (company_id,payment_journal_entry_id) references public.journal_entries(company_id,id) on delete restrict;
create index payroll_runs_payment_entry_idx on public.payroll_runs(company_id,payment_journal_entry_id);

create or replace function private.payroll_payment_is_live(p_company_id uuid,p_entry_id uuid)
returns boolean language sql stable security definer set search_path=''
as $function$
  select p_entry_id is not null and not exists(select 1 from public.journal_entries r
    where r.company_id=p_company_id and r.reversal_of_entry_id=p_entry_id and r.status='posted');
$function$;
revoke all on function private.payroll_payment_is_live(uuid,uuid) from public,anon,authenticated;

create or replace function private.guard_paid_payroll_run()
returns trigger language plpgsql security definer set search_path=''
as $function$
begin
  if new.status='void' and old.status<>'void'
    and private.payroll_payment_is_live(old.company_id,old.payment_journal_entry_id) then
    raise exception using errcode='22023',message='Reverse the salary payment before voiding the run';
  end if;
  return new;
end;
$function$;
revoke all on function private.guard_paid_payroll_run() from public,anon,authenticated;
create trigger payroll_run_guard_paid before update of status on public.payroll_runs
  for each row execute function private.guard_paid_payroll_run();

create or replace function private.pay_payroll_run(p_company_id uuid,p_run_id uuid,p_account_id uuid,p_date date)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare
  v_org uuid; v_r public.payroll_runs%rowtype; v_period uuid; v_net numeric; v_entry uuid;
begin
  v_org:=private.require_payroll_role(p_company_id,array['owner','admin','accountant']);
  select * into v_r from public.payroll_runs r where r.id=p_run_id and r.company_id=p_company_id for update;
  if v_r.id is null or v_r.status<>'journal_draft_created'
    or not exists(select 1 from public.journal_entries je where je.id=v_r.journal_entry_id
      and je.company_id=p_company_id and je.status='posted')
    or exists(select 1 from public.journal_entries r where r.company_id=p_company_id
      and r.reversal_of_entry_id=v_r.journal_entry_id) then
    raise exception using errcode='22023',message='Post the payroll journal before paying salaries';
  end if;
  if private.payroll_payment_is_live(p_company_id,v_r.payment_journal_entry_id) then
    raise exception using errcode='22023',message='Salaries for this run already have a payment entry';
  end if;
  if not exists(select 1 from public.accounts a where a.id=p_account_id and a.company_id=p_company_id
    and a.is_active and a.is_cash_bank) then
    raise exception using errcode='22023',message='Choose an active cash or bank account';
  end if;
  select ap.id into v_period from public.accounting_periods ap where ap.company_id=p_company_id
    and ap.status='open' and p_date between ap.starts_on and ap.ends_on order by ap.starts_on desc limit 1;
  if v_period is null then
    raise exception using errcode='22023',message='Entry date must be inside an open accounting period';
  end if;
  select sum(l.net_pay) into v_net from public.payroll_run_lines l where l.run_id=v_r.id;
  select d.entry_id into v_entry from public.create_journal_draft(v_org,p_company_id,v_period,p_date,
    'Salary payment '||pg_catalog.to_char(v_r.payroll_month,'YYYY-MM'),
    pg_catalog.jsonb_build_array(
      pg_catalog.jsonb_build_object('account_id',v_r.settings_snapshot->>'salaries_payable_account_id',
        'description','Net salaries paid','debit',v_net,'credit',0),
      pg_catalog.jsonb_build_object('account_id',p_account_id,'description','Net salaries paid','debit',0,'credit',v_net))) d;
  if v_entry is null then raise exception using errcode='22023',message='Journal draft creation could not be confirmed'; end if;
  update public.payroll_runs set payment_journal_entry_id=v_entry where id=v_r.id;
  insert into public.audit_events(organization_id,company_id,actor_user_id,event_type,entity_type,entity_id,details)
  values(v_org,p_company_id,auth.uid(),'payroll_run.payment_draft_created','payroll_run',v_r.id,
    pg_catalog.jsonb_build_object('journal_entry_id',v_entry,'net_pay',v_net));
  return v_entry;
end;
$function$;
create or replace function public.pay_payroll_run(p_company_id uuid,p_run_id uuid,p_account_id uuid,p_date date)
returns uuid language sql security invoker set search_path=''
as $function$ select private.pay_payroll_run($1,$2,$3,$4); $function$;
revoke all on function private.pay_payroll_run(uuid,uuid,uuid,date),public.pay_payroll_run(uuid,uuid,uuid,date) from public,anon,authenticated;
grant execute on function private.pay_payroll_run(uuid,uuid,uuid,date),public.pay_payroll_run(uuid,uuid,uuid,date) to authenticated;
