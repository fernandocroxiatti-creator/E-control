/** Exact allowlist: team administration is never enabled through wildcard permissions. */
export const teamGrantPermissions = [
  { permission_key: "membership.read", label: "Consultar equipe", scope: "company" },
  { permission_key: "membership.invite", label: "Convidar funcionários", scope: "company" },
  { permission_key: "membership.manage", label: "Ativar, suspender ou revogar vínculos", scope: "company" },
  { permission_key: "membership.role.assign", label: "Atribuir papéis na filial", scope: "branch" },
] as const;
export function isScopedGrantPermission(key: string): boolean {
  return /^transaction\.[a-z0-9_.]{1,127}$/.test(key)
    || teamGrantPermissions.some((entry) => entry.permission_key === key);
}
