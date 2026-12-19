begin;
select plan(55);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at)
values
 ('00000000-0000-4000-8000-000000000081','authenticated','authenticated','inventory-reversal-admin@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000082','authenticated','authenticated','inventory-reversal-approver@example.invalid','',now(),now(),now()),
 ('00000000-0000-4000-8000-000000000083','authenticated','authenticated','inventory-reversal-other-tenant@example.invalid','',now(),now(),now());
insert into public.organizations(id,name) values
 ('10000000-0000-4000-8000-000000000081','Inventory reversal tenant A'),
 ('10000000-0000-4000-8000-000000000083','Inventory reversal tenant B');
insert into public.organization_members(organization_id,user_id,role) values
 ('10000000-0000-4000-8000-000000000081','00000000-0000-4000-8000-000000000081','admin'),
 ('10000000-0000-4000-8000-000000000081','00000000-0000-4000-8000-000000000082','approver'),
 ('10000000-0000-4000-8000-000000000083','00000000-0000-4000-8000-000000000083','owner');
insert into public.companies(id,organization_id,legal_name) values
 ('20000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081','Inventory reversal company A'),
 ('20000000-0000-4000-8000-000000000083','10000000-0000-4000-8000-000000000083','Inventory reversal company B');

insert into public.accounts(id,organization_id,company_id,code,name,account_type) values
 ('30000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081','1300','Inventory asset','asset'),
 ('30000000-0000-4000-8000-000000000082','10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081','5100','Cost of goods sold','expense'),
 ('30000000-0000-4000-8000-000000000083','10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081','2100','Receipt clearing','liability');
insert into public.accounting_periods(id,organization_id,company_id,name,starts_on,ends_on,status)
values ('25000000-0000-4000-8000-000000000081','10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081','FY2026','2026-01-01','2026-12-31','open');

create or replace procedure pg_temp.post_costed_inventory_adjustment(p_company_id uuid,p_adjustment_id uuid,p_post_stock boolean default true)
language plpgsql
as $test$
declare v_journal uuid;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
 perform public.approve_inventory_adjustment(p_company_id,p_adjustment_id);
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);
 select journal_entry_id into v_journal
 from public.create_inventory_adjustment_journal(p_company_id,p_adjustment_id);
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
 perform public.approve_journal_entry(p_company_id,v_journal);
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
 perform set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);
 perform public.post_journal_entry(p_company_id,v_journal);
 if p_post_stock then perform public.post_inventory_adjustment(p_company_id,p_adjustment_id); end if;
end;
$test$;

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);

select set_config('test.item_id',(select item_id::text from public.create_inventory_item(
 '10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081',
 'SKU-REV-1','Reversal test item','pcs','30000000-0000-4000-8000-000000000081','30000000-0000-4000-8000-000000000082','30000000-0000-4000-8000-000000000083')),true);
select set_config('test.warehouse_id',(select warehouse_id::text from public.create_inventory_warehouse(
 '10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081',
 'WH-REV-1','Reversal warehouse')),true);
select is((select count(*)::integer from public.inventory_items where id=current_setting('test.item_id')::uuid),1,
 'inventory reversal fixture item created');
select is((select count(*)::integer from public.inventory_warehouses where id=current_setting('test.warehouse_id')::uuid),1,
 'inventory reversal fixture warehouse created');

select set_config('test.receipt_id',(select adjustment_id::text from public.create_inventory_adjustment(
 '10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081',
 current_setting('test.warehouse_id')::uuid,'REV-REC-001','2026-06-01','Initial receipt for reversal test',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
  'item_id',current_setting('test.item_id'),'movement_type','receipt','quantity','10','unit_cost','4.25')))),true);
select is((select status from public.inventory_adjustments where id=current_setting('test.receipt_id')::uuid),
 'draft','original receipt adjustment starts as draft');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
select is((select status from public.inventory_adjustments where id=current_setting('test.receipt_id')::uuid),'draft','original receipt remains a draft before approval');
call pg_temp.post_costed_inventory_adjustment('20000000-0000-4000-8000-000000000081',current_setting('test.receipt_id')::uuid);
select is((select status from public.inventory_adjustments where id=current_setting('test.receipt_id')::uuid),'posted','original receipt and linked journal post');
select is((select quantity_on_hand from public.inventory_on_hand
 where company_id='20000000-0000-4000-8000-000000000081'
  and warehouse_id=current_setting('test.warehouse_id')::uuid
  and item_id=current_setting('test.item_id')::uuid),10::numeric,
 'posted receipt increases on-hand quantity');

