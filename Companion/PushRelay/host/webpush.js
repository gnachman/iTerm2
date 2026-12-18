// The transport for Web Push deliveries on the self-hosted relay, injected as
// env.webpushFetch (see sendWebPush in src/worker.js).
//
// Unlike APNs, the destination is whatever URL a phone registered, so this
// refuses to reach anything but the public internet: the name is resolved here,
// every address it resolves to must be public, and the connection goes to the
// address that was checked (so DNS can't answer differently a moment later).
// Redirects aren't followed and the reply is read only up to a small cap.

import https from "node:https";
import dns from "node:dns";
import net from "node:net";

const DEFAULT_TIMEOUT_MS = 10_000;
const MAX_REPLY_BYTES = 4096;

const blocked = new net.BlockList();
for (const [address, prefix] of [
  ["0.0.0.0", 8], ["10.0.0.0", 8], ["100.64.0.0", 10], ["127.0.0.0", 8], ["169.254.0.0", 16],
  ["172.16.0.0", 12], ["192.0.0.0", 24], ["192.0.2.0", 24], ["192.168.0.0", 16], ["198.18.0.0", 15],
  ["198.51.100.0", 24], ["203.0.113.0", 24], ["224.0.0.0", 4], ["240.0.0.0", 4],
]) {
  blocked.addSubnet(address, prefix, "ipv4");
}
for (const [address, prefix] of [
  // Not ::ffff:0:0/96: BlockList applies an IPv4-mapped rule to every IPv4 address. isPublicAddress unmaps them.
  ["::", 128], ["::1", 128], ["64:ff9b::", 96], ["100::", 64], ["2001:db8::", 32],
  ["fc00::", 7], ["fe80::", 10], ["ff00::", 8],
]) {
  blocked.addSubnet(address, prefix, "ipv6");
}

export function isPublicAddress(address, family) {
  if (family === 6 || family === "IPv6") {
    const lower = address.toLowerCase();
    const mapped = lower.match(/^::ffff:(\d+\.\d+\.\d+\.\d+)$/);
    if (mapped) return !blocked.check(mapped[1], "ipv4");
    // A mapped address written in hex, such as ::ffff:7f00:1, isn't worth decoding: no distributor has one.
    if (lower.startsWith("::ffff:")) return false;
    return !blocked.check(address, "ipv6");
  }
  return !blocked.check(address, "ipv4");
}

// A dns.lookup replacement for https.request that only ever yields public
// addresses, and fails if the name has any that aren't: a name with a private
// address among its public ones is not one to trust.
export function makePublicLookup(resolve = dns.lookup) {
  return (hostname, options, callback) => {
    resolve(hostname, { all: true, verbatim: true }, (err, addresses) => {
      if (err) return callback(err);
      if (!addresses.length || addresses.some((a) => !isPublicAddress(a.address, a.family))) {
        const e = new Error(`refusing ${hostname}: it resolves to a non-public address`);
        e.code = "EPRIVATE";
        return callback(e);
      }
      if (options && options.all) return callback(null, addresses);
      return callback(null, addresses[0].address, addresses[0].family);
    });
  };
}

export function createWebPushFetch({ timeoutMs = DEFAULT_TIMEOUT_MS, lookup = makePublicLookup(), request = https.request } = {}) {
  return (url, init = {}) => new Promise((resolve, reject) => {
    const target = new URL(url);
    if (target.protocol !== "https:") return reject(new Error("Web Push endpoints must be https"));
    let settled = false;
    const finish = (fn, value) => {
      if (settled) return;
      settled = true;
      clearTimeout(deadline);
      fn(value);
    };
    const req = request(target, { method: init.method || "POST", headers: init.headers, lookup, timeout: timeoutMs }, (res) => {
      const chunks = [];
      let size = 0;
      const reply = () => {
        const text = Buffer.concat(chunks).subarray(0, MAX_REPLY_BYTES).toString("utf8");
        finish(resolve, { ok: res.statusCode >= 200 && res.statusCode < 300, status: res.statusCode, text: async () => text });
      };
      res.on("data", (chunk) => {
        chunks.push(chunk);
        size += chunk.length;
        // Enough to report; a server that keeps sending is dropped rather than read forever.
        if (size >= MAX_REPLY_BYTES) {
          reply();
          res.destroy();
        }
      });
      res.on("end", reply);
      res.on("error", (e) => finish(reject, e));
    });
    // The socket timeout only notices silence; this bounds a server that sends slowly but never stops.
    const deadline = setTimeout(() => req.destroy(new Error("Web Push request took too long")), timeoutMs);
    req.on("timeout", () => req.destroy(new Error("Web Push request timed out")));
    req.on("error", (e) => finish(reject, e));
    req.end(init.body);
  });
}
