-- Compatibility harness predates this real foundation function. Install its exact predecessor for the correction preflight.
create function public.assign_company_membership_role(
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
    from public.role_permission_grants as role_grant
    join public.permission_definitions as permission
      on permission.permission_key = role_grant.permission_key
     and permission.approval_state = 'approved'
    where role_grant.role_key = p_role_key
      and not app_private.has_tenant_permission(p_tenant_id, role_grant.permission_key, p_branch_id)
  ) then
    raise exception 'Actor cannot delegate permissions they do not effectively hold' using errcode = '42501';
  end if;
  insert into public.membership_role_assignments
    (tenant_id, membership_id, role_key, branch_id, assigned_by_user_id)
  values (p_tenant_id, p_membership_id, p_role_key, p_branch_id, actor_id);
  return 'assigned';
end;
$function$;
insert into public.permission_definitions(permission_key,description) values
('membership.read','Read company team'),('membership.invite','Invite company employees'),('membership.manage','Manage company memberships'),('membership.role.assign','Assign roles in authorized branch') on conflict(permission_key) do nothing;
