//
//  worker.js
//  iTerm2 Buddy push relay
//
//  Holds the APNs signing key so the open-source app doesn't have to. Two
//  endpoints, both JSON POST:
//
//    /register  {token, secretHash, sandbox}
//      Called by the PHONE when it obtains an APNs device token. The phone
//      mints a random 32-byte secret per device, registers sha256(secret)
//      here, and hands the secret to its paired Mac over the encrypted
//      pairing channel. Re-registering overwrites: only a caller who knows
//      the token can do so, and tokens are unguessable.
//
//    /push/mutable {token, secret, collapse}
//      Called by the MAC for the Notification Service Extension: a content-free
//      mutable-content push with a generic fallback alert, collapsed per chat by
//      the opaque `collapse` id. Same auth + rate limit as /push; no title/body.
//
//    /push      {token, secret, title, body}
//      Called by the MAC. The relay verifies sha256(secret) matches the
//      registration, rate-limits per token, and forwards to APNs. So a push
//      can only be sent to a phone by someone holding that phone's secret,
//      which only travels over the Noise channel to the paired Mac.
//
//  A phone without APNs (the Android app) registers a Web Push subscription
//  instead: /register {token, secretHash, webpush: {endpoint, p256dh, auth}},
//  where token is a random id the phone mints. Both /push endpoints then send
//  it an encrypted Web Push (see webpush.js) rather than an APNs push; the Mac
//  can't tell the difference.
//
//  Secrets (wrangler secret put): APNS_TEAM_ID, APNS_KEY_ID, APNS_P8.
//  Vars: APNS_TOPIC. KV binding: PUSH_KV.
//

import { parseSubscription, sameSubscription, deliver as deliverWebPush } from "./webpush.js";

const PUSHES_PER_MINUTE = 10;
const MAX_BODY_BYTES = 4096;
// Device registrations self-expire after this idle window so abandoned or junk
// entries cannot accumulate in KV. The phone re-registers on every connection to
// the Mac, so an active pairing refreshes this long before it lapses (a dead
// pairing's registration simply ages out). Override with REGISTRATION_TTL_SECONDS.
const DEFAULT_REGISTRATION_TTL_SECONDS = 90 * 24 * 60 * 60; // 90 days
// KV's minimum expirationTtl.
const MIN_KV_TTL_SECONDS = 60;

// APNs provider JWTs may be reused for up to an hour; Apple rejects tokens
// refreshed more often than twice in 20 minutes, so cache per isolate.
let cachedJWT = null;
let cachedJWTIssuedAt = 0;

export default {
  async fetch(request, env) {
    if (request.method !== "POST") {
      return json(405, { error: "POST only" });
    }
    let payload;
    try {
      payload = await readBody(request);
    } catch (e) {
      return json(400, { error: String(e.message || e) });
    }
    const url = new URL(request.url);
    try {
      switch (url.pathname) {
        case "/register":
          return await register(payload, env, request);
        case "/push":
          return await push(payload, env);
        case "/push/mutable":
          return await pushMutable(payload, env);
        default:
          return json(404, { error: "no such endpoint" });
      }
    } catch (e) {
      return json(500, { error: String(e.message || e) });
    }
  },
};

async function readBody(request) {
  const text = await request.text();
  if (text.length > MAX_BODY_BYTES) {
    throw new Error("request too large");
  }
  return JSON.parse(text);
}

function json(status, object) {
  return new Response(JSON.stringify(object), {
    status,
    headers: { "content-type": "application/json" },
  });
}

const isHex = (s, minLen, maxLen) =>
  typeof s === "string" &&
  s.length >= minLen &&
  s.length <= maxLen &&
  /^[0-9a-f]+$/.test(s);

// The push nonce is an opaque base64 ciphertext (sealed under the room secret),
// not hex; the relay only forwards it, so just bound the length and charset.
const isBase64 = (s, minLen, maxLen) =>
  typeof s === "string" &&
  s.length >= minLen &&
  s.length <= maxLen &&
  /^[A-Za-z0-9+/]+={0,2}$/.test(s);

