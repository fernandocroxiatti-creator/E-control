import { LegalLinks } from "@/app/components/legal-links";
import Link from "next/link";
import Image from "next/image";
import { signInAction } from "@/app/actions/auth";
import { AuthForm } from "@/app/components/auth-form";
import { safeInternalPath } from "@/lib/supabase/env";
import { createClient } from "@/lib/supabase/server";
import { redirect } from "next/navigation";

export default async function LoginPage({ searchParams }: { searchParams: Promise<{ next?: string; auth?: string }> }) {
  const { next, auth } = await searchParams;
  const authFailure = ["callback-error", "invite-invalid", "recovery-invalid"].includes(auth ?? "");
  const supabase = await createClient();
  // Keep an Auth error visible even when this browser holds an unrelated
  // session. Otherwise a failed recovery link looks like a successful switch
  // to the previous user's dashboard.
  if (supabase && !authFailure) {
    const { data: { user } } = await supabase.auth.getUser();
    if (user) redirect(safeInternalPath(next));
  }
  return (
    <main className="auth-shell">
      <section className="auth-card" aria-labelledby="login-title">
        <Brand />
        <p className="eyebrow">Gestão integrada</p>
        <h1 id="login-title">Acesse sua conta</h1>
        <p className="auth-description">Entre no eControll para continuar.</p>
        {authFailure && <p className="form-message error" role="alert">O link de acesso expirou, já foi utilizado ou não é válido. Solicite um novo convite ou link de recuperação.</p>}
        <AuthForm action={signInAction} mode="login" next={safeInternalPath(next)} />
        <div className="auth-links"><Link href="/forgot-password">Esqueci minha senha</Link></div>
        <p className="auth-note">O acesso é disponibilizado pela administração do sistema.</p>
      </section>
      <footer className="page-footer">eControll · Ambiente de acesso<LegalLinks /></footer>
    </main>
  );
}

function Brand() { return <div className="brand-lockup"><Image className="brand-mark brand-mark-image" src="/econtroll-logo.png" width={64} height={64} alt="" aria-hidden="true" /><span>eControll</span></div>; }
