// Edge Function: `jobs` (ARCHITECTURE §4.5–4.7). Scheduled work, called by pg_cron through pg_net
// (supabase/migrations/20261210000001_wave_b_cron.sql), or by an operator by hand.
//
//   POST /functions/v1/jobs/<job>     header x-aftie-cron: <CRON_SECRET>     body: {} (ignored)
//
//   catalog-evict  -> {job, events_deleted, events_minimised, artists_deleted, venues_deleted}
//                     evict_licensed_catalog() + prune_events_cache()
//   housekeeping   -> {job, ok: true}                 prune_stage2() (outbox, quota, tokens, tombstones, ...)
//   tour-refresh   -> {job, artists, upstream_calls, events, alerts_queued, stopped?, push: {...}} | {job, skipped}
//                     followed artists due for a check, within the Ticketmaster budget; then
//                     enqueue_tour_alerts and an inline push-send
//   push-send      -> {job, users, sent, failed, retry, tokens_deleted} | {job, skipped: "apns_not_configured"}
//
//   401 {error: "unauthorized"} without the right header; 503 {error: "cron_not_configured"} without
//   CRON_SECRET; 404 for an unknown job.
//
// verify_jwt = false (config.toml): there is no user. The shared secret is the only way in, compared in
// constant time. Every job is idempotent and safe to re-run. Logs carry {fn, route, status, ms, counts}
// only: no user ids, tokens, artist names or upstream bodies.

import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2.45.4";
import { corsHeaders, HttpError, json, logError, logRequest, type RequestLog, type UpstreamLog } from "../_shared/http.ts";
import { mapSearchResponse, searchURL as tmSearchURL, TM_BASE, type TMSearchResponse } from "../_shared/ticketmaster.ts";
import { type Ctx, ingestTicketmaster, takeBudget, tmGet, UpstreamUnavailable } from "../_shared/resolve.ts";
import {
  APNS_HOST,
  type ApnsEnvironment,
  ApnsTokenCache,
  type ApnsVerdict,
  classifyApns,
  DEFAULT_APNS_TOPIC,
  renderTourAlert,
  secretsEqual,
  type TourAlertItem,
  userOutcome,
} from "../_shared/apns.ts";

const FN = "jobs";
const TOUR_BATCH = 60; // per run; hourly runs stay under the 1,500/day tour-refresh allocation
const TOUR_DAILY = 1500;
const TM_PACE_MS = 500; // 2 requests per second (ARCHITECTURE §4.6)
const JOB_BUDGET_MS = 100_000; // stay well inside the Edge Function wall-clock limit
const PUSH_BATCH = 100;
const APNS_TIMEOUT_MS = 5000;

// ---- secrets: this function may read only these (ARCHITECTURE §4.8) ---------------------------
const ALLOWED_SECRETS = [
  "SUPABASE_URL",
  "SUPABASE_SERVICE_ROLE_KEY",
  "CRON_SECRET",
  "TICKETMASTER_API_KEY",
  "TOUR_REFRESH_ENABLED",
  "APNS_KEY",
  "APNS_KEY_ID",
  "APNS_TEAM_ID",
  "APNS_TOPIC",
] as const;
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

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

async function rpc<T>(admin: SupabaseClient, fn: string, args: Record<string, unknown> = {}): Promise<T> {
  const { data, error } = await admin.rpc(fn, args);
  if (error) throw new HttpError(500, `${fn}_failed`);
  return data as T;
}

// ---- catalog-evict / housekeeping ---------------------------------------------------------------
async function catalogEvict(admin: SupabaseClient) {
  const rows = await rpc<Record<string, number>[]>(admin, "evict_licensed_catalog");
  await rpc(admin, "prune_events_cache");
  const r = rows?.[0] ?? {};
  return {
    events_deleted: r.events_deleted ?? 0,
    events_minimised: r.events_minimised ?? 0,
    artists_deleted: r.artists_deleted ?? 0,
    venues_deleted: r.venues_deleted ?? 0,
  };
}

async function housekeeping(admin: SupabaseClient) {
  await rpc(admin, "prune_stage2");
  return { ok: true };
}

