"use client";
import { useActionState } from "react";
import Link from "next/link";
import { acceptTermsAction } from "@/app/actions/legal";
export function AcceptanceForm({ version, sha256 }: { version: string; sha256: string }) {
  const [state, action, pending] = useActionState(acceptTermsAction, null);
  return <form action={action}><input type="hidden" name="version" value={version} /><input type="hidden" name="sha256" value={sha256} /><label><input type="checkbox" name="accepted" value="yes" required /> Li e aceito os <Link href="/termos-de-uso">Termos de Uso</Link>, versão {version}.</label><p>Este aceite contratual não é consentimento genérico para tratamento de dados pessoais e não libera acesso a empresas ou operações.</p><button type="submit" disabled={pending}>{pending ? "Registrando…" : "Registrar aceite"}</button>{state?.error && <p role="alert">{state.error}</p>}{state?.success && <p role="status">{state.success}</p>}</form>;
}
