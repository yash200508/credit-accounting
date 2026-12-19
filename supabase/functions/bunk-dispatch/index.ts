import { dispatch } from "../_shared/handlers.ts";
import { worker } from "../_shared/queue.ts";

Deno.serve((req) =>
  dispatch(req, {
    env: (key) => Deno.env.get(key),
    work: worker,
    transport: fetch,
  })
);