async function register(payload, env, request) {
  const { token, secretHash, sandbox } = payload;
  if (!isHex(token, 32, 256) || !isHex(secretHash, 64, 64)) {
    return json(400, { error: "bad token or secretHash" });
  }
  const webpush = payload.webpush === undefined ? null : parseSubscription(payload.webpush);
  if (payload.webpush !== undefined && !webpush) {
    return json(400, { error: "bad webpush subscription" });
  }
  // Abuse cap: /register writes to KV, so an attacker spraying random tokens
  // could fill KV and burn the free-tier write budget. Rate-limit by client IP
  // (used ONLY as an ephemeral limiter key, never logged or stored, consistent
  // with the no-retention posture). The binding is optional so a deployment that
  // has not configured it still serves registrations.
  if (env.REGISTER_RATE_LIMITER) {
    const ip = request.headers.get("CF-Connecting-IP") || "unknown";
    const { success } = await env.REGISTER_RATE_LIMITER.limit({ key: ip });
    if (!success) {
      return json(429, { error: "rate limited" });
    }
  }
  // Idempotent write: KV writes are the scarce resource (the free plan caps
  // daily puts, and the phone re-registers on EVERY connection — see the header
  // doc), whereas reads are effectively unmetered. So read first and skip the
  // put when nothing that matters changed. Without this a reconnect storm (e.g.
  // a flapping pairing) exhausts the daily write budget, after which a genuine
  // secret rotation can no longer be persisted and every push 403s "bad secret".
  //
  // Two things still force a write:
  //   1. secretHash or sandbox changed — the whole point of /register; a rotated
  //      secret (reinstall / re-pair) MUST reach KV or pushes break.
  //   2. the record is more than halfway to its TTL — re-arm the self-expiry so
  //      a live pairing's registration never lapses, while a dead pairing (which
  //      stops re-registering) still ages out. Halfway means an active device
  //      writes at most once per TTL/2, not once per connection.
  const ttl = registrationTtlSeconds(env);
  const existing = await env.PUSH_KV.get(`device:${token}`, "json");
  const now = Date.now();
  const unchanged = existing &&
    existing.secretHash === secretHash &&
    !!existing.sandbox === !!sandbox &&
    sameSubscription(existing.webpush, webpush);
  const fresh = unchanged &&
    typeof existing.registeredAt === "number" &&
    now - existing.registeredAt < (ttl * 1000) / 2;
  if (fresh) {
    // Nothing to persist; the existing record already authorizes this device
    // and its expiry is not near. `skipped` is advisory (aids debugging); the
    // caller treats any 2xx as success.
    return json(200, { ok: true, skipped: true });
  }
  // Self-expiring write: a registration that is never refreshed (a dead pairing)
  // ages out instead of lingering forever.
  await env.PUSH_KV.put(
    `device:${token}`,
    JSON.stringify({ secretHash, sandbox: !!sandbox, registeredAt: now, ...(webpush && { webpush }) }),
    { expirationTtl: ttl }
  );
  return json(200, { ok: true });
}

function registrationTtlSeconds(env) {
  const v = parseInt(env.REGISTRATION_TTL_SECONDS, 10);
  return Number.isFinite(v) && v >= MIN_KV_TTL_SECONDS
    ? v
    : DEFAULT_REGISTRATION_TTL_SECONDS;
}

// Legacy plaintext push (the notify tool): a visible alert carrying title/body.
async function push(payload, env) {
  const { token, secret, title, body } = payload;
  if (!isHex(token, 32, 256) || !isHex(secret, 64, 64)) {
    return json(400, { error: "bad token or secret" });
  }
  if (typeof title !== "string" || typeof body !== "string") {
    return json(400, { error: "title and body are required strings" });
  }
  const auth = await authorizeDevice(token, secret, env);
  if (auth.error) return auth.error;
  if (await overPushRateLimit(token, env)) return json(429, { error: "rate limited" });
  if (auth.record.webpush) {
    return sendWebPush(env, auth.record.webpush, { kind: "alert", title, body });
  }
  return deliverToAPNs(env, token, auth.record, {
    aps: { alert: { title, body }, sound: "default" },
  });
}

// Content-free "mutable" push for the Notification Service Extension. The aps
// payload carries NO real content: just mutable-content + a generic fallback
// alert, collapsed per chat by an opaque collapse id (HMAC(roomSecret, chatID),
// computed on the device - the relay never sees the chatID). The NSE wakes,
// fetches the real content over Noise, and rewrites the notification; if it
// can't, the fallback shows. Sound is omitted (the NSE adds it on delivery, so
// the silent push doesn't double-buzz). Auth and rate limit are shared with
// /push; the legacy /push payload is untouched.
async function pushMutable(payload, env) {
  const { token, secret, collapse, nonce } = payload;
  if (!isHex(token, 32, 256) || !isHex(secret, 64, 64)) {
    return json(400, { error: "bad token or secret" });
  }
  if (!isHex(collapse, 1, 64)) {
    return json(400, { error: "bad collapse id" });
  }
  // Optional one-time nonce: a base64 ciphertext (sealed under the room secret)
  // the NSE decrypts and echoes back over the relay so the mac can recognize its
  // own solicited fetch and skip the presence warning. Opaque to the relay; just
  // validated as bounded base64 and forwarded in the payload.
  if (nonce !== undefined && !isBase64(nonce, 1, 256)) {
    return json(400, { error: "bad nonce" });
  }
  const auth = await authorizeDevice(token, secret, env);
  if (auth.error) return auth.error;
  if (await overPushRateLimit(token, env)) return json(429, { error: "rate limited" });
  if (auth.record.webpush) {
    // No fallback alert: the phone shows nothing until it has the content.
    return sendWebPush(env, auth.record.webpush, { kind: "wake", ...(nonce !== undefined && { n: nonce }) }, collapse);
  }
  const apsBody = {
    aps: {
      "mutable-content": 1,
      alert: { title: "iTerm2 Buddy", body: "Your agent has an update." },
    },
  };
  // Custom top-level key the NSE reads from the delivered notification's
  // userInfo. Outside `aps` per APNs convention.
  if (nonce !== undefined) {
    apsBody.n = nonce;
  }
  return deliverToAPNs(env, token, auth.record, apsBody, { "apns-collapse-id": collapse });
}

