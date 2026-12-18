//
//  webpush.js
//  iTerm2 Buddy push relay
//
//  Delivery to phones without APNs: the Android app, which uses UnifiedPush.
//  The phone registers a Web Push subscription (RFC 8030) in place of an APNs
//  token: the endpoint its distributor (such as ntfy) gave it, plus the keys
//  that payloads are encrypted to (RFC 8291). The relay encrypts every payload,
//  so the distributor's server, unlike Apple, sees nothing but ciphertext.
//
//  Uses only WebCrypto, so it runs both in workerd and under Node.
//

const RECORD_SIZE = 4096;
const MAX_ENDPOINT_LENGTH = 1024;
const MAX_BODY_SIZE = 4096;

// How long the distributor keeps a push for a phone that's offline.
const TTL_SECONDS = 24 * 60 * 60;

const encoder = new TextEncoder();

export function base64urlDecode(s) {
  if (typeof s !== "string" || !/^[A-Za-z0-9_-]*={0,2}$/.test(s)) return null;
  const b64 = s.replace(/=+$/, "").replace(/-/g, "+").replace(/_/g, "/");
  try {
    const bin = atob(b64 + "=".repeat((4 - (b64.length % 4)) % 4));
    return Uint8Array.from(bin, (c) => c.charCodeAt(0));
  } catch {
    return null;
  }
}

// IPv4 and IPv6 literals that aren't on the public internet. A name is checked
// again where it resolves (host/webpush.js), since DNS can point anywhere.
export function isPrivateAddressLiteral(host) {
  const h = host.replace(/^\[|\]$/g, "").toLowerCase();
  const v4 = h.match(/^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/);
  if (v4) {
    const [a, b] = [Number(v4[1]), Number(v4[2])];
    return a === 0 || a === 10 || a === 127 || a >= 224 ||
      (a === 100 && b >= 64 && b < 128) ||
      (a === 169 && b === 254) ||
      (a === 172 && b >= 16 && b < 32) ||
      (a === 192 && b === 168) ||
      (a === 198 && (b === 18 || b === 19));
  }
  if (h.includes(":")) {
    // Every IPv6 literal is refused: a real distributor is reached by name.
    return true;
  }
  return false;
}

// A registration's Web Push subscription, or null if it isn't a valid one.
// Only https endpoints on public hosts: the relay POSTs to whatever is
// registered here, so it must not be pointable at the relay's own network.
export function parseSubscription(value) {
  if (!value || typeof value !== "object") return null;
  const { endpoint, p256dh, auth } = value;
  if (typeof endpoint !== "string" || endpoint.length > MAX_ENDPOINT_LENGTH) return null;
  let url;
  try {
    url = new URL(endpoint);
  } catch {
    return null;
  }
  if (url.protocol !== "https:" || url.username || url.password || url.hash) return null;
  // "localhost." is localhost: a trailing dot only makes the name absolute.
  const host = url.hostname.toLowerCase().replace(/\.+$/, "");
  if (!host.includes(".") || host === "localhost" || host.endsWith(".localhost") ||
      host.endsWith(".local") || host.endsWith(".internal") || isPrivateAddressLiteral(host)) {
    return null;
  }
  const key = base64urlDecode(p256dh);
  const secret = base64urlDecode(auth);
  if (!key || key.length !== 65 || key[0] !== 0x04 || !secret || secret.length !== 16) return null;
  return { endpoint: url.toString(), p256dh, auth };
}

export function sameSubscription(a, b) {
  if (!a || !b) return !a && !b;
  return a.endpoint === b.endpoint && a.p256dh === b.p256dh && a.auth === b.auth;
}

async function hkdf(salt, ikm, info, length) {
  const key = await crypto.subtle.importKey("raw", ikm, "HKDF", false, ["deriveBits"]);
  const bits = await crypto.subtle.deriveBits({ name: "HKDF", hash: "SHA-256", salt, info }, key, length * 8);
  return new Uint8Array(bits);
}

function concat(...parts) {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let at = 0;
  for (const p of parts) {
    out.set(p, at);
    at += p.length;
  }
  return out;
}

// RFC 8291 message encryption with the aes128gcm content coding (RFC 8188), as
// one record. `keyPair` and `salt` are for tests; real calls get fresh ones.
export async function encrypt(plaintext, subscription, { keyPair, salt } = {}) {
  const uaPublic = base64urlDecode(subscription.p256dh);
  const authSecret = base64urlDecode(subscription.auth);
  const local = keyPair ?? await crypto.subtle.generateKey({ name: "ECDH", namedCurve: "P-256" }, true, ["deriveBits"]);
  const asPublic = new Uint8Array(await crypto.subtle.exportKey("raw", local.publicKey));
  const uaKey = await crypto.subtle.importKey("raw", uaPublic, { name: "ECDH", namedCurve: "P-256" }, false, []);
  const ecdhSecret = new Uint8Array(await crypto.subtle.deriveBits({ name: "ECDH", public: uaKey }, local.privateKey, 256));
  const ikm = await hkdf(authSecret, ecdhSecret, concat(encoder.encode("WebPush: info\0"), uaPublic, asPublic), 32);
  const recordSalt = salt ?? crypto.getRandomValues(new Uint8Array(16));
  const cek = await hkdf(recordSalt, ikm, encoder.encode("Content-Encoding: aes128gcm\0"), 16);
  const nonce = await hkdf(recordSalt, ikm, encoder.encode("Content-Encoding: nonce\0"), 12);
  // The one and last record: the content, then the 0x02 delimiter and no padding.
  const padded = concat(plaintext, Uint8Array.of(2));
  // Push services take a body of at most 4096 bytes: the 86-byte header, the record and its 16-byte tag.
  if (21 + asPublic.length + padded.length + 16 > MAX_BODY_SIZE) throw new Error("payload too large");
  const aes = await crypto.subtle.importKey("raw", cek, "AES-GCM", false, ["encrypt"]);
  const ciphertext = new Uint8Array(await crypto.subtle.encrypt({ name: "AES-GCM", iv: nonce }, aes, padded));
  const header = new Uint8Array(21);
  header.set(recordSalt, 0);
  new DataView(header.buffer).setUint32(16, RECORD_SIZE);
  header[20] = asPublic.length;
  return concat(header, asPublic, ciphertext);
}

// Encrypts `message` (an object, sent as JSON) to the subscription and POSTs
// it. `topic` lets the distributor replace an undelivered push with a newer one
// of the same topic, as apns-collapse-id does. Returns { ok, status, detail }.
export async function deliver(fetchImpl, subscription, message, { topic } = {}) {
  const body = await encrypt(encoder.encode(JSON.stringify(message)), subscription);
  const headers = {
    "content-encoding": "aes128gcm",
    "content-type": "application/octet-stream",
    ttl: String(TTL_SECONDS),
    urgency: "high",
  };
  if (topic) headers.topic = topic;
  // Not following redirects: the endpoint was checked, wherever it redirects wasn't.
  const response = await fetchImpl(subscription.endpoint, { method: "POST", headers, body, redirect: "manual" });
  if (response.status >= 200 && response.status < 300) return { ok: true, status: response.status };
  return { ok: false, status: response.status, detail: (await response.text()).slice(0, 200) };
}
