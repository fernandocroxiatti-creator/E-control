-- Local fixture only; all test grants and identities roll back.
begin;
insert into auth.users(id,email,email_confirmed_at) values
('fa100000-0000-4000-8000-000000000001','team-master@example.test',now()),
('fa100000-0000-4000-8000-000000000002','team-owner@example.test',now()),
('fa100000-0000-4000-8000-000000000003','team-employee@example.test',now());
insert into app_private.master_admins(user_id,status,authorized_by_user_id,authorization_reason,approval_reference) values
('fa100000-0000-4000-8000-000000000001','active','fa100000-0000-4000-8000-000000000001','Scoped team local fixture','TEAM-LOCAL');
insert into public.companies(id,legal_name,status) values
('fa200000-0000-4000-8000-000000000001','Team fixture A','active'),
('fa200000-0000-4000-8000-000000000002','Team fixture B','active');
insert into public.branches(id,tenant_id,code,name,status) values
('fa300000-0000-4000-8000-000000000001','fa200000-0000-4000-8000-000000000001','T01','Team one','active'),
('fa300000-0000-4000-8000-000000000002','fa200000-0000-4000-8000-000000000001','T02','Team two','active'),
('fa300000-0000-4000-8000-000000000003','fa200000-0000-4000-8000-000000000002','B01','Other company','active');
insert into public.access_role_definitions(role_key,display_name,scope,approval_state) values
('team_fixture_owner','Owner fixture','company','approved'),('team_fixture_operator','Operator fixture','branch','approved');
insert into public.company_memberships(id,tenant_id,user_id,status,branch_access_mode,created_by_user_id) values
('fa400000-0000-4000-8000-000000000001','fa200000-0000-4000-8000-000000000001','fa100000-0000-4000-8000-000000000002','active','all_branches','fa100000-0000-4000-8000-000000000001'),
('fa400000-0000-4000-8000-000000000002','fa200000-0000-4000-8000-000000000002','fa100000-0000-4000-8000-000000000002','active','all_branches','fa100000-0000-4000-8000-000000000001'),
('fa400000-0000-4000-8000-000000000003','fa200000-0000-4000-8000-000000000001','fa100000-0000-4000-8000-000000000003','active','assigned_only','fa100000-0000-4000-8000-000000000001');
insert into public.membership_role_assignments(tenant_id,membership_id,role_key,branch_id,assigned_by_user_id) values
('fa200000-0000-4000-8000-000000000001','fa400000-0000-4000-8000-000000000001','team_fixture_owner',null,'fa100000-0000-4000-8000-000000000001'),
('fa200000-0000-4000-8000-000000000002','fa400000-0000-4000-8000-000000000002','team_fixture_owner',null,'fa100000-0000-4000-8000-000000000001');
insert into public.branch_access(tenant_id,branch_id,membership_id,status,granted_by_user_id) values
('fa200000-0000-4000-8000-000000000001','fa300000-0000-4000-8000-000000000001','fa400000-0000-4000-8000-000000000003','active','fa100000-0000-4000-8000-000000000001');
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claim.sub','fa100000-0000-4000-8000-000000000001',true);
-- Approval is explicit and independent of grant creation.
select public.master_set_access_catalog_approval('permission',permission_key,'approved','Approved only in local test fixture')
from public.permission_definitions where permission_key in ('membership.read','membership.invite','membership.manage','membership.role.assign','transaction.treasury.read','transaction.treasury.movement.manage');
select public.master_set_company_role_permission_grant('fa200000-0000-4000-8000-000000000001',null,'team_fixture_owner',permission_key,'grant','Explicit company-scoped local fixture')
from public.permission_definitions where permission_key in ('membership.read','membership.invite','membership.manage');
select public.master_set_company_role_permission_grant('fa200000-0000-4000-8000-000000000001','fa300000-0000-4000-8000-000000000001','team_fixture_owner','membership.role.assign','grant','Branch-specific role delegation fixture');
select public.master_set_company_role_permission_grant('fa200000-0000-4000-8000-000000000001','fa300000-0000-4000-8000-000000000001','team_fixture_operator','transaction.treasury.read','grant','Target role authority for delegation test');
do $$ begin
  begin perform public.master_set_company_role_permission_grant('fa200000-0000-4000-8000-000000000001','fa300000-0000-4000-8000-000000000001','team_fixture_owner','membership.read','grant','Wrong branch scope must be rejected'); raise exception 'Wrong team scope accepted'; exception when invalid_parameter_value then null; end;
  begin perform public.master_set_company_role_permission_grant('fa200000-0000-4000-8000-000000000001',null,'team_fixture_owner','membership.role.assign','grant','Company-wide delegation must be rejected'); raise exception 'Broad delegation accepted'; exception when invalid_parameter_value then null; end;
  begin perform public.master_set_company_role_permission_grant('fa200000-0000-4000-8000-000000000001',null,'team_fixture_owner','membership.delete','grant','Unknown management permission must fail'); raise exception 'Wildcard team scope accepted'; exception when invalid_parameter_value then null; end;
  if exists(select 1 from public.role_permission_grants where role_key like 'team_fixture_%') then raise exception 'Global grant created'; end if;
