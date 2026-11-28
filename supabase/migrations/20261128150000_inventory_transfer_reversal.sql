-- Prepared locally. Remote application requires individual owner approval.
-- No existing transfers, grants, availability or company data are rewritten.
begin;
alter table public.inventory_transfers add constraint inventory_transfers_tenant_id_unique unique(tenant_id,id);
create table public.inventory_transfer_reversals (
 id uuid primary key default pg_catalog.gen_random_uuid(),
 tenant_id uuid not null references public.companies(id) on delete restrict,
 transfer_id uuid not null,
 foreign key(tenant_id,transfer_id) references public.inventory_transfers(tenant_id,id) on delete restrict,
 request_id uuid not null, reason text not null check(length(reason) between 3 and 1000),
 created_by_user_id uuid not null references auth.users(id) on delete restrict,
 created_at timestamptz not null default pg_catalog.clock_timestamp(),
 unique(tenant_id,request_id), unique(transfer_id)
);
alter table public.inventory_transfer_reversals enable row level security;
alter table public.inventory_transfer_reversals force row level security;
revoke all on public.inventory_transfer_reversals from public,anon,authenticated,service_role;
alter table public.inventory_movements drop constraint inventory_movements_movement_type_check;
alter table public.inventory_movements add constraint inventory_movements_movement_type_check check(movement_type in (
 'initial','entry','exit','adjustment_positive','adjustment_negative','transfer_out','transfer_in','physical_count_in','physical_count_out','service_consumption','service_reversal','purchase_receipt','purchase_receipt_reversal','sales_delivery','sales_return','transfer_reversal_out','transfer_reversal_in'
));
create or replace function app_private.apply_inventory_valuation_delta(p_tenant_id uuid,p_branch_id uuid,p_item_id uuid,p_movement_type text,p_quantity numeric,p_request_id uuid,p_actor_id uuid,p_reference text default null,p_unit_cost numeric default null,p_source_document_id uuid default null)
returns table(movement_id uuid,balance_after numeric,stock_value_after numeric,average_unit_cost_after numeric,applied_unit_cost numeric,applied_value numeric)
language plpgsql volatile security definer set search_path='' set row_security=off as $fn$
declare balance public.inventory_balances%rowtype; delta numeric; new_quantity numeric; new_value numeric; inbound boolean; selected_cost numeric; selected_value numeric; normalized_reference text; input_cost_mode text; existing public.inventory_movements%rowtype;
begin
  if p_quantity is null or p_quantity<=0 or p_request_id is null or p_movement_type not in ('initial','entry','exit','adjustment_positive','adjustment_negative','transfer_out','transfer_in','physical_count_in','physical_count_out','service_consumption','service_reversal','purchase_receipt','purchase_receipt_reversal','sales_delivery','sales_return','transfer_reversal_out','transfer_reversal_in') then raise exception 'Invalid inventory valuation delta' using errcode='22023'; end if;
  if p_quantity<>pg_catalog.round(p_quantity,4) then raise exception 'Inventory quantity precision exceeds four decimal places' using errcode='22023'; end if;
  if p_unit_cost is not null and (p_unit_cost<0 or p_unit_cost<>pg_catalog.round(p_unit_cost,8)) then raise exception 'Invalid inventory unit cost precision' using errcode='22023'; end if;
  inbound:=p_movement_type in ('initial','entry','adjustment_positive','transfer_in','physical_count_in','service_reversal','purchase_receipt','sales_return','transfer_reversal_in'); normalized_reference:=nullif(pg_catalog.btrim(p_reference),''); input_cost_mode:=case when p_unit_cost is null then 'derived' else 'explicit' end;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('inventory-request:'||p_tenant_id::text||':'||p_request_id::text,0)); perform app_private.lock_inventory_position(p_tenant_id,p_branch_id,p_item_id);
  select * into existing from public.inventory_movements where tenant_id=p_tenant_id and request_id=p_request_id;
  if found then
    if existing.branch_id is distinct from p_branch_id or existing.item_id is distinct from p_item_id or existing.movement_type is distinct from p_movement_type or existing.quantity is distinct from p_quantity or existing.reference_note is distinct from normalized_reference or existing.source_document_id is distinct from p_source_document_id or existing.created_by_user_id is distinct from p_actor_id or existing.unit_cost_input_mode is distinct from input_cost_mode or (input_cost_mode='explicit' and existing.unit_cost_applied is distinct from p_unit_cost) then raise exception 'Inventory request identifier belongs to a different payload' using errcode='23505'; end if;
    return query select existing.id,existing.balance_after,existing.stock_value_after,existing.average_unit_cost_after,existing.unit_cost_applied,existing.value_delta; return;
  end if;
  if not exists(select 1 from public.catalog_items where tenant_id=p_tenant_id and id=p_item_id and item_type='product' and status='active') or not exists(select 1 from public.branches where tenant_id=p_tenant_id and id=p_branch_id and status='active') then raise exception 'Active branch and product in this company are required' using errcode='23503'; end if;
  insert into public.inventory_balances(tenant_id,branch_id,item_id,quantity) values(p_tenant_id,p_branch_id,p_item_id,0) on conflict do nothing; select * into balance from public.inventory_balances where tenant_id=p_tenant_id and branch_id=p_branch_id and item_id=p_item_id for update;
  delta:=case when inbound then p_quantity else -p_quantity end; new_quantity:=balance.quantity+delta; if new_quantity<0 then raise exception 'Negative inventory is not allowed' using errcode='23514'; end if;
  if balance.valuation_status='pending' and not (inbound and balance.quantity=0 and p_unit_cost is not null) then raise exception 'Initial inventory valuation is required before this movement' using errcode='55000'; end if;
  if inbound then selected_cost:=coalesce(p_unit_cost,balance.average_unit_cost); if selected_cost is null then raise exception 'An explicit unit cost is required for the first valued inbound movement' using errcode='22023'; end if; selected_value:=pg_catalog.round(p_quantity*selected_cost,8); new_value:=pg_catalog.round(coalesce(balance.stock_value,0)+selected_value,8);
  else selected_cost:=case when p_movement_type in ('purchase_receipt_reversal','sales_return','transfer_reversal_out') then p_unit_cost else balance.average_unit_cost end; if selected_cost is null then raise exception 'Valued stock is required before an outbound movement' using errcode='55000'; end if; selected_value:=pg_catalog.round(p_quantity*selected_cost,8); if coalesce(balance.stock_value,0)<selected_value then raise exception 'Insufficient valued inventory for this reversal or outbound movement' using errcode='23514'; end if; new_value:=pg_catalog.round(balance.stock_value-selected_value,8); end if;
  if new_quantity=0 then update public.inventory_balances set quantity=0,valuation_status='valued',stock_value=0,average_unit_cost=0,valuation_updated_at=pg_catalog.clock_timestamp(),updated_at=pg_catalog.clock_timestamp() where tenant_id=p_tenant_id and branch_id=p_branch_id and item_id=p_item_id;
  else update public.inventory_balances set quantity=new_quantity,valuation_status='valued',stock_value=new_value,average_unit_cost=pg_catalog.round(new_value/new_quantity,8),valuation_updated_at=pg_catalog.clock_timestamp(),updated_at=pg_catalog.clock_timestamp() where tenant_id=p_tenant_id and branch_id=p_branch_id and item_id=p_item_id; end if;
  select * into balance from public.inventory_balances where tenant_id=p_tenant_id and branch_id=p_branch_id and item_id=p_item_id;
  insert into public.inventory_movements(tenant_id,branch_id,item_id,movement_type,quantity,balance_after,reference_note,request_id,created_by_user_id,unit_cost_applied,unit_cost_input_mode,value_delta,stock_value_after,average_unit_cost_after,source_document_id) values(p_tenant_id,p_branch_id,p_item_id,p_movement_type,p_quantity,balance.quantity,normalized_reference,p_request_id,p_actor_id,selected_cost,input_cost_mode,case when inbound then selected_value else -selected_value end,balance.stock_value,balance.average_unit_cost,p_source_document_id) returning id into movement_id;
  balance_after:=balance.quantity; stock_value_after:=balance.stock_value; average_unit_cost_after:=balance.average_unit_cost; applied_unit_cost:=selected_cost; applied_value:=selected_value; return next;
