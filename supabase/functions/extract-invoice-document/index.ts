import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createInvoiceExtractionHandler } from "./handler.ts";

Deno.serve(createInvoiceExtractionHandler({
  getEnv: (name: string) => Deno.env.get(name),
}));
