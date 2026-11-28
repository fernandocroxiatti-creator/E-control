/** Never silently replace an explicitly requested company or branch. */
export function selectOperationalContext<T extends { tenantId: string; branchId: string }>(
  contexts: readonly T[],
  search: { empresa?: string; filial?: string },
): T | undefined {
  const { empresa, filial } = search;
  if (empresa !== undefined && (typeof empresa !== "string" || empresa.length === 0)) return undefined;
  if (filial !== undefined && (typeof filial !== "string" || filial.length === 0)) return undefined;
  return contexts.find(context =>
    (empresa === undefined || context.tenantId === empresa)
    && (filial === undefined || context.branchId === filial));
}

export const unauthorizedOperationalContextMessage = "Acesso negado ao contexto solicitado. Selecione uma empresa e filial autorizadas; nenhum contexto foi substituído automaticamente.";
