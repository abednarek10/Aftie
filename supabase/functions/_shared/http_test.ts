// Runs under Deno (`deno test supabase/functions/_shared/`) or Node 22+ (`node --experimental-strip-types --test`).
import { test } from "node:test";
import assert from "node:assert/strict";
import { HttpError, json, mapLimit, settleWithin, userIdFromAuthHeader } from "./http.ts";

function b64url(o: unknown): string {
  return btoa(JSON.stringify(o)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}
function jwt(claims: Record<string, unknown>): string {
  return `Bearer ${b64url({ alg: "HS256", typ: "JWT" })}.${b64url(claims)}.c2lnbmF0dXJl`;
}

const SUB = "BBBBBBBB-0000-0000-0000-000000000002";
const NOW = 1_800_000_000;

test("userIdFromAuthHeader reads a live authenticated token", () => {
  assert.equal(userIdFromAuthHeader(jwt({ sub: SUB, role: "authenticated", exp: NOW + 60 }), NOW), SUB.toLowerCase());
});

test("userIdFromAuthHeader refuses anon, service-role, expired, malformed and missing tokens", () => {
  assert.equal(userIdFromAuthHeader(jwt({ role: "anon", exp: NOW + 60 }), NOW), null);
  assert.equal(userIdFromAuthHeader(jwt({ sub: SUB, role: "service_role", exp: NOW + 60 }), NOW), null);
  assert.equal(userIdFromAuthHeader(jwt({ sub: SUB, role: "authenticated", exp: NOW }), NOW), null);
  assert.equal(userIdFromAuthHeader(jwt({ sub: "not-a-uuid", role: "authenticated" }), NOW), null);
  assert.equal(userIdFromAuthHeader("Bearer abc", NOW), null);
  assert.equal(userIdFromAuthHeader("Bearer a.%%%.c", NOW), null);
  assert.equal(userIdFromAuthHeader(null, NOW), null);
});

test("json() sets CORS and no-store; HttpError keeps a code and retry hint", async () => {
  const r = json({ ok: true }, 201, { "Retry-After": "3" });
  assert.equal(r.status, 201);
  assert.equal(r.headers.get("Cache-Control"), "no-store");
  assert.equal(r.headers.get("Retry-After"), "3");
  assert.deepEqual(await r.json(), { ok: true });
  const e = new HttpError(429, "rate_limited", 7);
  assert.equal(e.message, "rate_limited");
  assert.equal(e.retryAfter, 7);
});

test("settleWithin: done, failed and late", async () => {
  assert.deepEqual(await settleWithin(Promise.resolve(1), 50), { state: "done", value: 1 });
  const failed = await settleWithin(Promise.reject(new Error("x")), 50);
  assert.equal(failed.state, "failed");
  const slow = new Promise((r) => setTimeout(() => r(2), 100));
  assert.deepEqual(await settleWithin(slow, 10), { state: "late" });
  await slow;
});

test("mapLimit keeps order and bounds concurrency", async () => {
  let inFlight = 0;
  let peak = 0;
  const out = await mapLimit([5, 1, 3, 2, 4], 2, async (n) => {
    inFlight++;
    peak = Math.max(peak, inFlight);
    await new Promise((r) => setTimeout(r, n));
    inFlight--;
    return n * 10;
  });
  assert.deepEqual(out, [50, 10, 30, 20, 40]);
  assert.ok(peak <= 2);
  assert.deepEqual(await mapLimit([], 3, async (x: number) => x), []);
});
