"use client";
import { tr } from "@/lib/i18n";
import { useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";

export default function LoginForm() {
  const router = useRouter();
  const [mode, setMode] = useState<"signin" | "signup">("signin");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");

  async function requestPasswordReset() {
    setBusy(true);
    setMessage("");
    if (!email.trim()) {
      setMessage(tr("اكتب بريدك الإلكتروني أولاً."));
      setBusy(false);
      return;
    }
    try {
      const supabase = createClient();
      const { error } = await supabase.auth.resetPasswordForEmail(email.trim(), {
        redirectTo: window.location.origin + "/auth/confirm",
      });
      if (error) throw error;
      setMessage(tr("لو البريد مسجل لدينا، هيوصلك رابط آمن لإعادة تعيين كلمة المرور."));
    } catch (error) {
      setMessage(error instanceof Error ? error.message : tr("تعذر إرسال رابط الاستعادة. حاول مرة أخرى."));
    } finally {
      setBusy(false);
    }
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault(); setBusy(true); setMessage("");
    try {
      const supabase = createClient();
      const result = mode === "signin"
        ? await supabase.auth.signInWithPassword({ email, password })
        : await supabase.auth.signUp({ email, password, options: { emailRedirectTo: window.location.origin + "/auth/confirm" } });
      if (result.error) throw result.error;
      if (mode === "signup" && !result.data.session) {
        setMessage(tr("تم إنشاء الحساب. راجع بريدك الإلكتروني لتأكيده، ثم سجّل الدخول."));
      } else { router.replace("/dashboard"); router.refresh(); }
    } catch (error) {
      setMessage(error instanceof Error ? error.message : tr("تعذر إتمام العملية. حاول مرة أخرى."));
    } finally { setBusy(false); }
  }

  return <section className="auth-card">
    <div className="brand-mark">A<span>AI</span></div>
    <p className="eyebrow">ACCOUNTANT AI · FINANCE WORKSPACE</p>
    <h1>{tr("حساباتك أوضح. قراراتك أقوى.")}</h1>
    <p className="muted">{tr("منصة محاسبية ذكية، منظمة وآمنة لإدارة أعمالك.")}</p>
    <div className="auth-tabs">
      <button type="button" className={mode === "signin" ? "active" : ""} onClick={() => { setMode("signin"); setMessage(""); }}>{tr("تسجيل الدخول")}</button>
      <button type="button" className={mode === "signup" ? "active" : ""} onClick={() => { setMode("signup"); setMessage(""); }}>{tr("إنشاء حساب")}</button>
    </div>
    <form onSubmit={submit} className="form-stack">
      <label>{tr("البريد الإلكتروني")}<input type="email" autoComplete="email" required value={email} onChange={e => setEmail(e.target.value)} placeholder="name@company.com" /></label>
      <label>{tr("كلمة المرور")}<input type="password" autoComplete={mode === "signin" ? "current-password" : "new-password"} minLength={8} required value={password} onChange={e => setPassword(e.target.value)} placeholder={tr("8 أحرف على الأقل")} /></label>
      <button className="primary-button" type="submit" disabled={busy}>{busy ? tr("جارٍ التنفيذ...") : mode === "signin" ? tr("دخول إلى حسابك") : tr("إنشاء الحساب")}</button>
    </form>
    {mode === "signin" && <button type="button" className="forgot-password" disabled={busy} onClick={() => void requestPasswordReset()}>{tr("نسيت كلمة المرور؟")}</button>}
    {message && <p className="form-message" role="status">{message}</p>}
    <p className="security-note">{tr("اتصال آمن · لا تشارك كلمة المرور مع أي شخص")}</p>
  </section>;
}