// ---- tour-refresh -------------------------------------------------------------------------------
async function tourRefresh(ctx: Ctx, apns: ApnsConfig | null, startedAt: number) {
  if (secret("TOUR_REFRESH_ENABLED") !== "true") return { skipped: "disabled" };
  if (!ctx.keys.ticketmaster) return { skipped: "ticketmaster_not_configured" };

  const batch = await rpc<{ artist_id: string; ticketmaster_id: string }[]>(ctx.admin, "tour_refresh_batch", {
    p_limit: TOUR_BATCH,
    p_daily: TOUR_DAILY,
  });
  const today = ctx.today;
  const checked: string[] = [];
  const eventIds = new Set<string>();
  let calls = 0;
  let stopped: string | undefined;
  for (const a of batch ?? []) {
    if (Date.now() - startedAt > JOB_BUDGET_MS * 0.6) {
      stopped = "time_budget";
      break;
    }
    if (!(await takeBudget(ctx, "ticketmaster"))) {
      stopped = "upstream_budget";
      break;
    }
    if (calls > 0) await sleep(TM_PACE_MS);
    calls++;
    try {
      const url = tmSearchURL(TM_BASE, { attractionId: a.ticketmaster_id, fromDay: today, size: 100 });
      const res = await tmGet<TMSearchResponse>(ctx, url);
      const events = await ingestTicketmaster(ctx, mapSearchResponse(res));
      for (const e of events) if (e.starts_on >= today) eventIds.add(e.event_id);
      checked.push(a.artist_id);
    } catch (e) {
      if (!(e instanceof UpstreamUnavailable)) throw e;
      // not stamped: the artist stays due and is retried next run
      if (e.message === "upstream_rate_limited") {
        stopped = "upstream_rate_limited";
        break;
      }
    }
  }
  if (checked.length) await rpc(ctx.admin, "mark_tour_checked", { p_artist_ids: checked });
  // enqueue_tour_alerts is idempotent per (user, kind, event): a show already alerted is never re-queued
  const queued = eventIds.size ? await rpc<number>(ctx.admin, "enqueue_tour_alerts", { p_event_ids: [...eventIds] }) : 0;
  const push = await pushSend(ctx.admin, apns, ctx.upstream, startedAt);
  return { artists: checked.length, upstream_calls: calls, events: eventIds.size, alerts_queued: queued, ...(stopped ? { stopped } : {}), push };
}

// ---- push-send ----------------------------------------------------------------------------------
interface ApnsConfig {
  tokens: ApnsTokenCache;
  topic: string;
}

let apnsCache: { sig: string; cfg: ApnsConfig } | null = null;

function apnsConfig(): ApnsConfig | null {
  const key = secret("APNS_KEY");
  const keyId = secret("APNS_KEY_ID");
  const teamId = secret("APNS_TEAM_ID");
  if (!key || !keyId || !teamId) return null;
  const sig = `${keyId}|${teamId}|${key.length}`;
  if (!apnsCache || apnsCache.sig !== sig) {
    apnsCache = { sig, cfg: { tokens: new ApnsTokenCache(key, keyId, teamId), topic: secret("APNS_TOPIC") ?? DEFAULT_APNS_TOPIC } };
  }
  return apnsCache.cfg;
}

interface Claim {
  user_id: string;
  outbox_ids: string[];
  tokens: { token: string; environment: ApnsEnvironment }[];
  items: TourAlertItem[];
}

async function sendOne(cfg: ApnsConfig, token: string, env: ApnsEnvironment, payload: string, upstream: UpstreamLog[]): Promise<ApnsVerdict> {
  const started = Date.now();
  let res: Response;
  try {
    res = await fetch(`${APNS_HOST[env] ?? APNS_HOST.production}/3/device/${token}`, {
      method: "POST",
      headers: {
        "authorization": `bearer ${await cfg.tokens.get(Math.floor(Date.now() / 1000))}`,
        "apns-topic": cfg.topic,
        "apns-push-type": "alert",
        "apns-priority": "5",
        "apns-expiration": String(Math.floor(Date.now() / 1000) + 24 * 3600),
        "content-type": "application/json",
      },
      body: payload,
      signal: AbortSignal.timeout(APNS_TIMEOUT_MS),
    });
  } catch {
    upstream.push({ source: "apns", status: "error", ms: Date.now() - started });
    return "retry";
  }
  upstream.push({ source: "apns", status: res.status, ms: Date.now() - started });
  let reason: string | null = null;
  if (res.status !== 200) {
    // APNs error bodies are a small {reason}; read only that field, never log it
    reason = await res.json().then((b) => (typeof b?.reason === "string" ? b.reason : null)).catch(() => null);
  } else {
    await res.body?.cancel();
  }
  return classifyApns(res.status, reason);
}

