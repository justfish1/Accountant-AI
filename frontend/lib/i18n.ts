// Arabic is the source language; English text lives in i18n-en.ts.
// The language is a cookie that the root layout turns into <html lang>. Switching reloads the page.
import { en } from "./i18n-en.ts";

export type Language = "ar" | "en";

export function language(): Language {
  const { document } = globalThis as { document?: { documentElement: { lang: string } } };
  return document?.documentElement.lang === "en" ? "en" : "ar";
}

export function locale(): string {
  return language() === "en" ? "en-GB" : "ar-EG";
}

export function tr(text: string, ...values: unknown[]): string {
  let result = text;
  if (language() === "en") {
    const key = text.trim();
    // Keep the caller's surrounding spaces: JSX fragments rely on them.
    if (en[key] !== undefined) result = text.replace(key, () => en[key]);
  }
  return result.replace(/\{(\d+)\}/g, (match, index) => (Number(index) < values.length ? String(values[Number(index)]) : match));
}
