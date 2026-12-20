import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createDownloadHandler } from "./handler.ts";

Deno.serve(createDownloadHandler({
  getEnv: (name: string) => Deno.env.get(name),
}));
