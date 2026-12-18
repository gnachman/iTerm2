// The self-hosted relay's Web Push transport must not be usable to reach the
// relay's own network: every address a name resolves to has to be public.

import { describe, it, expect } from "vitest";
import { isPublicAddress, makePublicLookup, createWebPushFetch } from "../host/webpush.js";

const resolvingTo = (addresses) => (_host, _opts, cb) => cb(null, addresses);

function lookupResult(addresses, options = {}) {
  return new Promise((resolve) => {
    makePublicLookup(resolvingTo(addresses))("push.example", options, (err, address, family) => resolve({ err, address, family }));
  });
}

describe("Web Push address guard", () => {
  it.each([
    ["10.1.2.3", 4], ["127.0.0.1", 4], ["169.254.169.254", 4], ["172.20.0.1", 4], ["192.168.0.10", 4],
    ["100.100.1.1", 4], ["0.0.0.0", 4], ["::1", 6], ["fe80::1", 6], ["fd00::5", 6], ["::ffff:127.0.0.1", 6], ["::ffff:7f00:1", 6],
  ])("treats %s as private", (address, family) => {
    expect(isPublicAddress(address, family)).toBe(false);
  });

  it.each([["93.184.216.34", 4], ["2606:4700::6810:84e5", 6], ["::ffff:93.184.216.34", 6]])("treats %s as public", (address, family) => {
    expect(isPublicAddress(address, family)).toBe(true);
  });

  it("refuses a name with any private address among its answers", async () => {
    const { err } = await lookupResult([{ address: "93.184.216.34", family: 4 }, { address: "10.0.0.1", family: 4 }]);
    expect(err?.code).toBe("EPRIVATE");
  });

  it("passes a public answer through", async () => {
    const { err, address, family } = await lookupResult([{ address: "93.184.216.34", family: 4 }]);
    expect(err).toBeNull();
    expect(address).toBe("93.184.216.34");
    expect(family).toBe(4);
  });

  it("connects with the guarded lookup and doesn't follow redirects", async () => {
    let seen;
    const request = (url, options, onResponse) => {
      seen = { url: url.toString(), options };
      const handlers = {};
      const res = { statusCode: 301, on: (ev, fn) => { handlers[ev] = fn; } };
      return {
        on: () => {},
        end: () => {
          onResponse(res);
          handlers.data?.(Buffer.from("moved"));
          handlers.end?.();
        },
      };
    };
    const lookup = makePublicLookup(resolvingTo([{ address: "93.184.216.34", family: 4 }]));
    const response = await createWebPushFetch({ request, lookup })("https://ntfy.example.org/up", { method: "POST", body: Buffer.from("x") });
    expect(seen.options.lookup).toBe(lookup);
    expect(response.ok).toBe(false);
    expect(response.status).toBe(301);
  });

  it("stops reading a reply that never ends", async () => {
    let destroyed = false;
    const request = (_url, _options, onResponse) => {
      const handlers = {};
      const res = { statusCode: 201, on: (ev, fn) => { handlers[ev] = fn; }, destroy: () => { destroyed = true; } };
      return {
        on: () => {},
        end: () => {
          onResponse(res);
          // Far more than the relay will read; it must give up without an "end".
          for (let i = 0; i < 100 && !destroyed; i++) handlers.data(Buffer.alloc(1024, 120));
        },
      };
    };
    const lookup = makePublicLookup(resolvingTo([{ address: "93.184.216.34", family: 4 }]));
    const response = await createWebPushFetch({ request, lookup })("https://ntfy.example.org/up", { body: Buffer.from("x") });
    expect(destroyed).toBe(true);
    expect(response.status).toBe(201);
    expect((await response.text()).length).toBe(4096);
  });

  it("gives up on a request that never finishes", async () => {
    const request = () => {
      const handlers = {};
      return {
        on: (ev, fn) => { handlers[ev] = fn; },
        destroy: (err) => handlers.error(err),
        end: () => {},
      };
    };
    const lookup = makePublicLookup(resolvingTo([{ address: "93.184.216.34", family: 4 }]));
    await expect(createWebPushFetch({ request, lookup, timeoutMs: 20 })("https://ntfy.example.org/up", { body: Buffer.from("x") }))
      .rejects.toThrow("took too long");
  });
});