end;$fn$;
create or replace function public.operational_create_inventory_transfer(p_tenant_id uuid,p_source_branch_id uuid,p_destination_branch_id uuid,p_item_id uuid,p_quantity numeric,p_reference_note text,p_request_id uuid)
returns uuid language plpgsql volatile security definer set search_path='' set row_security=off as $fn$
declare actor uuid; transfer_id uuid; normalized_reference text; existing public.inventory_transfers%rowtype; origin_result record; destination_result record; available numeric;
begin
  actor:=app_private.assert_operational_permission(p_tenant_id,'transaction.inventory.transfer',p_source_branch_id);
  perform app_private.assert_operational_permission(p_tenant_id,'transaction.inventory.transfer',p_destination_branch_id);
  if not app_private.can_access_branch(p_tenant_id,p_destination_branch_id) or not exists(select 1 from public.branches where tenant_id=p_tenant_id and id in (p_source_branch_id,p_destination_branch_id) and status='active' group by tenant_id having count(*)=2) or p_source_branch_id=p_destination_branch_id or p_item_id is null or p_quantity is null or p_quantity<=0 or p_request_id is null then raise exception 'Invalid or unauthorized inventory transfer' using errcode='42501'; end if;
  if p_quantity<>pg_catalog.round(p_quantity,4) then raise exception 'Transfer quantity precision exceeds four decimal places' using errcode='22023'; end if;
  normalized_reference:=nullif(pg_catalog.btrim(p_reference_note),'');
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('inventory-transfer:'||p_tenant_id::text||':'||p_request_id::text,0));
  select * into existing from public.inventory_transfers where tenant_id=p_tenant_id and request_id=p_request_id;
  if found then
    if existing.source_branch_id is distinct from p_source_branch_id
       or existing.destination_branch_id is distinct from p_destination_branch_id
       or existing.item_id is distinct from p_item_id
       or existing.quantity is distinct from p_quantity
       or existing.reference_note is distinct from normalized_reference
       or existing.created_by_user_id is distinct from actor
       or existing.unit_cost is null
       or existing.total_value is null then
      raise exception 'Inventory transfer request identifier belongs to a different payload' using errcode='23505';
    end if;
    return existing.id;
  end if;
  if not exists(select 1 from public.catalog_items where tenant_id=p_tenant_id and id=p_item_id and item_type='product' and status='active') then raise exception 'Active product in this company required' using errcode='23503'; end if;
  perform app_private.lock_inventory_position(p_tenant_id,least(p_source_branch_id,p_destination_branch_id),p_item_id);
  perform app_private.lock_inventory_position(p_tenant_id,greatest(p_source_branch_id,p_destination_branch_id),p_item_id);
  select coalesce(b.quantity,0)-coalesce((select sum(r.quantity) from public.sales_order_inventory_reservations r join public.sales_orders so on so.id=r.sales_order_id where r.tenant_id=p_tenant_id and r.item_id=p_item_id and r.status='reserved' and so.branch_id=p_source_branch_id),0)-coalesce((select sum(r.quantity) from public.work_order_part_reservations r join public.work_orders wo on wo.id=r.work_order_id where r.tenant_id=p_tenant_id and r.item_id=p_item_id and r.status='reserved' and wo.branch_id=p_source_branch_id),0) into available from public.inventory_balances b where b.tenant_id=p_tenant_id and b.branch_id=p_source_branch_id and b.item_id=p_item_id;
  if coalesce(available,0)<p_quantity then raise exception 'Insufficient unreserved inventory for transfer' using errcode='23514'; end if;
  insert into public.inventory_transfers(tenant_id,source_branch_id,destination_branch_id,item_id,quantity,request_id,reference_note,created_by_user_id) values(p_tenant_id,p_source_branch_id,p_destination_branch_id,p_item_id,p_quantity,p_request_id,normalized_reference,actor) returning id into transfer_id;
  select * into origin_result from app_private.apply_inventory_valuation_delta(p_tenant_id,p_source_branch_id,p_item_id,'transfer_out',p_quantity,pg_catalog.gen_random_uuid(),actor,'Transfer '||transfer_id::text,null,transfer_id);
  select * into destination_result from app_private.apply_inventory_valuation_delta(p_tenant_id,p_destination_branch_id,p_item_id,'transfer_in',p_quantity,pg_catalog.gen_random_uuid(),actor,'Transfer '||transfer_id::text,origin_result.applied_unit_cost,transfer_id);
  update public.inventory_transfers set unit_cost=origin_result.applied_unit_cost,total_value=origin_result.applied_value where id=transfer_id;
  perform app_private.write_operational_audit('inventory.transfer.created',p_tenant_id,p_source_branch_id,transfer_id,actor,pg_catalog.jsonb_build_object('destination_branch_id',p_destination_branch_id,'item_id',p_item_id,'quantity',p_quantity,'unit_cost',origin_result.applied_unit_cost,'total_value',origin_result.applied_value));
  return transfer_id;
