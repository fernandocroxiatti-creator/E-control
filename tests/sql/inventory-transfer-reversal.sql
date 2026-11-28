begin;
do $setup$
declare t uuid:='f8100000-0000-4000-8000-000000000001'; a uuid:='f8300000-0000-4000-8000-000000000001'; m uuid:='f8400000-0000-4000-8000-000000000001'; b uuid;
begin
 insert into auth.users(id,email,email_confirmed_at) values(a,'transfer-reversal@example.test',clock_timestamp());
 insert into public.companies(id,legal_name,status) values(t,'Transfer reversal isolated','active');
 insert into public.branches(id,tenant_id,code,name) values('f8200000-0000-4000-8000-000000000001',t,'A','Origin'),('f8200000-0000-4000-8000-000000000002',t,'B','Destination'),('f8200000-0000-4000-8000-000000000003',t,'C','No grant');
 insert into public.company_memberships(id,tenant_id,user_id,status,branch_access_mode,created_by_user_id) values(m,t,a,'active','all_branches',a);
 insert into public.access_role_definitions(role_key,display_name,scope,approval_state) values('transfer_test','Transfer test','company','approved');
 insert into public.membership_role_assignments(tenant_id,membership_id,role_key,branch_id,assigned_by_user_id) values(t,m,'transfer_test',null,a);
 update public.permission_definitions set approval_state='approved' where permission_key='transaction.inventory.transfer';
 update public.erp_transaction_authorization_catalog set approval_state='approved' where transaction_code='ZTR01';
 insert into public.company_module_availability(tenant_id,module_code,enabled,changed_by_user_id) values(t,'INV',true,a);
 insert into public.company_transaction_availability(tenant_id,transaction_code,enabled,changed_by_user_id) values(t,'ZTR01',true,a);
 foreach b in array array['f8200000-0000-4000-8000-000000000001'::uuid,'f8200000-0000-4000-8000-000000000002'::uuid] loop
 insert into public.company_role_permission_grants(tenant_id,branch_id,grant_scope,role_key,permission_key,reason,created_by_user_id) values(t,b,'branch','transfer_test','transaction.inventory.transfer','Isolated transfer test',a);
 end loop;
 insert into public.catalog_items(id,tenant_id,item_type,code,name,unit_of_measure,current_cost,selling_price,minimum_stock,reorder_point,request_id,created_by_user_id) values('f8500000-0000-4000-8000-000000000001',t,'product','TRANSFER-P','Transfer product','UN',10,20,0,0,gen_random_uuid(),a);
 perform * from app_private.apply_inventory_valuation_delta(t,'f8200000-0000-4000-8000-000000000001','f8500000-0000-4000-8000-000000000001','entry',10,gen_random_uuid(),a,'seed A',10,null);
 perform * from app_private.apply_inventory_valuation_delta(t,'f8200000-0000-4000-8000-000000000002','f8500000-0000-4000-8000-000000000001','entry',10,gen_random_uuid(),a,'seed B',20,null);
end;$setup$;
select set_config('request.jwt.claim.role','authenticated',false); select set_config('request.jwt.claim.sub','f8300000-0000-4000-8000-000000000001',false);
set local role authenticated;
do $test$
declare t uuid:='f8100000-0000-4000-8000-000000000001'; a uuid:='f8200000-0000-4000-8000-000000000001'; b uuid:='f8200000-0000-4000-8000-000000000002'; item uuid:='f8500000-0000-4000-8000-000000000001'; tr uuid; req uuid:=gen_random_uuid(); rev uuid; row record;
begin
 if current_user<>'authenticated' then raise exception 'Use authenticated SQL role'; end if;
 tr:=public.operational_create_inventory_transfer(t,a,b,item,2,'Test original',gen_random_uuid());
 perform set_config('test.transfer',tr::text,true);
 select * into row from public.operational_list_inventory_transfers_v2(t,b,100,0);
 if row.transfer_id<>tr or row.quantity<>2 or row.unit_cost<>10 or row.total_value<>20 or row.reversed_at is not null then raise exception 'Transfer cost/read model incorrect'; end if;
 rev:=public.operational_reverse_inventory_transfer(t,tr,'Legitimate test reversal',req);
 if public.operational_reverse_inventory_transfer(t,tr,'Legitimate test reversal',req)<>rev then raise exception 'Reversal idempotency failed'; end if;
 begin perform public.operational_reverse_inventory_transfer(t,tr,'Changed request reason',req); raise exception 'Conflicting replay accepted'; exception when unique_violation then null; end;
 begin perform public.operational_reverse_inventory_transfer(t,tr,'Duplicate reversal',gen_random_uuid()); raise exception 'Duplicate reversal accepted'; exception when check_violation then null; end;
 begin perform public.operational_create_inventory_transfer(t,a,'f8200000-0000-4000-8000-000000000003',item,1,'Missing destination grant',gen_random_uuid()); raise exception 'Destination without grant accepted'; exception when insufficient_privilege then null; end;
 begin perform public.operational_reverse_inventory_transfer('f8100000-0000-4000-8000-000000000002',tr,'Other tenant',gen_random_uuid()); raise exception 'Cross tenant reversal accepted'; exception when no_data_found then null; end;
 select * into row from public.operational_list_inventory_transfers_v2(t,a,100,0);
 if row.reversed_at is null then raise exception 'Reversed state absent'; end if;
