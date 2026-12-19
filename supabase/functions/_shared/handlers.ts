import { Webhook } from "standardwebhooks";
import {
  type Env,
  firebase,
  type Job,
  meta,
  required,
  type Status,
  type Transport,
} from "./providers.ts";
import type { Work } from "./queue.ts";

const error = (status: number) =>
  Response.json({
    error: { http_code: status, message: "Delivery unavailable" },
  }, { status });
type Options = { env: Env; work: Work; transport: Transport };
const templates = ["approval", "receipt", "repayment", "reminder"];

export async function dispatch(
  req: Request,
  { env, work, transport }: Options,
) {
  if (req.method !== "POST") return error(405);
  const key = env("NOTIFICATION_DISPATCH_SECRET");
  if (
    !key || key.length < 32 ||
    req.headers.get("authorization") !== "Bearer " + key
  ) return error(401);
  try {
    if (new URL(req.url).searchParams.get("task") === "daily") {
      await work("daily", {});
      return Response.json({ ok: true });
    }
    const active: Job["channel"][] = [];
    let push: Awaited<ReturnType<typeof firebase>> | undefined;
    let wa: ReturnType<typeof meta> | undefined;
    let broken = false;
    if (env("WHATSAPP_ENABLED") === "true") {
      try {
        wa = meta(env, transport);
        active.push("whatsapp");
      } catch {
        broken = true;
      }
    }
    if (env("FCM_ENABLED") === "true" && await work("push_ready", {})) {
      try {
        push = await firebase(env, transport);
        active.push("push");
      } catch {
        broken = true;
      }
    }
    const totals = { sent: 0, failed: 0, unknown: 0 };
    for (let i = 0; i < 16 && active.length; i++) {
      const job = await work("claim", { channels: active }) as Job | null;
      if (!job) break;
      let status: Status = "failed";
      if (Date.parse(job.expires) > Date.now()) {
        if (job.channel === "whatsapp" && wa && templates.includes(job.kind)) {
          status = await wa(
            job.destination,
            "bunkwise_" + job.kind,
            job.language,
          );
        } else if (job.channel === "push" && push) status = await push(job);
      }
      await work("finish", { id: job.id, status });
      totals[status]++;
    }
    return Response.json({ active, ...totals, configurationError: broken }, {
      status: broken ? 503 : 200,
    });
  } catch {
    return error(503);
  }
}

export async function sms(req: Request, { env, work, transport }: Options) {
  if (req.method !== "POST") return error(405);
  if (env("WHATSAPP_AUTH_ENABLED") !== "true") return error(503);
  const event = req.headers.get("webhook-id");
  if (!event || !/^[A-Za-z0-9_-]{1,200}$/.test(event)) return error(401);
  let payload: { user?: { phone?: string }; sms?: { otp?: string } };
  try {
    const wh = new Webhook(
      required(env, "SEND_SMS_HOOK_SECRET").replace(/^v1,/, ""),
    );
    const input = await req.text();
    if (input.length > 65536) return error(413);
    payload = wh.verify(
      input,
      Object.fromEntries(req.headers),
    ) as typeof payload;
  } catch {
    return error(401);
  }
  const phone = payload?.user?.phone;
  const otp = payload?.sms?.otp;
  if (
    typeof phone !== "string" || !/^\+?[1-9]\d{7,14}$/.test(phone) ||
    typeof otp !== "string" || !/^\d{4,10}$/.test(otp)
  ) return error(400);
  try {
    const wa = meta(env, transport);
    const template = required(env, "META_AUTH_TEMPLATE");
    const claim = await work("otp_claim", { event });
    if (claim === "sent") return Response.json({});
    if (claim !== "claimed") return error(503);
    const status = await wa(
      phone,
      template,
      env("META_AUTH_LANGUAGE") || "en",
      otp,
    );
    await work("otp_finish", { event, status });
    return status === "sent" ? Response.json({}) : error(503);
  } catch {
    return error(503);
  }
}