-- A user who belongs only to another organization cannot create a reversal.
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000073',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000073","role":"authenticated"}',true);
select throws_ok(
 $$select * from public.create_inventory_adjustment_reversal(
  '20000000-0000-4000-8000-000000000081',current_setting('test.receipt_id')::uuid,
  'REV-REC-CROSS-TENANT','2026-06-02','Cross-tenant reversal attempt')$$,
 '42501','Inventory reversal permission required',
 'cross-tenant member cannot create an inventory reversal');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);

select set_config('test.issue_id',(select adjustment_id::text from public.create_inventory_adjustment(
 '10000000-0000-4000-8000-000000000081','20000000-0000-4000-8000-000000000081',
 current_setting('test.warehouse_id')::uuid,'REV-ISS-001','2026-06-02','Issue stock before reversal',
 pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
  'item_id',current_setting('test.item_id'),'movement_type','issue','quantity','7')))),true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
select is((select status from public.inventory_adjustments where id=current_setting('test.issue_id')::uuid),'draft','stock issue remains a draft before approval');
call pg_temp.post_costed_inventory_adjustment('20000000-0000-4000-8000-000000000081',current_setting('test.issue_id')::uuid);
select is((select status from public.inventory_adjustments where id=current_setting('test.issue_id')::uuid),'posted','stock issue and linked journal post');
select is((select quantity_on_hand from public.inventory_on_hand
 where company_id='20000000-0000-4000-8000-000000000081'
  and warehouse_id=current_setting('test.warehouse_id')::uuid
  and item_id=current_setting('test.item_id')::uuid),3::numeric,
 'posted stock issue reduces on-hand quantity');

-- Reversing the original receipt would issue ten units, but only three remain.
select set_config('test.failed_receipt_reversal_id',r.reversal_adjustment_id::text,true)
from public.create_inventory_adjustment_reversal(
 '20000000-0000-4000-8000-000000000081',current_setting('test.receipt_id')::uuid,
 'REV-REC-001-R1','2026-06-03','Attempt receipt reversal while seven units are consumed'
) r;
select is((select status from public.inventory_adjustments where id=current_setting('test.failed_receipt_reversal_id')::uuid),
 'draft','inventory reversal creates an offsetting draft adjustment');
select is((select movement_type from public.inventory_adjustment_lines
 where adjustment_id=current_setting('test.failed_receipt_reversal_id')::uuid),
 'issue','receipt reversal creates an opposite issue line');
select is((select status from public.inventory_adjustments where id=current_setting('test.receipt_id')::uuid),
 'posted','original adjustment remains posted while reversal is pending');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
select is((select status from public.inventory_adjustments where id=current_setting('test.failed_receipt_reversal_id')::uuid),'draft','receipt reversal awaits approval');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
select is((select status from public.approve_inventory_adjustment(
 '20000000-0000-4000-8000-000000000081',current_setting('test.failed_receipt_reversal_id')::uuid)),
 'approved','independent approver approves receipt reversal');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);
select throws_ok(
  $$select * from public.create_inventory_adjustment_journal('20000000-0000-4000-8000-000000000081',current_setting('test.failed_receipt_reversal_id')::uuid)$$,
 '22023','Insufficient valued on-hand stock for inventory issue',
 'receipt reversal cannot create a costed journal when consumed stock is unavailable');
select is((select quantity_on_hand from public.inventory_on_hand
 where company_id='20000000-0000-4000-8000-000000000081'
  and warehouse_id=current_setting('test.warehouse_id')::uuid
  and item_id=current_setting('test.item_id')::uuid),3::numeric,
 'failed reversal posting leaves on-hand quantity unchanged');
select is((select status from public.cancel_inventory_adjustment_reversal(
 '20000000-0000-4000-8000-000000000081',current_setting('test.receipt_id')::uuid)),
 'cancelled','approved but unposted inventory reversal can be cancelled');
