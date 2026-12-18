// Phones without APNs (Android, through UnifiedPush) register a Web Push
// subscription, and both push endpoints deliver to it encrypted (RFC 8291).
// The decryption here is written from the receiver's side of the RFC, so a
// mistake on the sending side doesn't cancel out.

import { describe, it, expect } from "vitest";
import { fetchMock, post, freshToken, makeSecret, useApnsStub } from "./helpers.js";
import { parseSubscription, encrypt } from "../src/webpush.js";

useApnsStub();

const ENDPOINT_ORIGIN = "https://ntfy.example.org";
const b64url = (bytes) => btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

async function makeSubscriber(path = "/upAbC123?up=1") {
  const keys = await crypto.subtle.generateKey({ name: "ECDH", namedCurve: "P-256" }, true, ["deriveBits"]);
  const publicRaw = new Uint8Array(await crypto.subtle.exportKey("raw", keys.publicKey));
  const auth = crypto.getRandomValues(new Uint8Array(16));
  return { keys, publicRaw, auth, path, subscription: { endpoint: ENDPOINT_ORIGIN + path, p256dh: b64url(publicRaw), auth: b64url(auth) } };
}

async function hkdf(salt, ikm, info, n) {
  const key = await crypto.subtle.importKey("raw", ikm, "HKDF", false, ["deriveBits"]);
  return new Uint8Array(await crypto.subtle.deriveBits({ name: "HKDF", hash: "SHA-256", salt, info }, key, n * 8));
}

// RFC 8291 section 3 and RFC 8188, as the user agent does it.
async function decrypt(body, subscriber) {
  const salt = body.slice(0, 16);
  const rs = new DataView(body.buffer, body.byteOffset).getUint32(16);
  const idlen = body[20];
  const senderPublic = body.slice(21, 21 + idlen);
  const ciphertext = body.slice(21 + idlen);
  expect(rs).toBe(4096);
  const sender = await crypto.subtle.importKey("raw", senderPublic, { name: "ECDH", namedCurve: "P-256" }, false, []);
  const shared = new Uint8Array(await crypto.subtle.deriveBits({ name: "ECDH", public: sender }, subscriber.keys.privateKey, 256));
  const te = new TextEncoder();
  const info = new Uint8Array([...te.encode("WebPush: info\0"), ...subscriber.publicRaw, ...senderPublic]);
  const ikm = await hkdf(subscriber.auth, shared, info, 32);
  const cek = await hkdf(salt, ikm, te.encode("Content-Encoding: aes128gcm\0"), 16);
  const nonce = await hkdf(salt, ikm, te.encode("Content-Encoding: nonce\0"), 12);
  const key = await crypto.subtle.importKey("raw", cek, "AES-GCM", false, ["decrypt"]);
  const padded = new Uint8Array(await crypto.subtle.decrypt({ name: "AES-GCM", iv: nonce }, key, ciphertext));
  let end = padded.length - 1;
  while (end > 0 && padded[end] === 0) end--;
  expect(padded[end]).toBe(2);
  return JSON.parse(new TextDecoder().decode(padded.slice(0, end)));
}

async function registerSubscriber(subscriber) {
  const token = freshToken();
  const { secret, secretHash } = await makeSecret();
  const res = await post("/register", { token, secretHash, webpush: subscriber.subscription });
  expect(res.status).toBe(200);
  return { token, secret };
}

function expectWebPush(subscriber, check, status = 201) {
  fetchMock.get(ENDPOINT_ORIGIN).intercept({
    path: subscriber.path,
    method: "POST",
    headers: { "content-encoding": "aes128gcm", urgency: "high" },
    body: (_text, raw) => {
      check.raw = raw;
      return raw instanceof Uint8Array;
    },
  }).reply(status, status >= 300 ? "gone" : "");
}

