import { legalSnapshot } from "@/lib/legal/server";
import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";
import { legalApproved, legalVersion } from "@/lib/legal/documents";
import { LegalLinks } from "@/app/components/legal-links";
import { AcceptanceForm } from "./acceptance-form";
export const dynamic = "force-dynamic";
export default async function AcceptancePage() {
  const client = await createClient();
  if (!client) return <main className="legal-document"><h1>Registro de aceite</h1><p>Serviço indisponível.</p><LegalLinks /></main>;
  const { data: { user }, error } = await client.auth.getUser();
  if (error || !user) redirect("/login?next=%2Fdocumentos%2Faceite");
  const history = await client.from("legal_terms_acceptances").select("version,content_sha256,accepted_at").order("accepted_at", { ascending: false });
  return <main className="legal-document"><h1>Registro de aceite</h1><LegalLinks />{legalApproved ? <AcceptanceForm version={legalVersion} sha256={legalSnapshot().sha256} /> : <p role="note">Os documentos estão em revisão. O aceite de minutas está desabilitado.</p>}<h2>Meus registros</h2>{history.error ? <p>O histórico não pôde ser consultado. Nenhum aceite foi presumido.</p> : history.data.length ? <ul>{history.data.map(row => <li key={row.version}>Versão {row.version} · {new Date(row.accepted_at).toISOString()} (UTC) · SHA-256: {row.content_sha256}</li>)}</ul> : <p>Nenhum aceite registrado.</p>}</main>;
}
