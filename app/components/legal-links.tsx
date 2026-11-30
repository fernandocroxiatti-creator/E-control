import Link from "next/link";
export function LegalLinks() {
  return <nav aria-label="Documentos legais" className="legal-links"><Link href="/termos-de-uso">Termos de Uso</Link><Link href="/politica-de-privacidade">Política de Privacidade</Link><Link href="/documentos/aceite">Registro de aceite</Link></nav>;
}