describe("Web Push delivery", () => {
  it("wakes the phone with the nonce, encrypted to its key", async () => {
    const subscriber = await makeSubscriber();
    const { token, secret } = await registerSubscriber(subscriber);
    const seen = {};
    expectWebPush(subscriber, seen);
    const res = await post("/push/mutable", { token, secret, collapse: "0".repeat(32), nonce: "q1F3hT+abc/dEF==" });
    expect(res.status).toBe(200);
    expect(await decrypt(seen.raw, subscriber)).toEqual({ kind: "wake", n: "q1F3hT+abc/dEF==" });
  });

  it("delivers a plain alert's title and body", async () => {
    const subscriber = await makeSubscriber();
    const { token, secret } = await registerSubscriber(subscriber);
    const seen = {};
    expectWebPush(subscriber, seen);
    const res = await post("/push", { token, secret, title: "Done", body: "The build finished." });
    expect(res.status).toBe(200);
    expect(await decrypt(seen.raw, subscriber)).toEqual({ kind: "alert", title: "Done", body: "The build finished." });
  });

  it("reports a subscription the distributor dropped", async () => {
    const subscriber = await makeSubscriber();
    const { token, secret } = await registerSubscriber(subscriber);
    expectWebPush(subscriber, {}, 410);
    const res = await post("/push/mutable", { token, secret, collapse: "ab" });
    expect(res.status).toBe(502);
    expect(res.body.error).toMatch(/^WebPush 410/);
  });

  it("still needs the device's secret", async () => {
    const subscriber = await makeSubscriber();
    const { token } = await registerSubscriber(subscriber);
    const { secret: wrong } = await makeSecret();
    const res = await post("/push/mutable", { token, secret: wrong, collapse: "ab" });
    expect(res.status).toBe(403);
  });

  it("decrypts a payload encrypted directly", async () => {
    const subscriber = await makeSubscriber();
    const body = await encrypt(new TextEncoder().encode('{"x":1}'), subscriber.subscription);
    expect(await decrypt(body, subscriber)).toEqual({ x: 1 });
  });

  it("keeps the whole body within the 4096 bytes push services accept", async () => {
    const subscriber = await makeSubscriber();
    const fits = await encrypt(new Uint8Array(3993), subscriber.subscription);
    expect(fits.length).toBe(4096);
    await expect(encrypt(new Uint8Array(3994), subscriber.subscription)).rejects.toThrow("payload too large");
  });
});

describe("Web Push registration", () => {
  const good = { endpoint: "https://ntfy.sh/upAbC?up=1", p256dh: "B" + "A".repeat(86), auth: "A".repeat(22) };

  it("accepts a public https endpoint", () => {
    expect(parseSubscription(good)).not.toBeNull();
  });

  it.each([
    ["http", "http://ntfy.sh/up"],
    ["localhost", "https://localhost/up"],
    ["localhost with a trailing dot", "https://localhost./up"],
    ["a .localhost name with a trailing dot", "https://x.localhost./up"],
    ["a single-label host", "https://ntfy/up"],
    ["a private IPv4 literal", "https://10.0.0.5/up"],
    ["loopback", "https://127.0.0.1/up"],
    ["link-local", "https://169.254.169.254/latest"],
    ["an IPv6 literal", "https://[::1]/up"],
    ["credentials", "https://user:pw@ntfy.sh/up"],
    ["a .internal name", "https://metadata.google.internal/up"],
  ])("refuses %s", (_name, endpoint) => {
    expect(parseSubscription({ ...good, endpoint })).toBeNull();
  });

  it("refuses keys of the wrong size", () => {
    expect(parseSubscription({ ...good, auth: "AAAA" })).toBeNull();
    expect(parseSubscription({ ...good, p256dh: "AAAA" })).toBeNull();
  });

  it("rejects a registration with a bad subscription", async () => {
    const { secretHash } = await makeSecret();
    const res = await post("/register", { token: freshToken(), secretHash, webpush: { ...good, endpoint: "https://10.1.2.3/x" } });
    expect(res.status).toBe(400);
  });
});
