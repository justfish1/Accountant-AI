"use client";

import { tr } from "@/lib/i18n";
import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export default function AcceptInvitation({ invitationId }: { invitationId: string }) {
  const router = useRouter();
  const [message, setMessage] = useState(tr("جارٍ التحقق من رابط الدعوة والجلسة..."));
  const [error, setError] = useState("");

  useEffect(() => {
    let active = true;
    let completed = false;
    const supabase = createClient();

    async function acceptInvitation() {
      if (completed || !active) return;
      completed = true;
      setError("");
      const { data, error: acceptError } = await supabase.rpc("accept_organization_invitation", {
        p_invitation_id: invitationId,
      });
      if (!active) return;
      if (acceptError) {
        setError(tr("تعذر قبول الدعوة. تأكد أنك سجلت الدخول بالبريد الإلكتروني الذي استلم الدعوة وأنه تم تأكيده، وأن الدعوة لم تنتهِ أو تُلغَ."));
        setMessage("");
        return;
      }
      if (!Array.isArray(data) || data.length !== 1 || typeof data[0]?.organization_id !== "string") {
        setError(tr("لم يتم تأكيد إضافة العضوية. تواصل مع مسؤول المؤسسة."));
        setMessage("");
        return;
      }
      setMessage(tr("تم قبول الدعوة وإضافة المؤسسة إلى حسابك. جارٍ فتح مساحة العمل..."));
      router.replace("/dashboard");
      router.refresh();
    }

    if (!UUID_PATTERN.test(invitationId)) {
      setMessage("");
      setError(tr("رابط الدعوة غير صالح أو لا يحتوي على معرّف صحيح."));
      return () => { active = false; };
    }

    const { data: authListener } = supabase.auth.onAuthStateChange((_event, session) => {
      if (session) queueMicrotask(() => { void acceptInvitation(); });
    });

    void supabase.auth.getSession().then(({ data, error: sessionError }) => {
      if (!active) return;
      if (sessionError) {
        setMessage("");
        setError(tr("تعذر التحقق من جلسة الدخول. افتح رابط الدعوة مرة أخرى بعد تسجيل الدخول."));
      } else if (data.session) {
        void acceptInvitation();
      } else {
        setMessage("");
        setError(tr("لم يتم العثور على جلسة دخول. افتح رابط الدعوة من البريد الإلكتروني بعد تسجيل الدخول بالحساب المدعو."));
      }
    });

    return () => {
      active = false;
      authListener.subscription.unsubscribe();
    };
  }, [invitationId, router]);

  return (
    <main className="auth-shell">
      <section className="auth-card">
        <div className="auth-brand"><span className="brand-icon">A</span><strong>ACCOUNTANT AI</strong></div>
        <h1>{tr("قبول دعوة المؤسسة")}</h1>
        {message && <p role="status">{message}</p>}
        {error && <div className="alert" role="alert">{error}</div>}
        <a className="outline-button" href="/dashboard">{tr("العودة إلى لوحة التحكم")}</a>
      </section>
    </main>
  );
}
