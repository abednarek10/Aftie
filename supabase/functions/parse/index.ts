// Edge Function: `parse` (ARCHITECTURE §4.3, DECISIONS D5 and D7)
//   POST /functions/v1/parse
//   headers: Authorization: Bearer <user JWT>, x-aftie-intent: share | import
//   body:    {text: string (<= 10,000 chars), source?: "ocr" | "email" | "paste", today?: "YYYY-MM-DD"}
//
//   200 {status: "ok", candidates: [{artist, venue, city, day, start_time, doors_time, confidence,
//                                    matches: [{event: CatalogEventDTO, artist_sim, venue_sim, date_sim}]}],
//        refused: bool, redacted: {<kind>: count}, truncated: bool}
//   200 {status: "unavailable", reason, candidates: []}   -> the app parses on-device instead
//        reason: not_configured | timeout | upstream_error | rate_limited | auth | bad_request | malformed | truncated
//   400 intent_required | text_required | invalid_body     413 text_too_long
//   422 redaction_check_failed (the second pass still found personal data; nothing was sent)
//   429 rate_limited (10/min, with retry_after) | quota_exceeded (50/day, with retry_after)
//
// Privacy (D5): only user-initiated text (the share or import flow says so in x-aftie-intent), redacted
// here before anything leaves (parse_redact.ts), capped at 2,000 characters, never stored and never
// logged. Logs carry only {fn, route, status, ms, outcome}. The quota counter is the only write.
// Candidates are matched against the shared catalog only (no upstream calls from this function: its
// secret allowlist has no upstream keys); unmatched ones can go through events/resolve.

import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { corsHeaders, HttpError, json, logError, logRequest, mapLimit, type RequestLog, type UpstreamLog, userIdFromAuthHeader } from "../_shared/http.ts";
import { leakCheck, redact } from "../_shared/parse_redact.ts";
import { buildRequest, callModel, DEFAULT_PARSE_MODEL, type FetchLike, type ShowCandidate, type TextSource } from "../_shared/parse_model.ts";
import { type Ctx, preflight, resolveTuple, strip } from "../_shared/resolve.ts";

const FN = "parse";
const MAX_INPUT_CHARS = 10_000;
const DAILY_QUOTA = 50;
const MODEL_BUDGET_MS = 8000;
const RESOLVE_BUDGET_MS = 1500;

// ---- secrets: this function may read only these (ARCHITECTURE §4.8) ---------------------------
const ALLOWED_SECRETS = ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY", "ANTHROPIC_API_KEY", "PARSE_MODEL"] as const;
type SecretName = typeof ALLOWED_SECRETS[number];

function secret(name: SecretName): string | null {
  if (!ALLOWED_SECRETS.includes(name)) throw new Error("secret not allowed");
  const v = Deno.env.get(name);
  return v && v.trim() ? v.trim() : null;
}

function required(name: SecretName): string {
  const v = secret(name);
  if (!v) throw new HttpError(500, "server_misconfigured");
  return v;
}

const ISO_DAY = /^\d{4}-\d{2}-\d{2}$/;

function secondsToUtcMidnight(now = new Date()): number {
  const next = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate() + 1);
  return Math.max(1, Math.ceil((next - now.getTime()) / 1000));
}

interface ResolvedCandidate extends ShowCandidate {
  matches: ReturnType<typeof strip>[];
}

