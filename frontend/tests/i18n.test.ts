import { assert, assertEquals } from "jsr:@std/assert";
import { tr } from "../lib/i18n.ts";
import { en } from "../lib/i18n-en.ts";

async function sources(directory: URL): Promise<URL[]> {
  const files: URL[] = [];
  for await (const entry of Deno.readDir(directory)) {
    const url = new URL(entry.name + (entry.isDirectory ? "/" : ""), directory);
    if (entry.isDirectory) files.push(...await sources(url));
    else if (/\.tsx?$/.test(entry.name)) files.push(url);
  }
  return files;
}

Deno.test("every string passed to tr() has an English translation with the same placeholders", async () => {
  const missing: string[] = [];
  const files = [...await sources(new URL("../app/", import.meta.url)), ...await sources(new URL("../lib/", import.meta.url))];
  let used = 0;
  for (const file of files) {
    for (const match of (await Deno.readTextFile(file)).matchAll(/\btr\(("(?:[^"\\\n]|\\.)*")/g)) {
      const key = (JSON.parse(match[1]) as string).trim();
      used += 1;
      const value = en[key];
      const placeholders = (text: string) => (text.match(/\{\d+\}/g) ?? []).sort().join();
      if (value === undefined || placeholders(value) !== placeholders(key)) missing.push(key);
    }
  }
  assert(used > 500, "the scan did not find the application strings");
  assertEquals(missing, []);
});

Deno.test("tr() keeps Arabic outside the browser and fills placeholders", () => {
  assertEquals(tr("القيد {0} تجاوز 500 سطر.", "A1"), "القيد A1 تجاوز 500 سطر.");
});