end;
$fn$;

create function public.operational_reverse_inventory_transfer(p_tenant_id uuid,p_transfer_id uuid,p_reason text,p_request_id uuid)
returns uuid language plpgsql volatile security definer set search_path='' set row_security=off as $fn$
declare original public.inventory_transfers%rowtype; prior public.inventory_transfer_reversals%rowtype; actor uuid; reversal_id uuid; reason_value text; incoming public.inventory_movements%rowtype;
begin
 select * into original from public.inventory_transfers where tenant_id=p_tenant_id and id=p_transfer_id;
 if not found then raise exception 'Transfer not found' using errcode='P0002'; end if;
 actor:=app_private.assert_operational_permission(p_tenant_id,'transaction.inventory.transfer',original.source_branch_id);
 perform app_private.assert_operational_permission(p_tenant_id,'transaction.inventory.transfer',original.destination_branch_id);
 reason_value:=pg_catalog.btrim(p_reason);
 if p_request_id is null or reason_value is null or length(reason_value) not between 3 and 1000 then raise exception 'Reversal reason and request required' using errcode='22023'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('inventory-transfer-reversal-request:'||p_tenant_id::text||':'||p_request_id::text,0));
 select * into prior from public.inventory_transfer_reversals where tenant_id=p_tenant_id and request_id=p_request_id;
 if found then
  if prior.transfer_id<>p_transfer_id or prior.reason<>reason_value or prior.created_by_user_id<>actor then raise exception 'Reversal request belongs to another payload' using errcode='23505'; end if;
  return prior.id;
 end if;
 perform app_private.lock_inventory_position(p_tenant_id,least(original.source_branch_id,original.destination_branch_id),original.item_id);
 perform app_private.lock_inventory_position(p_tenant_id,greatest(original.source_branch_id,original.destination_branch_id),original.item_id);
 if exists(select 1 from public.inventory_transfer_reversals where transfer_id=p_transfer_id) then raise exception 'Transfer already reversed' using errcode='23514'; end if;
 select * into incoming from public.inventory_movements where tenant_id=p_tenant_id and branch_id=original.destination_branch_id and item_id=original.item_id and source_document_id=p_transfer_id and movement_type='transfer_in';
 if not found or not exists(select 1 from public.inventory_movements m where m.tenant_id=p_tenant_id and m.branch_id=original.source_branch_id and m.item_id=original.item_id and m.source_document_id=p_transfer_id and m.movement_type='transfer_out' and m.quantity=original.quantity and m.unit_cost_applied=original.unit_cost and m.value_delta=-original.total_value) or original.unit_cost is null or original.total_value is null or incoming.quantity<>original.quantity or incoming.unit_cost_applied<>original.unit_cost or incoming.value_delta<>original.total_value then raise exception 'Original valued transfer traceability required' using errcode='55000'; end if;
 -- Moving-average stock has no lot allocation. Later outbound movements or
 -- reservations prevent proving the received units are still reversible.
 if exists(select 1 from public.inventory_movements m where m.tenant_id=p_tenant_id and m.branch_id=original.destination_branch_id and m.item_id=original.item_id and m.created_at>incoming.created_at and m.value_delta<0)
 or exists(select 1 from public.inventory_movements m where m.tenant_id=p_tenant_id and m.branch_id=original.destination_branch_id and m.item_id=original.item_id and m.created_at>incoming.created_at and m.movement_type in ('exit','adjustment_negative','transfer_out','physical_count_out','service_consumption','purchase_receipt_reversal','sales_delivery','transfer_reversal_out'))
 or exists(select 1 from public.work_order_part_reservations r join public.work_orders w on w.id=r.work_order_id where r.tenant_id=p_tenant_id and w.branch_id=original.destination_branch_id and r.item_id=original.item_id and r.status='reserved')
 or exists(select 1 from public.sales_order_inventory_reservations r join public.sales_orders s on s.id=r.sales_order_id where r.tenant_id=p_tenant_id and s.branch_id=original.destination_branch_id and r.item_id=original.item_id and r.status='reserved')
 then raise exception 'Transfer reversal blocked by later outbound stock or reservation' using errcode='55000'; end if;
 insert into public.inventory_transfer_reversals(tenant_id,transfer_id,request_id,reason,created_by_user_id) values(p_tenant_id,p_transfer_id,p_request_id,reason_value,actor) returning id into reversal_id;
 perform * from app_private.apply_inventory_valuation_delta(p_tenant_id,original.destination_branch_id,original.item_id,'transfer_reversal_out',original.quantity,pg_catalog.gen_random_uuid(),actor,'Transfer reversal '||p_transfer_id::text,original.unit_cost,reversal_id);
 perform * from app_private.apply_inventory_valuation_delta(p_tenant_id,original.source_branch_id,original.item_id,'transfer_reversal_in',original.quantity,pg_catalog.gen_random_uuid(),actor,'Transfer reversal '||p_transfer_id::text,original.unit_cost,reversal_id);
 perform app_private.write_operational_audit('inventory.transfer.reversed',p_tenant_id,original.source_branch_id,reversal_id,actor,pg_catalog.jsonb_build_object('transfer_id',p_transfer_id,'destination_branch_id',original.destination_branch_id,'quantity',original.quantity,'unit_cost',original.unit_cost,'total_value',original.total_value,'reason',reason_value));
 return reversal_id;