select is((select count(*)::integer from public.inventory_adjustments
 where id=current_setting('test.failed_receipt_reversal_id')::uuid),0,
 'cancelled reversal adjustment header is deleted');
select is((select status from public.inventory_adjustments where id=current_setting('test.receipt_id')::uuid),
 'posted','cancelling reversal leaves original adjustment posted');
select is((select quantity_on_hand from public.inventory_on_hand
 where company_id='20000000-0000-4000-8000-000000000081'
  and warehouse_id=current_setting('test.warehouse_id')::uuid
  and item_id=current_setting('test.item_id')::uuid),3::numeric,
 'cancelling reversal leaves stock quantity unchanged');
select is((select count(*)::integer from public.audit_events
 where event_type='inventory.adjustment_reversal_draft_cancelled'
  and entity_id=current_setting('test.receipt_id')::uuid),1,
 'inventory reversal cancellation is audited');

-- Reverse the issue first, restoring the ten units; then the original receipt
-- can be reversed without creating negative stock.
select set_config('test.issue_reversal_id',r.reversal_adjustment_id::text,true)
from public.create_inventory_adjustment_reversal(
 '20000000-0000-4000-8000-000000000081',current_setting('test.issue_id')::uuid,
 'REV-ISS-001-R1','2026-06-04','Reverse posted stock issue'
) r;
select is((select movement_type from public.inventory_adjustment_lines
 where adjustment_id=current_setting('test.issue_reversal_id')::uuid),
 'receipt','issue reversal creates an opposite receipt line');
select is((select unit_cost from public.inventory_adjustment_lines
 where adjustment_id=current_setting('test.issue_reversal_id')::uuid),4.25::numeric,
 'issue reversal receipt carries forward the original moving-average unit cost');

-- A reversal can be cancelled after its exact GL draft and copied allocations
-- have been created, but before that journal is approved or posted.
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
select is((select status from public.approve_inventory_adjustment(
 '20000000-0000-4000-8000-000000000081',current_setting('test.issue_reversal_id')::uuid)),
 'approved','temporary issue reversal is independently approved');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000081","role":"authenticated"}',true);
select set_config('test.cancelled_issue_journal_id',(select journal_entry_id::text
 from public.create_inventory_adjustment_journal(
 '20000000-0000-4000-8000-000000000081',current_setting('test.issue_reversal_id')::uuid)),true);
select ok(current_setting('test.cancelled_issue_journal_id') is not null,
 'temporary reversal creates an exact linked journal draft');
select is((select count(*)::integer from public.inventory_cost_allocations
 where adjustment_id=current_setting('test.issue_reversal_id')::uuid),1,
 'temporary reversal stores copied cost allocation before cancellation');
select is((select status from public.cancel_inventory_adjustment_reversal(
 '20000000-0000-4000-8000-000000000081',current_setting('test.issue_id')::uuid)),
 'cancelled','approved reversal with an unposted GL draft can be cancelled atomically');
select is((select count(*)::integer from public.journal_entries
 where id=current_setting('test.cancelled_issue_journal_id')::uuid),0,
 'cancelling reversal deletes its unposted journal draft');
select is((select count(*)::integer from public.inventory_cost_allocations
 where adjustment_id=current_setting('test.issue_reversal_id')::uuid),0,
 'cancelling reversal deletes its copied cost allocations');
select is((select count(*)::integer from public.inventory_adjustments
 where id=current_setting('test.issue_reversal_id')::uuid),0,
 'cancelling reversal deletes its unposted stock adjustment');
select is((select status from public.inventory_adjustments where id=current_setting('test.issue_id')::uuid),
 'posted','cancelling linked reversal journal leaves original issue posted');
select is((select quantity_on_hand from public.inventory_on_hand
 where company_id='20000000-0000-4000-8000-000000000081'
  and warehouse_id=current_setting('test.warehouse_id')::uuid
  and item_id=current_setting('test.item_id')::uuid),3::numeric,
 'cancelling linked reversal journal leaves on-hand quantity unchanged');

select set_config('test.issue_reversal_id',r.reversal_adjustment_id::text,true)
from public.create_inventory_adjustment_reversal(
 '20000000-0000-4000-8000-000000000081',current_setting('test.issue_id')::uuid,
 'REV-ISS-001-R2','2026-06-04','Create final issue reversal after cancellation'
) r;
select is((select movement_type from public.inventory_adjustment_lines
 where adjustment_id=current_setting('test.issue_reversal_id')::uuid),
 'receipt','final issue reversal creates an opposite receipt line');
