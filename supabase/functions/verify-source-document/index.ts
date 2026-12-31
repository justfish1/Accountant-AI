import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createVerificationHandler } from "./handler.ts";

Deno.serve(createVerificationHandler({
  getEnv: (name: string) => Deno.env.get(name),
}));
