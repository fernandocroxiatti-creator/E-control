-- Fix manual scoped team governance. No catalog approval, availability, membership,
-- role assignment or global/company permission grant is created by this migration.
begin;
do $preflight$
begin
  if current_user<>'postgres'
    or to_regprocedure('public.master_set_company_role_permission_grant(uuid,uuid,text,text,text,text)') is null
    or to_regprocedure('public.assign_company_membership_role(uuid,uuid,text,uuid)') is null then
    raise exception 'Reviewed company governance foundation is required';
  end if;
  if exists(select 1 from public.company_role_permission_grants where permission_key in ('membership.read','membership.invite','membership.manage')) then
    raise exception 'Existing scoped team grants require explicit migration review';
  end if;
  if (select count(*) from public.permission_definitions where permission_key in ('membership.read','membership.invite','membership.manage','membership.role.assign'))<>4 then
    raise exception 'Required team permission definitions are missing';
  end if;
end;
$preflight$;
update public.permission_definitions set grant_scope='company'
where permission_key in ('membership.read','membership.invite','membership.manage');
-- membership.role.assign retains branch scope; never broaden delegation to every branch.
do $$ begin
  if not exists(select 1 from public.permission_definitions where permission_key='membership.role.assign' and grant_scope='branch') then
    raise exception 'Role assignment must remain branch-scoped';
  end if;
end $$;

create or replace function public.master_set_company_role_permission_grant(
  p_tenant_id uuid,
  p_branch_id uuid,
  p_role_key text,
  p_permission_key text,
  p_operation text,
  p_reason text
)
returns text
language plpgsql
volatile
security definer
set search_path = ''
set row_security = off
as $function$
declare
  actor_id uuid;
  role_state text;
  permission_state text;
  permission_scope text;
  changed_count integer;
  normalized_reason text := pg_catalog.btrim(coalesce(p_reason, ''));
begin
  actor_id := app_private.assert_current_master();
  if p_tenant_id is null or p_role_key is null or p_permission_key is null
    or p_operation not in ('grant', 'revoke')
    or pg_catalog.length(normalized_reason) not between 10 and 1000 then
    raise exception 'Company, role, permission, operation and justification between 10 and 1000 characters are required' using errcode = '22023';
  end if;
  if p_permission_key not like 'transaction.%' and p_permission_key not in (
    'membership.read','membership.invite','membership.manage','membership.role.assign'
  ) then
    raise exception 'Only operational and reviewed team permissions may be administered in company scope' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'company-role-permission:' || p_tenant_id::text || ':' || coalesce(p_branch_id::text, 'company') || ':' || p_role_key || ':' || p_permission_key, 0
  ));
  perform 1 from public.companies where id = p_tenant_id and status = 'active' for update;
  if not found then raise exception 'Active company not found' using errcode = 'P0002'; end if;
  select approval_state, grant_scope into permission_state, permission_scope
  from public.permission_definitions where permission_key = p_permission_key for update;
  if not found then raise exception 'Permission not found' using errcode = 'P0002'; end if;
  if (permission_scope = 'company' and p_branch_id is not null)
    or (permission_scope = 'branch' and p_branch_id is null) then
    raise exception 'Permission scope does not match the selected company or branch' using errcode = '22023';
  end if;
  if p_branch_id is not null then
    perform 1 from public.branches where tenant_id = p_tenant_id and id = p_branch_id and status = 'active' for update;
    if not found then raise exception 'Active branch not found for company' using errcode = 'P0002'; end if;
  end if;
  select approval_state into role_state from public.access_role_definitions where role_key = p_role_key for update;
  if not found then raise exception 'Role not found' using errcode = 'P0002'; end if;
  if p_operation = 'grant' then
    if role_state <> 'approved' or permission_state <> 'approved' then
      raise exception 'Approved role and permission are required before granting' using errcode = '55000';
    end if;
    insert into public.company_role_permission_grants(
      tenant_id, branch_id, grant_scope, role_key, permission_key, reason, created_by_user_id
    ) values (
      p_tenant_id, p_branch_id, permission_scope, p_role_key, p_permission_key, normalized_reason, actor_id
    ) on conflict (tenant_id, branch_id, role_key, permission_key) do nothing;
    get diagnostics changed_count = row_count;
  else
    delete from public.company_role_permission_grants
      where tenant_id = p_tenant_id and branch_id is not distinct from p_branch_id
        and role_key = p_role_key and permission_key = p_permission_key;
    get diagnostics changed_count = row_count;
  end if;
  perform app_private.write_provisioning_audit(
    'master_company_role_permission.' || p_operation, p_tenant_id, null, actor_id,
    pg_catalog.jsonb_build_object('branch_id', p_branch_id, 'grant_scope', permission_scope,
      'role_key', p_role_key, 'permission_key', p_permission_key,
      'changed', changed_count = 1, 'reason', normalized_reason)
  );
  return case when changed_count = 1 then p_operation else 'unchanged' end;
