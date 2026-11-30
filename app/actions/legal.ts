"use server";
import { legalSnapshot } from "@/lib/legal/server";
import { createClient } from "@/lib/supabase/server";
import { legalApproved, legalVersion } from "@/lib/legal/documents";
export type LegalAcceptanceState = { error?: string; success?: string } | null;
export async function acceptTermsAction(_: LegalAcceptanceState, form: FormData): Promise<LegalAcceptanceState> {
  if (!legalApproved) return { error: "Esta minuta ainda não está aprovada para aceite." };
  if (form.get("accepted") !== "yes" || form.get("version") !== legalVersion) return { error: "Leia a versão atual e marque o aceite expressamente." };
  const snapshot = legalSnapshot();
  if (form.get("sha256") !== snapshot.sha256) return { error: "O documento mudou. Atualize a página antes de aceitar." };
  try {
    const client = await createClient();
    if (!client) return { error: "Serviço indisponível. Tente novamente." };
    const { data: { user }, error: authError } = await client.auth.getUser();
    if (authError || !user) return { error: "Entre em sua conta para registrar o aceite." };
    const { error } = await client.rpc("accept_current_terms", { p_version: legalVersion, p_content_sha256: snapshot.sha256 });
    if (error) return { error: "O aceite não foi confirmado. Atualize a página e tente novamente." };
    return { success: "Aceite contratual registrado. Nenhuma permissão operacional foi concedida." };
  } catch { return { error: "Não foi possível confirmar o aceite. Tente novamente." }; }
}