end $$;
select set_config('request.jwt.claim.sub','fa100000-0000-4000-8000-000000000002',true);
do $$ begin
  if not app_private.has_tenant_permission('fa200000-0000-4000-8000-000000000001','membership.read',null) then raise exception 'Owner company read missing'; end if;
  if app_private.has_tenant_permission('fa200000-0000-4000-8000-000000000002','membership.read',null) then raise exception 'Company scope leaked'; end if;
  if app_private.has_tenant_permission('fa200000-0000-4000-8000-000000000001','membership.role.assign','fa300000-0000-4000-8000-000000000002') then raise exception 'Branch scope leaked'; end if;
  begin perform public.master_set_company_role_permission_grant('fa200000-0000-4000-8000-000000000001',null,'team_fixture_owner','membership.read','revoke','Non-Master must not change scope'); raise exception 'Non-Master changed grant'; exception when insufficient_privilege then null; end;
  begin perform public.assign_company_membership_role('fa200000-0000-4000-8000-000000000001','fa400000-0000-4000-8000-000000000003','team_fixture_operator','fa300000-0000-4000-8000-000000000001'); raise exception 'Owner delegated scoped authority not held'; exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.sub','fa100000-0000-4000-8000-000000000001',true);
select public.master_set_company_role_permission_grant('fa200000-0000-4000-8000-000000000001','fa300000-0000-4000-8000-000000000001','team_fixture_owner','transaction.treasury.read','grant','Owner now has matching branch authority');
select set_config('request.jwt.claim.sub','fa100000-0000-4000-8000-000000000002',true);
set local role authenticated;
select public.assign_company_membership_role('fa200000-0000-4000-8000-000000000001','fa400000-0000-4000-8000-000000000003','team_fixture_operator','fa300000-0000-4000-8000-000000000001');
select * from public.company_list_memberships('fa200000-0000-4000-8000-000000000001');
reset role;
select set_config('request.jwt.claim.sub','fa100000-0000-4000-8000-000000000003',true);
do $$ begin
  if not app_private.has_tenant_permission('fa200000-0000-4000-8000-000000000001','transaction.treasury.read','fa300000-0000-4000-8000-000000000001') then raise exception 'Scoped employee authority missing'; end if;
  if app_private.has_tenant_permission('fa200000-0000-4000-8000-000000000001','membership.read',null) or app_private.has_tenant_permission('fa200000-0000-4000-8000-000000000001','transaction.treasury.read','fa300000-0000-4000-8000-000000000002') then raise exception 'Employee received unintended team/branch authority'; end if;
end $$;
rollback;
