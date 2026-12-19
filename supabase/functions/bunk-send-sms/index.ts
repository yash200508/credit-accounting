import { sms } from "../_shared/handlers.ts";
import { worker } from "../_shared/queue.ts";

Deno.serve((req) =>
  sms(req, { env: (key) => Deno.env.get(key), work: worker, transport: fetch })
);