// Look up + authenticate a device. Returns { record } or { error: Response }.
async function authorizeDevice(token, secret, env) {
  const record = await env.PUSH_KV.get(`device:${token}`, "json");
  if (!record) {
    return { error: json(403, { error: "unknown device token" }) };
  }
  if ((await sha256Hex(secret)) !== record.secretHash) {
    return { error: json(403, { error: "bad secret" }) };
  }
  return { record };
}

// Per-token soft rate limit (KV is eventually consistent, but it stops runaway
// loops cold). Returns true when over the limit.
async function overPushRateLimit(token, env) {
  const bucket = `rl:${token}:${Math.floor(Date.now() / 60000)}`;
  const count = parseInt((await env.PUSH_KV.get(bucket)) || "0", 10);
  if (count >= PUSHES_PER_MINUTE) {
    return true;
  }
  await env.PUSH_KV.put(bucket, String(count + 1), { expirationTtl: 120 });
  return false;
}

// POST an aps payload to APNs for a device. extraHeaders adds per-call headers
// such as apns-collapse-id. Returns a Response to relay back to the caller.
async function deliverToAPNs(env, token, record, apsBody, extraHeaders = {}) {
  const host = record.sandbox
    ? "api.sandbox.push.apple.com"
    : "api.push.apple.com";
  // APNs requires HTTP/2. On Cloudflare the global `fetch` speaks it natively,
  // so env.fetchImpl is undefined and this is a plain fetch. Under Node, whose
  // global fetch is HTTP/1.1 (which APNs refuses), the self-hosted host injects
  // env.fetchImpl — an HTTP/2 client with the same (url, init) -> Response shape
  // (see ../host/apns.js). The rest of the worker is transport-agnostic.
  const doFetch = env.fetchImpl || fetch;
  const response = await doFetch(`https://${host}/3/device/${token}`, {
    method: "POST",
    headers: {
      authorization: `bearer ${await providerJWT(env)}`,
      "apns-topic": env.APNS_TOPIC,
      "apns-push-type": "alert",
      "apns-priority": "10",
      ...extraHeaders,
    },
    body: JSON.stringify(apsBody),
  });
  if (response.ok) {
    return json(200, { ok: true });
  }
  const detail = await response.text();
  return json(502, { error: `APNs ${response.status}: ${detail}` });
}

// Web Push for a phone registered with a subscription. The distributor's
// status rides in the error the way APNs's does, so the Mac's logs say which.
async function sendWebPush(env, subscription, message, collapse) {
  // Under Node the host injects a fetch that refuses private addresses (host/webpush.js).
  const doFetch = env.webpushFetch || fetch;
  // A Topic is at most 32 base64url characters; longer collapse ids don't collapse.
  const topic = collapse && collapse.length <= 32 ? collapse : undefined;
  const result = await deliverWebPush(doFetch, subscription, message, { topic });
  if (result.ok) return json(200, { ok: true });
  return json(502, { error: `WebPush ${result.status}: ${result.detail}` });
}

async function sha256Hex(hexString) {
  const bytes = Uint8Array.from(
    hexString.match(/../g).map((b) => parseInt(b, 16))
  );
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(digest)]
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

// ES256-signed APNs provider token, cached for 45 minutes.
async function providerJWT(env) {
  const now = Math.floor(Date.now() / 1000);
  if (cachedJWT && now - cachedJWTIssuedAt < 45 * 60) {
    return cachedJWT;
  }
  const key = await importP8(env.APNS_P8);
  const header = b64url(JSON.stringify({ alg: "ES256", kid: env.APNS_KEY_ID }));
  const claims = b64url(JSON.stringify({ iss: env.APNS_TEAM_ID, iat: now }));
  const signingInput = `${header}.${claims}`;
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    new TextEncoder().encode(signingInput)
  );
  cachedJWT = `${signingInput}.${b64url(signature)}`;
  cachedJWTIssuedAt = now;
  return cachedJWT;
}

async function importP8(pem) {
  const base64 = pem
    .replace(/-----BEGIN PRIVATE KEY-----/, "")
    .replace(/-----END PRIVATE KEY-----/, "")
    .replace(/\s/g, "");
  const der = Uint8Array.from(atob(base64), (c) => c.charCodeAt(0));
  return crypto.subtle.importKey(
    "pkcs8",
    der,
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"]
  );
}

function b64url(input) {
  const bytes =
    typeof input === "string"
      ? new TextEncoder().encode(input)
      : new Uint8Array(input);
  let binary = "";
  for (const b of bytes) {
    binary += String.fromCharCode(b);
  }
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}
