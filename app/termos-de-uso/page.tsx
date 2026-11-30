import { LegalDocument } from "@/app/components/legal-document";
import { legalSnapshot } from "@/lib/legal/server";
export const dynamic = "force-dynamic";
export const metadata = { title: "Termos de Uso | eControll", robots: { index: true, follow: true }, alternates: { canonical: "/termos-de-uso" } };
export default function TermsPage() { return <LegalDocument title="Termos de Uso e condições comerciais" sections={legalSnapshot().terms} />; }
