import { LegalLinks } from "@/app/components/legal-links";
import { legalApproved, legalVersion } from "@/lib/legal/documents";
export function LegalDocument({ title, sections }: { title: string; sections: readonly (readonly [string, string])[] }) {
  return <main className="legal-document"><h1>{title}</h1><p>Versão: {legalVersion}</p>{!legalApproved && <p role="note" className="master-notice">MINUTA PARA REVISÃO — não vigente. Identificação do responsável e condições pendentes de aprovação.</p>}{sections.map(([heading, body]) => <section key={heading}><h2>{heading}</h2><p>{body}</p></section>)}<footer><LegalLinks /></footer></main>;
}