end;
$function$;

create or replace function public.assign_company_membership_role(
  p_tenant_id uuid,
  p_membership_id uuid,
  p_role_key text,
  p_branch_id uuid default null
)
returns text
language plpgsql volatile security definer
set search_path = '' set row_security = off
as $function$
declare
  actor_id uuid;
  actor_membership_id uuid;
  target_user_id uuid;
  requested_scope text;
begin
  if coalesce(auth.role(), '') <> 'authenticated' or auth.uid() is null then
    raise exception 'Authenticated session required' using errcode = '42501';
  end if;
  actor_id := auth.uid();
  if p_tenant_id is null or p_membership_id is null or p_role_key is null then
    raise exception 'Tenant, membership and role are required' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'company-authz:' || p_tenant_id::text, 0
  ));
  perform 1 from public.companies as company
  where company.id = p_tenant_id and company.status = 'active' for share;
  if not found then raise exception 'Active company not found' using errcode = 'P0002'; end if;
  select membership.id into actor_membership_id
  from public.company_memberships as membership
  where membership.tenant_id = p_tenant_id and membership.user_id = actor_id
    and membership.status = 'active' for share;
  if not found then raise exception 'Active company membership required' using errcode = '42501'; end if;
  select membership.user_id into target_user_id
  from public.company_memberships as membership
  where membership.tenant_id = p_tenant_id and membership.id = p_membership_id
    and membership.status = 'active' for update;
  if not found then raise exception 'Active target membership not found' using errcode = 'P0002'; end if;
  if target_user_id = actor_id then
    raise exception 'Users cannot change their own role assignment' using errcode = '42501';
  end if;
  select role_definition.scope into requested_scope
  from public.access_role_definitions as role_definition
  where role_definition.role_key = p_role_key and role_definition.approval_state = 'approved'
  for share;
  if not found then raise exception 'Approved role required' using errcode = '55000'; end if;
  if (requested_scope = 'company' and p_branch_id is not null)
    or (requested_scope = 'branch' and p_branch_id is null) then
    raise exception 'Role scope and branch scope do not match' using errcode = '22023';
  end if;
  if p_role_key = 'company_owner' then
    raise exception 'The first company_owner may only be established through the one-time Master invitation flow'
      using errcode = '42501';
  end if;
  if p_branch_id is not null and not exists (
    select 1 from public.branches as branch
    where branch.tenant_id = p_tenant_id and branch.id = p_branch_id and branch.status = 'active'
  ) then raise exception 'Active branch in this company required' using errcode = '23503'; end if;
  if not app_private.has_tenant_permission(p_tenant_id, 'membership.role.assign', p_branch_id) then
    raise exception 'Role assignment permission required in this scope' using errcode = '42501';
  end if;
  if exists (
    select 1
    from (
      select global_grant.permission_key
      from public.role_permission_grants global_grant
      where global_grant.role_key=p_role_key
      union
      select scoped_grant.permission_key
      from public.company_role_permission_grants scoped_grant
      where scoped_grant.tenant_id=p_tenant_id and scoped_grant.role_key=p_role_key
        and (scoped_grant.grant_scope='company' or scoped_grant.branch_id=p_branch_id)
    ) as role_grant
    join public.permission_definitions as permission
      on permission.permission_key = role_grant.permission_key
     and permission.approval_state = 'approved'
    where not app_private.has_tenant_permission(p_tenant_id, role_grant.permission_key, p_branch_id)
  ) then
    raise exception 'Actor cannot delegate permissions they do not effectively hold' using errcode = '42501';
  end if;
  insert into public.membership_role_assignments
    (tenant_id, membership_id, role_key, branch_id, assigned_by_user_id)
  values (p_tenant_id, p_membership_id, p_role_key, p_branch_id, actor_id);
  return 'assigned';
end;
$function$;
alter function public.master_set_company_role_permission_grant(uuid,uuid,text,text,text,text) owner to postgres;
alter function public.assign_company_membership_role(uuid,uuid,text,uuid) owner to postgres;
revoke all on function public.master_set_company_role_permission_grant(uuid,uuid,text,text,text,text) from public,anon,authenticated,service_role;
revoke all on function public.assign_company_membership_role(uuid,uuid,text,uuid) from public,anon,authenticated,service_role;
grant execute on function public.master_set_company_role_permission_grant(uuid,uuid,text,text,text,text) to authenticated;
grant execute on function public.assign_company_membership_role(uuid,uuid,text,uuid) to authenticated;
commit;