async function resolveCandidates(ctx: Ctx, candidates: ShowCandidate[]): Promise<ResolvedCandidate[]> {
  const deadlineAt = Date.now() + RESOLVE_BUDGET_MS;
  return await mapLimit(candidates, 4, async (c) => {
    try {
      // missCached = true and no upstream keys in ctx: the catalog only, never an upstream call
      const r = await resolveTuple(ctx, { artist: c.artist, venue: c.venue, city: c.city, query: null, day: c.day }, deadlineAt, true);
      return { ...c, matches: r.candidates.slice(0, 3).map(strip) };
    } catch (e) {
      logError(FN, "resolve", e);
      return { ...c, matches: [] };
    }
  });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  const started = Date.now();
  const log: RequestLog = { fn: FN, route: "parse", status: 200, ms: 0 };
  const finish = (res: Response): Response => {
    log.status = res.status;
    log.ms = Date.now() - started;
    logRequest(log);
    return res;
  };
  if (req.method !== "POST") return finish(json({ error: "method_not_allowed" }, 405));

  let releaseFor: (() => Promise<void>) | null = null;
  try {
    const userId = userIdFromAuthHeader(req.headers.get("Authorization"), Math.floor(Date.now() / 1000));
    if (!userId) return finish(json({ error: "unauthorized" }, 401));

    // only the share confirm card and the import flow may call this (user-initiated, D5)
    const intent = req.headers.get("x-aftie-intent");
    if (intent !== "share" && intent !== "import") throw new HttpError(400, "intent_required");

    const body = (await req.json().catch(() => null)) as Record<string, unknown> | null;
    if (!body || typeof body !== "object") throw new HttpError(400, "invalid_body");
    if (typeof body.text !== "string" || !body.text.trim()) throw new HttpError(400, "text_required");
    if (body.text.length > MAX_INPUT_CHARS) throw new HttpError(413, "text_too_long");
    const source: TextSource = body.source === "ocr" || body.source === "email" ? body.source : "paste";
    const todayUTC = new Date().toISOString().slice(0, 10);
    // the device's local date resolves "Sat 14 Jun" to the right year; accept it only within a day of ours
    const today = typeof body.today === "string" && ISO_DAY.test(body.today) &&
        Math.abs(Date.parse(body.today) - Date.parse(todayUTC)) <= 86_400_000
      ? body.today
      : todayUTC;

    // No key: tell the app to parse on-device. Checked before anything is spent.
    const apiKey = secret("ANTHROPIC_API_KEY");
    if (!apiKey) {
      log.outcome = "not_configured";
      return finish(json({ status: "unavailable", reason: "not_configured", candidates: [] }));
    }

    const r = redact(body.text);
    if (!r.text) {
      log.outcome = "empty";
      return finish(json({ status: "ok", candidates: [], refused: false, redacted: r.removed, truncated: r.truncated }));
    }
    if (leakCheck(r.text).length) throw new HttpError(422, "redaction_check_failed");

    const admin = createClient(required("SUPABASE_URL"), required("SUPABASE_SERVICE_ROLE_KEY"), { auth: { persistSession: false } });
    const upstream: UpstreamLog[] = [];
    log.upstream = upstream;
    const ctx: Ctx = { admin, userId, today: todayUTC, upstream, log, keys: { setlistfm: null, ticketmaster: null } };

    await preflight(ctx, "parse", []); // 10 per minute
    const { data: allowed, error: qErr } = await admin.rpc("consume_parse_quota", { p_user: userId, p_limit: DAILY_QUOTA });
    if (qErr) throw new HttpError(503, "quota_unavailable");
    if (allowed !== true) throw new HttpError(429, "quota_exceeded", secondsToUtcMidnight());
    releaseFor = async () => {
      await admin.rpc("release_parse_quota", { p_user: userId });
    };

    const model = secret("PARSE_MODEL") ?? DEFAULT_PARSE_MODEL;
    const t0 = Date.now();
    const out = await callModel(
      (url, init) => fetch(url, init) as ReturnType<FetchLike>,
      apiKey,
      buildRequest(model, r.text, today, source),
      { totalMs: MODEL_BUDGET_MS },
    );
    upstream.push({ source: "anthropic", status: out.kind === "unavailable" ? (out.status ?? (out.reason === "timeout" ? "timeout" : "error")) : 200, ms: Date.now() - t0 });

    if (out.kind === "unavailable") {
      // not the user's fault: give the slot back
      await releaseFor().catch((e) => logError(FN, "release_quota", e));
      log.outcome = out.reason;
      return finish(json({ status: "unavailable", reason: out.reason, candidates: [] }));
    }
    if (out.kind === "refused") {
      log.outcome = "refusal";
      return finish(json({ status: "ok", candidates: [], refused: true, redacted: r.removed, truncated: r.truncated }));
    }

    log.outcome = out.stop;
    const candidates = await resolveCandidates(ctx, out.candidates);
    return finish(json({ status: "ok", candidates, refused: false, redacted: r.removed, truncated: r.truncated }));
  } catch (e) {
    logError(FN, "parse", e);
    if (e instanceof HttpError) {
      return finish(json(
        { error: e.message, ...(e.retryAfter ? { retry_after: e.retryAfter } : {}) },
        e.status,
        e.retryAfter ? { "Retry-After": String(e.retryAfter) } : {},
      ));
    }
    if (releaseFor) await releaseFor().catch(() => {});
    return finish(json({ error: "internal" }, 500));
  }
});
