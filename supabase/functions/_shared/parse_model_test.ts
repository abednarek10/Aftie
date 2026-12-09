// Runs under Deno (`deno test supabase/functions/_shared/`) or Node 22+ (`node --experimental-strip-types --test`).
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  ANTHROPIC_URL,
  ANTHROPIC_VERSION,
  buildRequest,
  callModel,
  DEFAULT_PARSE_MODEL,
  type FetchLike,
  readResponse,
  SHOWS_SCHEMA,
  SYSTEM_PROMPT,
  validateCandidates,
} from "./parse_model.ts";

const okBody = (shows: unknown[], stop = "end_turn") => ({
  stop_reason: stop,
  content: [{ type: "thinking", thinking: "" }, { type: "text", text: JSON.stringify({ shows }) }],
});

function fakeFetch(responses: { status: number; body?: unknown; throws?: Error }[]) {
  const calls: { url: string; init: Parameters<FetchLike>[1] }[] = [];
  const fn: FetchLike = (url, init) => {
    calls.push({ url, init });
    const r = responses[Math.min(calls.length - 1, responses.length - 1)];
    if (r.throws) return Promise.reject(r.throws);
    return Promise.resolve({ status: r.status, ok: r.status >= 200 && r.status < 300, json: () => Promise.resolve(r.body), body: null });
  };
  return { fn, calls };
}

test("the request uses structured output, a fixed system prompt and the redacted text only", () => {
  const req = buildRequest(DEFAULT_PARSE_MODEL, "Wilco · Ryman · 2027-03-03", "2026-12-09", "ocr");
  assert.equal(req.model, DEFAULT_PARSE_MODEL);
  assert.equal(req.system, SYSTEM_PROMPT);
  assert.equal(req.output_config.format.type, "json_schema");
  assert.equal(req.output_config.format.schema, SHOWS_SCHEMA);
  assert.equal(req.output_config.effort, "low");
  assert.equal(req.messages.length, 1);
  assert.match(req.messages[0].content[0].text, /Reference date: 2026-12-09/);
  assert.match(req.messages[0].content[0].text, /<text>\nWilco · Ryman · 2027-03-03\n<\/text>/);
  assert.ok(!("temperature" in req) && !("thinking" in req));
});

test("the schema is strict: every field required, no extra properties", () => {
  const item = SHOWS_SCHEMA.properties.shows.items;
  assert.deepEqual([...item.required].sort(), Object.keys(item.properties).sort());
  assert.equal(item.additionalProperties, false);
  assert.equal(SHOWS_SCHEMA.additionalProperties, false);
});

test("validateCandidates keeps well-formed shows and normalises fields", () => {
  const out = validateCandidates({
    shows: [
      { artist: " Radiohead ", venue: "Co-op Live", city: "Manchester", day: "2027-06-01", start_time: "7:45", doors_time: "18:30", confidence: 1.7 },
      { artist: "[name]", venue: null, city: null, day: "2027-06-02", start_time: null, doors_time: null, confidence: 0.4 },
      { artist: "Nobody", venue: null, city: null, day: "2027-02-30", start_time: null, doors_time: null, confidence: 0.4 },
      { artist: "No Day", venue: "X", city: null, day: null, start_time: null, doors_time: null, confidence: 0.9 },
      { artist: "Radiohead", venue: "co-op live", city: "Manchester", day: "2027-06-01", start_time: null, doors_time: null, confidence: 0.2 },
      { artist: null, venue: "Red Rocks", city: "Morrison", day: "2026-08-21", start_time: "25:00", doors_time: "x", confidence: "high" },
    ],
  });
  assert.deepEqual(out, [
    { artist: "Radiohead", venue: "Co-op Live", city: "Manchester", day: "2027-06-01", start_time: "07:45", doors_time: "18:30", confidence: 1 },
    { artist: null, venue: "Red Rocks", city: "Morrison", day: "2026-08-21", start_time: null, doors_time: null, confidence: 0.5 },
  ]);
  assert.deepEqual(validateCandidates(null), []);
  assert.deepEqual(validateCandidates({ shows: "nope" }), []);
  assert.equal(validateCandidates({ shows: Array.from({ length: 30 }, (_, i) => ({ artist: `A${i}`, day: "2027-01-01" })) }).length, 10);
});

