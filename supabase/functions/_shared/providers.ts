export type Env = (name: string) => string | undefined;
export type Transport = (url: string, init: RequestInit) => Promise<Response>;
export type Status = "sent" | "failed" | "unknown";

const messages = {
  approval: [
    "Review a fuel request in Bunkwise.",
    "ఇంధన అభ్యర్థనను బంక్‌వైజ్‌లో పరిశీలించండి.",
  ],
  receipt: ["Your fuel receipt is ready.", "మీ ఇంధన బిల్లు సిద్ధంగా ఉంది."],
  repayment: ["A payment has been recorded.", "చెల్లింపు నమోదైంది."],
  reminder: [
    "Please review your overdue payment.",
    "గడువు దాటిన చెల్లింపును పరిశీలించండి.",
  ],
  attendance: ["An attendance record changed.", "హాజరు వివరాలు మారాయి."],
  stock: [
    "Check fuel stock before the next fill.",
    "తదుపరి విక్రయానికి ముందు ఇంధన నిల్వను చూడండి.",
  ],
  summary: ["The daily station summary is ready.", "బంక్ రోజువారీ నివేదిక సిద్ధంగా ఉంది."],
  decision: [
    "A customer responded to a fuel request.",
    "ఇంధన అభ్యర్థనకు కస్టమర్ స్పందించారు.",
  ],
  budget: [
    "The monthly messaging alert level was reached.",
    "ఈ నెల సందేశాల ఖర్చు హెచ్చరిక స్థాయికి చేరింది.",
  ],
} as const;
export type Job = {
  id: string;
  channel: "whatsapp" | "push";
  kind: keyof typeof messages;
  destination: string;
  language: "en" | "te";
  expires: string;
};

export function required(env: Env, k: string) {
  const value = env(k);
  if (!value?.trim()) throw Error("Missing " + k);
  return value;
}

// Only an explicit provider acceptance counts towards the spending estimate.
// Timeouts and ambiguous replies must never cause an automatic replay.
async function sendJSON(
  url: string,
  token: string,
  data: unknown,
  transport: Transport,
  provider: "meta" | "fcm",
): Promise<Status> {
  try {
    const response = await transport(url, {
      method: "POST",
      redirect: "error",
      signal: AbortSignal.timeout(3500),
      headers: {
        "Content-Type": "application/json",
        Authorization: "Bearer " + token,
      },
      body: JSON.stringify(data),
    });
    if (!response.ok) return response.status >= 500 ? "unknown" : "failed";
    const accepted = await response.json();
    const id = provider === "meta"
      ? accepted?.messages?.[0]?.id
      : accepted?.name;
    return typeof id === "string" && id.length > 0 ? "sent" : "unknown";
  } catch {
    return "unknown";
  }
}

export function meta(env: Env, transport: Transport) {
  const version = required(env, "META_GRAPH_VERSION");
  const id = required(env, "META_PHONE_ID");
  const token = required(env, "META_ACCESS_TOKEN");
  if (!/^v\d+\.\d+$/.test(version) || !/^\d+$/.test(id)) {
    throw Error("Invalid Meta configuration");
  }
  const url = "https://graph.facebook.com/" + version + "/" + id + "/messages";
  return (
    phone: string,
    template: string,
    language: string,
    otp?: string,
  ): Promise<Status> => {
    if (!/^\+?[1-9]\d{7,14}$/.test(phone) || !/^[a-z0-9_]+$/.test(template)) {
      return Promise.resolve("failed");
    }
    const param = { type: "text", text: otp };
    const components = otp
      ? [
        { type: "body", parameters: [param] },
        { type: "button", sub_type: "url", index: "0", parameters: [param] },
      ]
      : undefined;
    return sendJSON(
      url,
      token,
      {
        messaging_product: "whatsapp",
        type: "template",
        to: phone.replace(/^\+/, ""),
        template: { name: template, language: { code: language }, components },
      },
      transport,
      "meta",
    );
  };
}

function base64url(data: Uint8Array) {
  return btoa(String.fromCharCode(...data)).replace(/=/g, "").replace(
    /\+/g,
    "-",
  ).replace(/\//g, "_");
}
const encode = new TextEncoder();

// Scope the signed assertion solely to Firebase Messaging. Never accept a URL from a credential file.
export async function firebase(env: Env, transport: Transport) {
  const service = JSON.parse(required(env, "FCM_SERVICE_ACCOUNT_JSON"));
  if (!/^[a-z][a-z0-9-]{4,29}$/.test(service.project_id)) {
    throw Error("Invalid FCM project id");
  }
  const audience = "https://oauth2.googleapis.com/token";
  const iat = Math.floor(Date.now() / 1000);
  const jwt = [{ alg: "RS256", typ: "JWT" }, {
    iss: service.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: audience,
    exp: iat + 3600,
    iat,
  }].map((p) => base64url(encode.encode(JSON.stringify(p)))).join(".");
  const pem = service.private_key.replace(/-----[^-]+-----|\s/g, "");
  const key = await crypto.subtle.importKey(
    "pkcs8",
    Uint8Array.from(atob(pem), (x) => x.charCodeAt(0)),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    encode.encode(jwt),
  );
  const login = await transport(audience, {
    method: "POST",
    redirect: "error",
    signal: AbortSignal.timeout(4500),
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: jwt + "." + base64url(new Uint8Array(signature)),
    }),
  });
  if (!login.ok) throw Error("Firebase authorization unavailable");
  const { access_token } = await login.json();
  if (typeof access_token !== "string" || !access_token) {
    throw Error("Invalid Google OAuth response");
  }
  return (job: Job) => {
    const ttl = Math.max(
      0,
      Math.floor((Date.parse(job.expires) - Date.now()) / 1000),
    );
    if (!ttl || !Object.hasOwn(messages, job.kind)) {
      return Promise.resolve<Status>("failed");
    }
    const body = messages[job.kind][job.language === "te" ? 1 : 0];
    const url = "https://fcm.googleapis.com/v1/projects/" + service.project_id +
      "/messages:send";
    return sendJSON(
      url,
      access_token,
      {
        message: {
          token: job.destination,
          notification: { title: "Bunkwise", body },
          data: { id: job.id },
          android: { ttl: ttl + "s", priority: "high" },
          webpush: { headers: { TTL: String(ttl) } },
          apns: {
            headers: {
              "apns-expiration": String(
                Math.floor(Date.parse(job.expires) / 1000),
              ),
            },
          },
        },
      },
      transport,
      "fcm",
    );
  };
}
