import { LegalDocument } from "@/app/components/legal-document";
import { legalSnapshot } from "@/lib/legal/server";
export const dynamic = "force-dynamic";
export const metadata = { title: "Política de Privacidade | eControll", robots: { index: true, follow: true }, alternates: { canonical: "/politica-de-privacidade" } };
export default function PrivacyPage() { return <LegalDocument title="Política de Privacidade e informações LGPD" sections={legalSnapshot().privacy} />; }