select is((select unit_cost from public.inventory_adjustment_lines
 where adjustment_id=current_setting('test.issue_reversal_id')::uuid),4.25::numeric,
 'final issue reversal carries forward the original moving-average unit cost');
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
select is((select status from public.inventory_adjustments where id=current_setting('test.issue_reversal_id')::uuid),'draft','final issue reversal awaits approval');
call pg_temp.post_costed_inventory_adjustment('20000000-0000-4000-8000-000000000081',current_setting('test.issue_reversal_id')::uuid);
select is((select status from public.inventory_adjustments where id=current_setting('test.issue_reversal_id')::uuid),'posted','issue reversal and linked journal post');
select is((select status from public.inventory_adjustments where id=current_setting('test.issue_id')::uuid),
 'reversed','original issue is marked reversed only after offset posts');
select ok((select journal_entry_id is not null from public.inventory_adjustments
 where id=current_setting('test.issue_reversal_id')::uuid),
 'issue reversal is linked to its own GL journal');
select is((select count(*)::integer from (
  ((select account_id,debit,credit,description from public.journal_entry_lines
   where journal_entry_id=(select journal_entry_id from public.inventory_adjustments where id=current_setting('test.issue_reversal_id')::uuid))
   except all
   (select account_id,credit,debit,description from public.journal_entry_lines
    where journal_entry_id=(select journal_entry_id from public.inventory_adjustments where id=current_setting('test.issue_id')::uuid)))
  union all
  ((select account_id,credit,debit,description from public.journal_entry_lines
   where journal_entry_id=(select journal_entry_id from public.inventory_adjustments where id=current_setting('test.issue_id')::uuid))
   except all
   (select account_id,debit,credit,description from public.journal_entry_lines
    where journal_entry_id=(select journal_entry_id from public.inventory_adjustments where id=current_setting('test.issue_reversal_id')::uuid)))
) differences),0,'issue reversal journal exactly swaps original account-side amounts and descriptions');
select is((select count(*)::integer from public.inventory_cost_allocations original_ca
 join public.inventory_adjustments original_h on original_h.id=original_ca.adjustment_id
 join public.inventory_cost_allocations reversal_ca
   on reversal_ca.adjustment_id=current_setting('test.issue_reversal_id')::uuid
  and reversal_ca.item_id=original_ca.item_id
 where original_ca.adjustment_id=current_setting('test.issue_id')::uuid
   and reversal_ca.movement_type='receipt'
   and reversal_ca.quantity=original_ca.quantity
   and reversal_ca.unit_cost=original_ca.unit_cost
   and reversal_ca.extended_cost=original_ca.extended_cost),1,
 'issue reversal preserves the original issue cost allocation');
select is((select quantity_on_hand from public.inventory_on_hand
 where company_id='20000000-0000-4000-8000-000000000081'
  and warehouse_id=current_setting('test.warehouse_id')::uuid
  and item_id=current_setting('test.item_id')::uuid),10::numeric,
 'reversing issue restores on-hand quantity while retaining both ledger records');

select set_config('test.receipt_reversal_id',r.reversal_adjustment_id::text,true)
from public.create_inventory_adjustment_reversal(
 '20000000-0000-4000-8000-000000000081',current_setting('test.receipt_id')::uuid,
 'REV-REC-001-R2','2026-06-05','Reverse original stock receipt after restoring issue'
) r;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000082',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000082","role":"authenticated"}',true);
select is((select status from public.inventory_adjustments where id=current_setting('test.receipt_reversal_id')::uuid),'draft','final receipt reversal awaits approval');
call pg_temp.post_costed_inventory_adjustment('20000000-0000-4000-8000-000000000081',current_setting('test.receipt_reversal_id')::uuid);
select is((select status from public.inventory_adjustments where id=current_setting('test.receipt_reversal_id')::uuid),'posted','final receipt reversal and linked journal post');
select is((select status from public.inventory_adjustments where id=current_setting('test.receipt_id')::uuid),
 'reversed','original receipt is marked reversed only after offset posts');