async function pushSend(admin: SupabaseClient, cfg: ApnsConfig | null, upstream: UpstreamLog[], startedAt: number) {
  if (!cfg) {
    // Skeleton until APNs keys exist: nothing is claimed, sent or marked.
    console.log(JSON.stringify({ fn: FN, route: "push-send", skipped: "apns_not_configured" }));
    return { skipped: "apns_not_configured" };
  }
  const totals = { users: 0, sent: 0, failed: 0, retry: 0, tokens_deleted: 0 };
  while (Date.now() - startedAt < JOB_BUDGET_MS) {
    const claims = await rpc<Claim[]>(admin, "claim_push_batch", { p_limit: PUSH_BATCH });
    if (!claims?.length) break;
    const results: { outbox_ids: string[]; status: "sent" | "failed" | "retry"; dead_tokens: string[] }[] = [];
    let authBroken = false;
    for (const c of claims) {
      totals.users++;
      const payload = renderTourAlert(c.items ?? []);
      if (!payload || authBroken) {
        results.push({ outbox_ids: c.outbox_ids, status: payload ? "retry" : "failed", dead_tokens: [] });
        continue;
      }
      const body = JSON.stringify(payload);
      const verdicts: ApnsVerdict[] = [];
      const dead: string[] = [];
      for (const t of c.tokens ?? []) {
        const v = await sendOne(cfg, t.token, t.environment, body, upstream);
        verdicts.push(v);
        if (v === "dead_token") dead.push(t.token);
        if (v === "auth_error") {
          authBroken = true; // our provider token is wrong: stop, release everything, try next run
          cfg.tokens.invalidate();
          break;
        }
      }
      results.push({ outbox_ids: c.outbox_ids, status: authBroken ? "retry" : userOutcome(verdicts), dead_tokens: dead });
    }
    const done = await rpc<Record<string, number>>(admin, "complete_push", { p_results: results });
    totals.sent += done.sent ?? 0;
    totals.failed += done.failed ?? 0;
    totals.retry += done.retry ?? 0;
    totals.tokens_deleted += done.tokens_deleted ?? 0;
    if (authBroken || claims.length < PUSH_BATCH) break;
  }
  return totals;
}

// ---- entry --------------------------------------------------------------------------------------
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  const started = Date.now();
  const route = new URL(req.url).pathname.split("/").filter(Boolean).pop() ?? "";
  const log: RequestLog = { fn: FN, route, status: 200, ms: 0 };
  const finish = (res: Response): Response => {
    log.status = res.status;
    log.ms = Date.now() - started;
    logRequest(log);
    return res;
  };
  if (req.method !== "POST") return finish(json({ error: "method_not_allowed" }, 405));

  try {
    const cron = secret("CRON_SECRET");
    if (!cron) return finish(json({ error: "cron_not_configured" }, 503));
    if (!secretsEqual(req.headers.get("x-aftie-cron"), cron)) return finish(json({ error: "unauthorized" }, 401));
    await req.body?.cancel();

    const admin = createClient(required("SUPABASE_URL"), required("SUPABASE_SERVICE_ROLE_KEY"), { auth: { persistSession: false } });
    const upstream: UpstreamLog[] = [];
    log.upstream = upstream;
    const ctx: Ctx = {
      admin,
      userId: "",
      today: new Date().toISOString().slice(0, 10),
      upstream,
      log,
      keys: { setlistfm: null, ticketmaster: secret("TICKETMASTER_API_KEY") },
    };

    let out: Record<string, unknown>;
    switch (route) {
      case "catalog-evict":
        out = await catalogEvict(admin);
        break;
      case "housekeeping":
        out = await housekeeping(admin);
        break;
      case "tour-refresh":
        out = await tourRefresh(ctx, apnsConfig(), started);
        break;
      case "push-send":
        out = await pushSend(admin, apnsConfig(), upstream, started);
        break;
      default:
        return finish(json({ error: "not_found" }, 404));
    }
    log.counts = Object.fromEntries(Object.entries(out).filter(([, v]) => typeof v === "number")) as Record<string, number>;
    if (typeof out.skipped === "string") log.outcome = `skipped:${out.skipped}`;
    return finish(json({ job: route, ...out }));
  } catch (e) {
    logError(FN, route, e);
    if (e instanceof HttpError) return finish(json({ error: e.message }, e.status));
    return finish(json({ error: "internal" }, 500));
  }
});
