"use client";

import { useEffect, useState, type ReactNode } from "react";

export default function LanguageShell({ lang, children }: Readonly<{ lang: "ar" | "en"; children: ReactNode }>) {
  // English is resolved in the browser, so render it after mount to avoid a server/client text mismatch.
  const [mounted, setMounted] = useState(false);
  useEffect(() => setMounted(true), []);

  function toggle() {
    document.cookie = "lang=" + (lang === "ar" ? "en" : "ar") + "; path=/; max-age=31536000; samesite=lax";
    window.location.reload();
  }

  return <>
    {lang === "ar" || mounted ? children : null}
    <button type="button" className="language-toggle" lang={lang === "ar" ? "en" : "ar"} onClick={toggle}>{lang === "ar" ? "English" : "العربية"}</button>
  </>;
}