test("readResponse: refusal, truncation, malformed and ok", () => {
  assert.deepEqual(readResponse({ stop_reason: "refusal", content: [] }), { kind: "refused" });
  assert.deepEqual(readResponse(okBody([], "max_tokens")), { kind: "unavailable", reason: "truncated" });
  assert.deepEqual(readResponse({ stop_reason: "end_turn", content: [{ type: "text", text: "not json" }] }), { kind: "unavailable", reason: "malformed" });
  assert.deepEqual(readResponse({}), { kind: "unavailable", reason: "malformed" });
  const ok = readResponse(okBody([{ artist: "Wilco", venue: "Ryman", city: "Nashville", day: "2027-03-03", start_time: null, doors_time: null, confidence: 0.9 }]));
  assert.equal(ok.kind, "ok");
  assert.equal(ok.kind === "ok" && ok.candidates[0].artist, "Wilco");
});

test("callModel sends the key in x-api-key with the pinned API version, and nothing else identifying", async () => {
  const { fn, calls } = fakeFetch([{ status: 200, body: okBody([]) }]);
  const req = buildRequest(DEFAULT_PARSE_MODEL, "text", "2026-12-09", "paste");
  const out = await callModel(fn, "test-key", req);
  assert.deepEqual(out, { kind: "ok", candidates: [], stop: "end_turn" });
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, ANTHROPIC_URL);
  assert.deepEqual(Object.keys(calls[0].init.headers).sort(), ["anthropic-version", "content-type", "x-api-key"]);
  assert.equal(calls[0].init.headers["anthropic-version"], ANTHROPIC_VERSION);
  assert.equal(calls[0].init.headers["x-api-key"], "test-key");
  assert.deepEqual(JSON.parse(calls[0].init.body), req);
});

test("callModel retries once on overload, then gives up as unavailable", async () => {
  const a = fakeFetch([{ status: 529 }, { status: 200, body: okBody([]) }]);
  assert.equal((await callModel(a.fn, "k", buildRequest("m", "t", "2026-12-09", "paste"), { retryDelayMs: 0 })).kind, "ok");
  assert.equal(a.calls.length, 2);
  const b = fakeFetch([{ status: 503 }, { status: 529 }]);
  assert.deepEqual(await callModel(b.fn, "k", buildRequest("m", "t", "2026-12-09", "paste"), { retryDelayMs: 0 }),
    { kind: "unavailable", reason: "upstream_error", status: 529 });
  assert.equal(b.calls.length, 2);
});

test("callModel does not retry client errors, and maps network failures", async () => {
  const auth = fakeFetch([{ status: 401 }]);
  assert.deepEqual(await callModel(auth.fn, "k", buildRequest("m", "t", "2026-12-09", "paste")), { kind: "unavailable", reason: "auth", status: 401 });
  assert.equal(auth.calls.length, 1);
  const bad = fakeFetch([{ status: 400 }]);
  assert.equal((await callModel(bad.fn, "k", buildRequest("m", "t", "2026-12-09", "paste"))).kind, "unavailable");
  const to = new Error("t");
  to.name = "TimeoutError";
  assert.deepEqual(await callModel(fakeFetch([{ status: 0, throws: to }]).fn, "k", buildRequest("m", "t", "2026-12-09", "paste")),
    { kind: "unavailable", reason: "timeout" });
  assert.deepEqual(await callModel(fakeFetch([{ status: 0, throws: new TypeError("dns") }]).fn, "k", buildRequest("m", "t", "2026-12-09", "paste")),
    { kind: "unavailable", reason: "upstream_error" });
});

test("callModel respects its overall deadline", async () => {
  let t = 0;
  const { fn, calls } = fakeFetch([{ status: 200, body: okBody([]) }]);
  const out = await callModel(fn, "k", buildRequest("m", "t", "2026-12-09", "paste"), { totalMs: 8000, now: () => (t += 10_000) });
  assert.deepEqual(out, { kind: "unavailable", reason: "timeout" });
  assert.equal(calls.length, 0);
});