end;$fn$;

create function public.operational_list_inventory_transfers_v2(p_tenant_id uuid,p_branch_id uuid,p_limit integer default 50,p_offset integer default 0)
returns table(transfer_id uuid,source_branch_id uuid,destination_branch_id uuid,item_id uuid,item_code text,item_name text,quantity numeric,reference_note text,created_at timestamptz,unit_cost numeric,total_value numeric,reversed_at timestamptz)
language plpgsql stable security definer set search_path='' set row_security=off as $fn$
begin
 perform app_private.assert_operational_permission(p_tenant_id,'transaction.inventory.transfer',p_branch_id);
 if p_limit is null or p_limit not between 1 and 100 or p_offset is null or p_offset<0 then raise exception 'Invalid transfer pagination' using errcode='22023'; end if;
 return query select t.id,t.source_branch_id,t.destination_branch_id,t.item_id,i.code,i.name,t.quantity,t.reference_note,t.created_at,t.unit_cost,t.total_value,r.created_at
 from public.inventory_transfers t join public.catalog_items i on i.tenant_id=t.tenant_id and i.id=t.item_id
 left join public.inventory_transfer_reversals r on r.tenant_id=t.tenant_id and r.transfer_id=t.id
 where t.tenant_id=p_tenant_id and (t.source_branch_id=p_branch_id or t.destination_branch_id=p_branch_id)
 order by t.created_at desc,t.id desc limit p_limit offset p_offset;
end;$fn$;
alter function public.operational_reverse_inventory_transfer(uuid,uuid,text,uuid) owner to postgres;
alter function public.operational_list_inventory_transfers_v2(uuid,uuid,integer,integer) owner to postgres;
revoke all on function public.operational_reverse_inventory_transfer(uuid,uuid,text,uuid),public.operational_list_inventory_transfers_v2(uuid,uuid,integer,integer) from public,anon,authenticated,service_role;
grant execute on function public.operational_reverse_inventory_transfer(uuid,uuid,text,uuid),public.operational_list_inventory_transfers_v2(uuid,uuid,integer,integer) to authenticated;
commit;
