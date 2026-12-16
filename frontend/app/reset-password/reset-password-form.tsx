"use client";

import { useEffect, useState, type FormEvent } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";

export default function ResetPasswordForm() {
  const router = useRouter();
  const [ready, setReady] = useState(false);
  const [validSession, setValidSession] = useState(false);
  const [password, setPassword] = useState("");
  const [confirmation, setConfirmation] = useState("");
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");

  useEffect(() => {
    let active = true;
    async function checkSession() {
      const supabase = createClient();
      const { data, error } = await supabase.auth.getUser();
      if (active) {
        setValidSession(!error && Boolean(data.user));
        setReady(true);
      }
    }
    void checkSession();
    return () => { active = false; };
  }, []);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setMessage("");
    if (password.length < 8) {
      setMessage("كلمة المرور لازم تكون 8 أحرف على الأقل.");
      return;
    }
    if (password !== confirmation) {
      setMessage("كلمتا المرور غير متطابقتين.");
      return;
    }

    setBusy(true);
    try {
      const supabase = createClient();
      const { error } = await supabase.auth.updateUser({ password });
      if (error) throw error;
      setMessage("تم تحديث كلمة المرور بنجاح.");
      router.replace("/dashboard");
      router.refresh();
    } catch (error) {
      setMessage(error instanceof Error ? error.message : "تعذر تحديث كلمة المرور. اطلب رابط استعادة جديد.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <section className="auth-card">
      <div className="brand-mark">A<span>AI</span></div>
      <p className="eyebrow">ACCOUNTANT AI · ACCOUNT SECURITY</p>
      <h1>إعادة تعيين كلمة المرور</h1>
      <p className="muted">اختار كلمة مرور جديدة لحسابك.</p>
      {!ready ? (
        <p className="form-message" role="status">جارٍ التحقق من رابط الاستعادة...</p>
      ) : !validSession ? (
        <>
          <p className="form-message" role="alert">رابط الاستعادة غير صالح أو انتهت صلاحيته. اطلب رابطًا جديدًا من صفحة تسجيل الدخول.</p>
          <Link className="primary-button auth-primary-link" href="/login">العودة لتسجيل الدخول</Link>
        </>
      ) : (
        <form onSubmit={submit} className="form-stack">
          <label>كلمة المرور الجديدة
            <input type="password" autoComplete="new-password" minLength={8} required value={password} onChange={event => setPassword(event.target.value)} placeholder="8 أحرف على الأقل" />
          </label>
          <label>تأكيد كلمة المرور
            <input type="password" autoComplete="new-password" minLength={8} required value={confirmation} onChange={event => setConfirmation(event.target.value)} placeholder="اكتب كلمة المرور مرة أخرى" />
          </label>
          <button className="primary-button" type="submit" disabled={busy}>{busy ? "جارٍ التحديث..." : "حفظ كلمة المرور الجديدة"}</button>
        </form>
      )}
      {message && <p className="form-message" role="status">{message}</p>}
      <p className="security-note"><Link href="/login">العودة إلى تسجيل الدخول</Link></p>
    </section>
  );
}