select ok((select journal_entry_id is not null from public.inventory_adjustments
 where id=current_setting('test.receipt_reversal_id')::uuid),
 'receipt reversal is linked to its own GL journal');
select is((select count(*)::integer from (
  ((select account_id,debit,credit,description from public.journal_entry_lines
   where journal_entry_id=(select journal_entry_id from public.inventory_adjustments where id=current_setting('test.receipt_reversal_id')::uuid))
   except all
   (select account_id,credit,debit,description from public.journal_entry_lines
    where journal_entry_id=(select journal_entry_id from public.inventory_adjustments where id=current_setting('test.receipt_id')::uuid)))
  union all
  ((select account_id,credit,debit,description from public.journal_entry_lines
   where journal_entry_id=(select journal_entry_id from public.inventory_adjustments where id=current_setting('test.receipt_id')::uuid))
   except all
   (select account_id,debit,credit,description from public.journal_entry_lines
    where journal_entry_id=(select journal_entry_id from public.inventory_adjustments where id=current_setting('test.receipt_reversal_id')::uuid)))
) differences),0,'receipt reversal journal exactly swaps original account-side amounts and descriptions');
select is((select count(*)::integer from public.inventory_cost_allocations original_ca
 join public.inventory_cost_allocations reversal_ca
   on reversal_ca.adjustment_id=current_setting('test.receipt_reversal_id')::uuid
  and reversal_ca.item_id=original_ca.item_id
 where original_ca.adjustment_id=current_setting('test.receipt_id')::uuid
   and reversal_ca.movement_type='issue'
   and reversal_ca.quantity=original_ca.quantity
   and reversal_ca.unit_cost=original_ca.unit_cost
   and reversal_ca.extended_cost=original_ca.extended_cost),1,
 'receipt reversal preserves the original receipt cost allocation');
select ok((select reversed_at is not null and reversed_by='00000000-0000-4000-8000-000000000081'::uuid
 and reversal_adjustment_id=current_setting('test.receipt_reversal_id')::uuid
 from public.inventory_adjustments where id=current_setting('test.receipt_id')::uuid),
 'original adjustment stores reversal timestamp, actor and offset adjustment');
select is((select quantity_on_hand from public.inventory_on_hand
 where company_id='20000000-0000-4000-8000-000000000081'
  and warehouse_id=current_setting('test.warehouse_id')::uuid
  and item_id=current_setting('test.item_id')::uuid),0::numeric,
 'original and reversal movements remain in history and net to zero');
select is((select inventory_value from public.inventory_valuation
 where company_id='20000000-0000-4000-8000-000000000081'
  and warehouse_id=current_setting('test.warehouse_id')::uuid
  and item_id=current_setting('test.item_id')::uuid),0::numeric,
 'reversed source allocations remain included so inventory valuation nets to zero');

select throws_ok(
 $$select * from public.cancel_inventory_adjustment_reversal('20000000-0000-4000-8000-000000000081',current_setting('test.receipt_id')::uuid)$$,
 'P0002','Pending inventory adjustment reversal draft not found',
 'posted inventory reversal cannot be cancelled');
select throws_ok(
 $$select * from public.create_inventory_adjustment_reversal(
 '20000000-0000-4000-8000-000000000081',current_setting('test.receipt_id')::uuid,
 'REV-REC-001-R3','2026-06-06','Duplicate reversal of reversed adjustment')$$,
 '55000','Only an original posted inventory adjustment without a pending reversal can be reversed',
 'already reversed original adjustment cannot be reversed twice');
select throws_ok(
 $$select * from public.create_inventory_adjustment_reversal(
 '20000000-0000-4000-8000-000000000081',current_setting('test.receipt_reversal_id')::uuid,
 'REV-REC-001-R4','2026-06-06','Attempt to reverse reversal adjustment')$$,
 '55000','Only an original posted inventory adjustment without a pending reversal can be reversed',
 'reversal adjustment itself cannot be reversed through this workflow');

set local role service_role;
select throws_ok(
 $$update public.inventory_adjustments set reason='tampered reversed record'
 where id=current_setting('test.receipt_id')::uuid$$,
 '55000','Posted inventory adjustments are immutable',
 'reversed source adjustment remains immutable');
reset role;
set local role authenticated;

select * from finish();
reset role;
rollback;