end;$test$;
reset role;
do $verify$
declare t uuid:='f8100000-0000-4000-8000-000000000001'; a uuid:='f8200000-0000-4000-8000-000000000001'; b uuid:='f8200000-0000-4000-8000-000000000002'; item uuid:='f8500000-0000-4000-8000-000000000001'; actor uuid:='f8300000-0000-4000-8000-000000000001'; tr uuid;
begin
 if not exists(select 1 from public.inventory_balances where tenant_id=t and branch_id=a and quantity=10 and stock_value=100 and average_unit_cost=10) or not exists(select 1 from public.inventory_balances where tenant_id=t and branch_id=b and quantity=10 and stock_value=200 and average_unit_cost=20) then raise exception 'Reversal failed to preserve original costs across mixed-average branches'; end if;
 if (select count(*) from app_private.operational_audit_events where tenant_id=t and event_key='inventory.transfer.reversed' and details->>'transfer_id'=current_setting('test.transfer'))<>1 then raise exception 'Reversal audit is not unique or linked'; end if;
 if (select count(*) from public.inventory_transfer_reversals where tenant_id=t)<>1 or (select count(*) from public.inventory_movements where tenant_id=t and movement_type in ('transfer_reversal_in','transfer_reversal_out'))<>2 then raise exception 'Duplicate ledger/reversal rows'; end if;
 tr:=public.operational_create_inventory_transfer(t,a,b,item,2,'Later consumption guard',gen_random_uuid());
 perform set_config('test.blocked_transfer',tr::text,true);
 insert into public.business_parties(id,tenant_id,party_type,legal_name,request_id,created_by_user_id) values('f8600000-0000-4000-8000-000000000001',t,'customer','Reservation fixture',gen_random_uuid(),actor);
 insert into public.work_orders(id,tenant_id,branch_id,order_number,customer_id,problem_description,request_id,created_by_user_id) values('f8700000-0000-4000-8000-000000000001',t,a,1,'f8600000-0000-4000-8000-000000000001','Reservation guard',gen_random_uuid(),actor);
 insert into public.work_order_part_reservations(tenant_id,work_order_id,item_id,quantity,status,reserved_by_user_id) values(t,'f8700000-0000-4000-8000-000000000001',item,8,'reserved',actor);
end;$verify$;
set local role authenticated;
do $blocked$
begin
 begin perform public.operational_create_inventory_transfer('f8100000-0000-4000-8000-000000000001','f8200000-0000-4000-8000-000000000001','f8200000-0000-4000-8000-000000000002','f8500000-0000-4000-8000-000000000001',1,'Reserved stock',gen_random_uuid()); raise exception 'Transfer consumed reserved stock'; exception when check_violation then null; end;
end;$blocked$;
reset role;
update public.work_orders set branch_id='f8200000-0000-4000-8000-000000000002' where id='f8700000-0000-4000-8000-000000000001';
set local role authenticated;
do $reservation$ begin
 begin perform public.operational_reverse_inventory_transfer('f8100000-0000-4000-8000-000000000001',current_setting('test.blocked_transfer')::uuid,'Destination reserved',gen_random_uuid()); raise exception 'Reserved destination allowed reversal'; exception when object_not_in_prerequisite_state then null; end;
end;$reservation$;
reset role;
update public.work_order_part_reservations set status='released' where work_order_id='f8700000-0000-4000-8000-000000000001';
select * from app_private.apply_inventory_valuation_delta('f8100000-0000-4000-8000-000000000001','f8200000-0000-4000-8000-000000000002','f8500000-0000-4000-8000-000000000001','exit',1,gen_random_uuid(),'f8300000-0000-4000-8000-000000000001','Later consumption',null,null);
set local role authenticated;
do $blocked$ begin
 begin perform public.operational_reverse_inventory_transfer('f8100000-0000-4000-8000-000000000001',current_setting('test.blocked_transfer')::uuid,'Later outbound refusal',gen_random_uuid()); raise exception 'Later consumption allowed reversal'; exception when object_not_in_prerequisite_state then null; end;
end;$blocked$;
reset role;
do $acl$
begin
 if has_function_privilege('anon','public.operational_reverse_inventory_transfer(uuid,uuid,text,uuid)','execute') or has_function_privilege('service_role','public.operational_reverse_inventory_transfer(uuid,uuid,text,uuid)','execute') or has_table_privilege('authenticated','public.inventory_transfer_reversals','select') then raise exception 'Reversal ACL exposed'; end if;
 if (select count(*) from public.inventory_transfer_reversals where tenant_id='f8100000-0000-4000-8000-000000000001')<>1 then raise exception 'Refused reversal changed ledger'; end if;
end;$acl$;
rollback;
