import { Webhook } from "standardwebhooks";
import { dispatch, sms } from "../_shared/handlers.ts";
import { firebase, type Job, type Transport } from "../_shared/providers.ts";

function assert(value: unknown) {
  if (!value) throw Error("Assertion failed");
}
const key = btoa("test-only-dispatch-secret-123456789");
const wh = new Webhook(key);
const cfg: Record<string, string> = {
  NOTIFICATION_DISPATCH_SECRET: key,
  META_GRAPH_VERSION: "v22.0",
  META_PHONE_ID: "000001",
  META_ACCESS_TOKEN: "mock",
  META_AUTH_TEMPLATE: "bunkwise_login",
  SEND_SMS_HOOK_SECRET: "v1,whsec_" + key,
};
const enabled = (k: string) =>
  ["WHATSAPP_ENABLED", "WHATSAPP_AUTH_ENABLED"].includes(k) ? "true" : cfg[k];
const call = () =>
  new Request("https://test.invalid", {
    method: "POST",
    headers: { authorization: "Bearer " + key },
  });
const deny = (): never => {
  throw Error("Unexpected network/DB operation");
};

Deno.test("no sends or DB access without explicit switches and authorization", async () => {
  const deps = { env: (k: string) => cfg[k], work: deny, transport: deny };
  const resp = await dispatch(call(), deps);
  assert(resp.ok && (await resp.json()).active.length === 0);
  assert(
    (await dispatch(
      new Request("https://test.invalid", { method: "POST" }),
      deps,
    )).status === 401,
  );
  assert((await sms(call(), deps)).status === 503);
  assert((await sms(call(), { ...deps, env: enabled })).status === 401);
});

const job: Job = {
  id: "12",
  channel: "whatsapp",
  language: "te",
  kind: "receipt",
  destination: "+15550101101",
  expires: new Date(Date.now() + 500000).toISOString(),
};
Deno.test("an idle push queue avoids OAuth calls", async () => {
  const res = await dispatch(call(), {
    env: (k) => k === "FCM_ENABLED" ? "true" : cfg[k],
    work: (op) => {
      assert(op === "push_ready");
      return Promise.resolve(false);
    },
    transport: deny,
  });
  assert(res.ok);
});
Deno.test("credit template sends once, in Telugu, without financial data", async () => {
  let sent = 0;
  let finished = false;
  const res = await dispatch(call(), {
    env: enabled,
    work: (op, payload) => {
      if (op === "finish") {
        assert(payload.id === job.id && payload.status === "sent");
        finished = true;
        return Promise.resolve({});
      }
      assert(
        op === "claim" && JSON.stringify(payload.channels) === '["whatsapp"]',
      );
      return Promise.resolve(finished ? null : job);
    },
    transport: (url, opt) => {
      assert(url === "https://graph.facebook.com/v22.0/000001/messages");
      const m = JSON.parse(String(opt.body));
      assert(
        m.to === "15550101101" && m.template.name === "bunkwise_receipt" &&
          m.template.language.code === "te" && !m.template.components,
      );
      sent++;
      return Promise.resolve(Response.json({ messages: [{ id: "accepted" }] }));
    },
  });
  assert(finished && sent === 1 && res.ok && (await res.json()).sent === 1);
});

Deno.test("transport uncertainty is not reported as success or retried", async () => {
  let calls = 0;
  let outcome: unknown;
  const res = await dispatch(call(), {
    env: enabled,
    work: (op, p) => {
      if (op === "finish") outcome = p.status;
      return Promise.resolve(outcome ? null : job);
    },
    transport: () => {
      calls++;
      throw Error("timeout");
    },
  });
  assert(
    outcome === "unknown" && calls === 1 && (await res.json()).unknown === 1,
  );
});

const otpBody = JSON.stringify({
  user: { phone: job.destination },
  sms: { otp: "467204" },
});
function signed(content = otpBody, at = new Date()) {
  return new Request("https://test.invalid", {
    method: "POST",
    body: content,
    headers: {
      "webhook-id": "evt_test",
      "webhook-timestamp": String(Math.floor(at.getTime() / 1000)),
      "webhook-signature": wh.sign("evt_test", at, otpBody),
    },
  });
}
Deno.test("wrong signature or old timestamp rejected before invoking worker", async () => {
  const deps = { env: enabled, transport: deny, work: deny };
  assert((await sms(signed(otpBody + " "), deps)).status === 401);
  assert((await sms(signed(otpBody, new Date(0)), deps)).status === 401);
});

Deno.test("signed SMS hook stores neither phone nor OTP, replays acknowledged", async () => {
  let sent = 0;
  let done = false;
  const deps = {
    env: enabled,
    work: (op: string, payload: Record<string, unknown>) => {
      assert(
        payload.event === "evt_test" &&
          !/467204|15550101101/.test(JSON.stringify(payload)),
      );
      if (op === "otp_finish") done = payload.status === "sent";
      return Promise.resolve(done ? "sent" : "claimed");
    },
    transport: (_url: string, opt: RequestInit) => {
      sent++;
      const m = JSON.parse(String(opt.body));
      assert(
        m.template.name === "bunkwise_login" &&
          m.template.components.length === 2,
      );
      for (const c of m.template.components) {
        assert(c.parameters[0].text === "467204");
      }
      return Promise.resolve(Response.json({ messages: [{ id: "ok" }] }));
    },
  };
  assert((await sms(signed(), deps)).ok);
  assert((await sms(signed(), deps)).ok);
  assert(sent === 1 && done);
});

Deno.test("FCM v1 uses a short-lived scoped assertion and a generic localized message", async () => {
  const { privateKey } = await crypto.subtle.generateKey(
    {
      name: "RSASSA-PKCS1-v1_5",
      hash: "SHA-256",
      modulusLength: 2048,
      publicExponent: new Uint8Array([1, 0, 1]),
    },
    true,
    ["sign", "verify"],
  );
  const key = await crypto.subtle.exportKey("pkcs8", privateKey);
  const cfg = JSON.stringify({
    project_id: "demo-bunk",
    client_email: "demo@demo.invalid",
    private_key: btoa(String.fromCharCode(...new Uint8Array(key))),
  });
  let count = 0;
  const transport: Transport = (url, opt) => {
    count++;
    if (count === 1) {
      assert(url === "https://oauth2.googleapis.com/token");
      const jwt = (opt.body as URLSearchParams).get("assertion")!.split(".")[1];
      const claims = JSON.parse(
        atob(jwt.replace(/-/g, "+").replace(/_/g, "/")),
      );
      assert(
        claims.scope === "https://www.googleapis.com/auth/firebase.messaging" &&
          claims.exp - claims.iat === 3600,
      );
      return Promise.resolve(Response.json({ access_token: "mock" }));
    }
    assert(
      url === "https://fcm.googleapis.com/v1/projects/demo-bunk/messages:send",
    );
    const { message } = JSON.parse(String(opt.body));
    assert(
      message.notification.body.includes("బిల్లు") && message.token === "device",
    );
    assert(JSON.stringify(message.data) === '{"id":"12"}');
    return Promise.resolve(
      Response.json({ name: "projects/demo-bunk/messages/1" }),
    );
  };
  const push = await firebase(() => cfg, transport);
  assert(
    await push({ ...job, destination: "device", channel: "push" }) === "sent",
  );
  assert(count === 2);
});
