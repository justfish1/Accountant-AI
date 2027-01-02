import type { Metadata } from "next";
import { cookies } from "next/headers";
import LanguageShell from "./language-shell";
import "./globals.css";
export const metadata: Metadata = { title: "ACCOUNTANT AI", description: "منصة المحاسبة الذكية لإدارة أعمالك بثقة" };
export default async function RootLayout({ children }: Readonly<{ children: React.ReactNode }>) {
  const lang = (await cookies()).get("lang")?.value === "en" ? "en" : "ar";
  return <html lang={lang} dir={lang === "en" ? "ltr" : "rtl"}><body><LanguageShell lang={lang}>{children}</LanguageShell></body></html>;
}
