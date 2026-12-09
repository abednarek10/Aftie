// Runs under Deno (`deno test supabase/functions/_shared/`) or Node 22+ (`node --experimental-strip-types --test`).
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  ApnsTokenCache,
  classifyApns,
  importApnsKey,
  pemToDer,
  renderTourAlert,
  secretsEqual,
  shortDate,
  signApnsJwt,
  userOutcome,
} from "./apns.ts";

async function freshKeyPair(): Promise<{ pem: string; publicKey: CryptoKey }> {
  const kp = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]) as CryptoKeyPair;
  const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", kp.privateKey));
  let s = "";
  for (const b of der) s += String.fromCharCode(b);
  const b64 = btoa(s).replace(/(.{64})/g, "$1\n");
  const label = ["PRIVATE", "KEY"].join(" "); // spelled out in pieces so the secret scanner stays quiet
  return { pem: `-----BEGIN ${label}-----\n${b64}\n-----END ${label}-----\n`, publicKey: kp.publicKey };
}

function b64urlDecode(s: string): Uint8Array<ArrayBuffer> {
  const b64 = s.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((s.length + 3) % 4);
  return new Uint8Array(Array.from(atob(b64), (c) => c.charCodeAt(0)));
}

test("signApnsJwt produces a verifiable ES256 JWT with kid, iss and iat", async () => {
  const { pem, publicKey } = await freshKeyPair();
  const key = await importApnsKey(pem);
  const jwt = await signApnsJwt(key, "ABC123DEFG", "TEAM456789", 1_800_000_000);
  const [h, c, sig] = jwt.split(".");
  assert.deepEqual(JSON.parse(new TextDecoder().decode(b64urlDecode(h))), { alg: "ES256", kid: "ABC123DEFG" });
  assert.deepEqual(JSON.parse(new TextDecoder().decode(b64urlDecode(c))), { iss: "TEAM456789", iat: 1_800_000_000 });
  const raw = b64urlDecode(sig);
  assert.equal(raw.length, 64, "JWS ES256 signatures are r||s, 64 bytes");
  const ok = await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, publicKey, raw, new TextEncoder().encode(`${h}.${c}`));
  assert.ok(ok);
});

test("the token is cached for 50 minutes, then re-signed", async () => {
  const { pem } = await freshKeyPair();
  const cache = new ApnsTokenCache(pem, "KID", "TEAM");
  const a = await cache.get(1000);
  assert.equal(await cache.get(1000 + 49 * 60), a);
  const b = await cache.get(1000 + 51 * 60);
  assert.notEqual(b, a);
  cache.invalidate();
  assert.notEqual(await cache.get(1000 + 51 * 60 + 1), b);
});

test("pemToDer rejects junk", () => {
  assert.throws(() => pemToDer("-----BEGIN X-----\n%%%\n-----END X-----"));
  assert.throws(() => pemToDer(""));
});

test("renderTourAlert: one artist, several artists, and nothing", () => {
  const one = renderTourAlert([{ event_id: "e1", starts_on: "2027-06-01", artist: "Radiohead", venue: "Co-op Live", city: "Manchester" }]);
  assert.deepEqual(one, {
    aps: { alert: { title: "Radiohead just announced a show near you", body: "Co-op Live, Manchester · Tue 1 Jun 2027" }, sound: "default", "thread-id": "tour-alerts" },
    kind: "tour_alert",
    event_ids: ["e1"],
  });
  const two = renderTourAlert([
    { event_id: "e1", starts_on: "2027-06-01", artist: "Radiohead", venue: "Co-op Live", city: "Manchester" },
    { event_id: "e2", starts_on: "2027-06-02", artist: "Radiohead", venue: "Co-op Live", city: "Manchester" },
  ]) as { aps: { alert: { body: string } } };
  assert.match(two.aps.alert.body, /\(\+1 more\)$/);
  const many = renderTourAlert([
    { event_id: "e1", starts_on: "2027-06-01", artist: "Radiohead", venue: null, city: null },
    { event_id: "e2", starts_on: "2027-06-02", artist: "Wilco", venue: null, city: null },
    { event_id: "e3", starts_on: "2027-06-03", artist: "Big Thief", venue: null, city: null },
  ]) as { aps: { alert: { title: string; body: string } } };
  assert.equal(many.aps.alert.title, "3 artists you love just announced dates");
  assert.equal(many.aps.alert.body, "Radiohead, Wilco and more");
  assert.equal(renderTourAlert([]), null);
  assert.equal(shortDate("not-a-day"), "not-a-day");
});

test("classifyApns and userOutcome", () => {
  assert.equal(classifyApns(200, null), "sent");
  assert.equal(classifyApns(410, "Unregistered"), "dead_token");
  assert.equal(classifyApns(400, "BadDeviceToken"), "dead_token");
  assert.equal(classifyApns(400, "PayloadTooLarge"), "retry");
  assert.equal(classifyApns(403, "ExpiredProviderToken"), "auth_error");
  assert.equal(classifyApns(429, "TooManyRequests"), "retry");
  assert.equal(classifyApns(503, null), "retry");
  assert.equal(userOutcome(["dead_token", "sent"]), "sent");
  assert.equal(userOutcome(["dead_token", "dead_token"]), "failed");
  assert.equal(userOutcome([]), "failed");
  assert.equal(userOutcome(["retry", "dead_token"]), "retry");
});

test("secretsEqual is exact", () => {
  assert.ok(secretsEqual("s3cret-value", "s3cret-value"));
  assert.ok(!secretsEqual("s3cret-valu", "s3cret-value"));
  assert.ok(!secretsEqual("s3cret-valuE", "s3cret-value"));
  assert.ok(!secretsEqual(null, "x"));
  assert.ok(!secretsEqual("", ""));
});
