import "server-only";
import { createHash } from "node:crypto";
import { resolveLegalSections, termsSections, privacySections, type LegalProfile } from "@/lib/legal/documents";
// Deployment configuration is server-only. Never commit the operator's personal data.
export function legalSnapshot() {
  let profile: LegalProfile = {};
  try {
    const configured: unknown = JSON.parse(process.env.ECONTROLL_LEGAL_OPERATOR_JSON ?? "{}");
    if (configured && typeof configured === "object" && !Array.isArray(configured)) {
      for (const key of ["name", "taxId", "address", "postalCode", "support", "privacy"] as const) {
        const value = (configured as Record<string, unknown>)[key];
        if (typeof value === "string" && value.length <= 500) profile[key] = value;
      }
    }
  } catch { profile = {}; }
  const terms = resolveLegalSections(termsSections, profile);
  const privacy = resolveLegalSections(privacySections, profile);
  const content = terms.map(([title, body]) => `${title}\n${body}`).join("\n\n");
  const sha256 = createHash("sha256").update(content).digest("hex");
  const privacyContent = privacy.map(([title, body]) => `${title}\n${body}`).join("\n\n");
  const privacySha256 = createHash("sha256").update(privacyContent).digest("hex");
  if (sha256 !== "a4723adac28668348933a5e0d3305831a88018b7dff68f565e0817dbe054f930" || privacySha256 !== "f0e43a18cf849d79a7b01b0f56b909351472c6a469dc0555a279044995bd765e") {
    throw new Error("Approved legal publication configuration is unavailable");
  }
  return { terms, privacy, content, sha256 };
}
