// Edge Function: `events` (ARCHITECTURE §4.1–4.6)
//   POST /functions/v1/events/ping          {}                                            -> {ok}
//   POST /functions/v1/events/search        {q, mode?, v?, cc?}                           -> {results, partial, ...}
//   POST /functions/v1/events/resolve       {refs?: [{source,id}], tuples?: [{artist?, venue?, city?, venue_ext?, day}]}
//                                                                                         -> {matches, partial}
//   POST /functions/v1/events/resolve-url   {url}                                         -> {status, candidate, refs, matches}
//   POST /functions/v1/events/setlist       {event_id}                                    -> SetlistPayload (as Stage 1)
//
// - Requires a signed-in user (verify_jwt = true in config.toml).
// - Upstream API keys (SETLISTFM_API_KEY, TICKETMASTER_API_KEY) live ONLY in Edge Function secrets.
//   Without TICKETMASTER_API_KEY the function quietly runs on setlist.fm alone.
// - One DB round trip before any upstream call: edge_preflight (per-user rate limit + cache read).
//   Every upstream call first takes from the global per-source budget (take_upstream).
// - Results are ingested into the shared catalog (ingest_setlistfm / ingest_ticketmaster), so the app
//   gets canonical event ids and only ever writes its own rows.
// - Logs carry shape only: route, status, timings, cache and upstream outcome. Never query text,
//   URLs, bodies, user ids or upstream payloads (ARCHITECTURE §6.3).
//
// /search compatibility: a request without `v` (Stage 1 apps) gets exactly the Stage 1 behaviour and
// shape: setlist.fm results only, each with the Stage 1 fields, plus additive fields. A request with
// `v: 2` gets the merged setlist.fm + Ticketmaster list (setlistfm_id may then be null), with soft
// deadlines and `partial`.

import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { cacheKey, parseQuery, type ParsedQuery, type SearchMode, searchURLs, type SetlistPayload, type SFSearchResponse, type SFSetlist, mergeSetlists, toSetlistPayload } from "../_shared/setlistfm.ts";
import { mapSearchResponse, searchURL as tmSearchURL, searchWindow, TM_ATTRIBUTION, TM_BASE, type TMSearchResponse } from "../_shared/ticketmaster.ts";
import { type CatalogEvent, isStage1Compatible, withoutLicensedContent } from "../_shared/catalog.ts";
import { dedupeEvents, rankEvents, type ResolveTuple } from "../_shared/merge.ts";
import { parseEventURL } from "../_shared/event_url.ts";
import { corsHeaders, HttpError, json, logError, logRequest, type RequestLog, settleWithin, type UpstreamLog, userIdFromAuthHeader } from "../_shared/http.ts";
import {
  background,
  cacheGetMany,
  cachePut,
  type Ctx,
  exact,
  ingestSetlists,
  ingestTicketmaster,
  NEGATIVE_TTL,
  parseRef,
  parseTuple,
  preflight,
  RESOLVE_BUDGET_MS,
  resolveAll,
  resolveMissKey,
  resolveRefs,
  resolveTuple,
  SETLIST_TTL,
  SETLISTFM_BASE,
  SF_ATTRIBUTION,
  SF_SEARCH_TTL,
  SF_TIMEOUT_MS,
  sfConfigured,
  sfGet,
  strip,
  takeBudget,
  TM_SEARCH_TTL,
  tmConfigured,
  tmGet,
  UpstreamUnavailable,
} from "../_shared/resolve.ts";

const FN = "events";

// ---- secrets: this function may read only these (ARCHITECTURE §4.8) ---------------------------
const ALLOWED_SECRETS = [
  "SUPABASE_URL",
  "SUPABASE_ANON_KEY",
  "SUPABASE_SERVICE_ROLE_KEY",
  "SETLISTFM_API_KEY",
  "TICKETMASTER_API_KEY",
] as const;
type SecretName = typeof ALLOWED_SECRETS[number];

function secret(name: SecretName): string | null {
  if (!ALLOWED_SECRETS.includes(name)) throw new Error("secret not allowed");
  const v = Deno.env.get(name);
  return v && v.trim() ? v : null;
}

function required(name: SecretName): string {
  const v = secret(name);
  if (!v) throw new HttpError(500, "server_misconfigured");
  return v;
}

function todayUTC(): string {
  return new Date().toISOString().slice(0, 10);
}



// ---- /search ------------------------------------------------------------------------------------
function sfSearchKey(q: ParsedQuery): string {
  return `sf:${cacheKey("search", q).replace(/^search:v1:/, "search:v2:")}`;
}
function tmSearchKey(q: ParsedQuery, cc: string | null): string {
  return `tm:${cacheKey("search", q)}|${cc ?? ""}`; // tm: prefix -> pruned as soon as it expires
}

async function sfSearch(ctx: Ctx, q: ParsedQuery, key: string): Promise<CatalogEvent[]> {
  const urls = searchURLs(SETLISTFM_BASE, q);
  if (!(await takeBudget(ctx, "setlistfm", urls.length))) throw new UpstreamUnavailable("budget");
  const pages = await Promise.all(urls.map(async (u) => (await sfGet<SFSearchResponse>(ctx, u))?.setlist ?? []));
  const events = await ingestSetlists(ctx, mergeSetlists(pages));
  // Ticketmaster content (link, image) is cached only under tm: keys, which expire fast
  await cachePut(ctx, [{ key, payload: events.map(withoutLicensedContent), ttl: events.length ? SF_SEARCH_TTL : NEGATIVE_TTL }]);
  return events;
}

async function tmSearch(ctx: Ctx, q: ParsedQuery, cc: string | null, key: string): Promise<CatalogEvent[]> {
  const window = searchWindow(ctx.today, q.year);
  if (!window) return [];
  if (!(await takeBudget(ctx, "ticketmaster"))) throw new UpstreamUnavailable("budget");
  const res = await tmGet<TMSearchResponse>(ctx, tmSearchURL(TM_BASE, { keyword: q.text, ...window, countryCode: cc ?? undefined, size: 50 }));
  const events = await ingestTicketmaster(ctx, mapSearchResponse(res));
  await cachePut(ctx, [{ key, payload: events, ttl: events.length ? TM_SEARCH_TTL : NEGATIVE_TTL }]);
  return events;
}

interface SearchBody {
  q?: unknown;
  mode?: unknown;
  v?: unknown;
  cc?: unknown;
}

async function handleSearch(ctx: Ctx, body: SearchBody): Promise<Response> {
  const q = parseQuery(String(body.q ?? ""));
  const mode: SearchMode = body.mode === "upcoming" || body.mode === "past" ? body.mode : "any";
  const v2 = Number(body.v) >= 2;
  const cc = typeof body.cc === "string" && /^[A-Za-z]{2}$/.test(body.cc) ? body.cc.toUpperCase() : null;
  if (q.text.length < 2) {
    return json({ results: [], source: "setlistfm", sources: [], cached: false, partial: false, attribution: [] });
  }

  // Stage 1 (no v): setlist.fm only, exactly as before. v2: route by mode (ARCHITECTURE §4.2).
  const useTM = v2 && mode !== "past" && tmConfigured(ctx) && searchWindow(ctx.today, q.year) !== null;
  const useSF = (!v2 || mode !== "upcoming" || !useTM) && sfConfigured(ctx);
  const sfKey = sfSearchKey(q);
  const tmKey = tmSearchKey(q, cc);
  const pf = await preflight(ctx, "search", [...(useSF ? [sfKey] : []), ...(useTM ? [tmKey] : [])]);

  const tasks: { source: "setlistfm" | "ticketmaster"; run: () => Promise<CatalogEvent[]>; cached: CatalogEvent[] | null }[] = [];
  if (useSF) tasks.push({ source: "setlistfm", run: () => sfSearch(ctx, q, sfKey), cached: (pf.cached[sfKey] as CatalogEvent[]) ?? null });
  if (useTM) tasks.push({ source: "ticketmaster", run: () => tmSearch(ctx, q, cc, tmKey), cached: (pf.cached[tmKey] as CatalogEvent[]) ?? null });

  // Stage 1 clients don't understand `partial`, so they wait for the full answer.
  const deadline = !v2 ? SF_TIMEOUT_MS * 2 : tasks.length > 1 ? 650 : 1200;
  let partial = !useSF && !useTM;
  let lastError: unknown = null;
  const lists: CatalogEvent[][] = [];
  const settled = await Promise.all(tasks.map(async (t) => {
    if (t.cached) return { t, s: { state: "done" as const, value: t.cached } };
    const p = t.run();
    const s = await settleWithin(p, deadline);
    if (s.state === "late") background(ctx, p); // finishes ingest + cache; the next keystroke or re-poll gets it
    return { t, s };
  }));
  for (const { s } of settled) {
    if (s.state === "done") lists.push(s.value);
    else {
      partial = true;
      if (s.state === "failed") lastError = s.error;
    }
  }
  const allCached = tasks.length > 0 && tasks.every((t) => t.cached !== null);
  ctx.log.cache = allCached ? "hit" : partial ? "partial" : "miss";
  ctx.log.partial = partial;

  // Stage 1 behaviour: if setlist.fm itself failed, say so (the app retries) rather than show nothing.
  if (!v2 && lists.length === 0 && lastError) {
    if (lastError instanceof HttpError) throw lastError;
    throw new HttpError(503, lastError instanceof UpstreamUnavailable ? lastError.message : "upstream_unavailable");
  }

  // Ticketmaster first: the merge keeps the setlist.fm row's id whichever order they come in.
  const merged = dedupeEvents(lists);
  const ranked = rankEvents(merged, mode, ctx.today, q.text, 25);
  const results = v2 ? ranked : ranked.filter(isStage1Compatible);
  const sources = [...new Set(results.flatMap((r) => r.sources))].sort();
  return json({
    results,
    source: v2 ? "merged" : "setlistfm",
    sources,
    cached: allCached,
    partial,
    attribution: [
      ...(sources.includes("setlistfm") ? [SF_ATTRIBUTION] : []),
      ...(sources.includes("ticketmaster") ? [TM_ATTRIBUTION] : []),
    ],
  });
}


async function handleResolve(ctx: Ctx, body: { refs?: unknown; tuples?: unknown }): Promise<Response> {
  const refsRaw = Array.isArray(body.refs) ? body.refs : [];
  const tuplesRaw = Array.isArray(body.tuples) ? body.tuples : [];
  if (refsRaw.length + tuplesRaw.length === 0) throw new HttpError(400, "refs_or_tuples_required");
  if (refsRaw.length + tuplesRaw.length > 25) throw new HttpError(400, "too_many_items");
  await preflight(ctx, "resolve", []);
  const { matches, partial } = await resolveAll(ctx, refsRaw.map(parseRef), tuplesRaw.map(parseTuple));
  ctx.log.partial = partial;
  return json({ matches, partial });
}

// ---- /resolve-url -------------------------------------------------------------------------------
async function handleResolveURL(ctx: Ctx, body: { url?: unknown }): Promise<Response> {
  if (typeof body.url !== "string" || !body.url) throw new HttpError(400, "url_required");
  await preflight(ctx, "resolve-url", []);
  const p = parseEventURL(body.url, ctx.today);
  const base = { provider: p.provider, candidate: p.ok ? p.facts : null, refs: p.refs };
  if (!p.ok) return json({ status: "unresolved", reason: p.reason, ...base, matches: [], partial: false });

  const deadlineAt = Date.now() + RESOLVE_BUDGET_MS;
  let partial = false;
  if (p.refs.length) {
    const r = await resolveRefs(ctx, p.refs, deadlineAt);
    partial = r.partial;
    const hit = p.refs.map((ref) => r.found.get(`${ref.source}:${ref.id}`)).find((e) => e);
    if (hit) return json({ status: "resolved", ...base, matches: [exact(hit)], partial });
  }

  const f = p.facts;
  if (!f.day) {
    return json({ status: "unresolved", reason: "no_date_in_url", ...base, matches: [], partial });
  }
  const tuple: ResolveTuple = { artist: f.artist, venue: f.venue, city: f.city, query: f.artist ? null : f.query, day: f.day };
  if (!tuple.artist && !tuple.venue && !tuple.query) {
    return json({ status: "unresolved", reason: "no_match", ...base, matches: [], partial });
  }
  const misses = await cacheGetMany(ctx, [resolveMissKey(tuple)]);
  const r = await resolveTuple(ctx, tuple, deadlineAt, misses.has(resolveMissKey(tuple)));
  partial = partial || r.partial;
  ctx.log.partial = partial;
  if (!r.candidates.length) {
    return json({ status: "unresolved", reason: partial ? "upstream_unavailable" : "no_match", ...base, matches: [], partial });
  }
  return json({ status: "candidates", ...base, matches: r.candidates.map(strip), partial });
}

// ---- /setlist (Stage 1, unchanged contract) -----------------------------------------------------
async function handleSetlist(ctx: Ctx, authHeader: string, body: { event_id?: unknown }): Promise<Response> {
  if (typeof body.event_id !== "string" || !body.event_id) throw new HttpError(400, "event_id_required");
  // Read through the USER's client so RLS decides visibility.
  const user = createClient(required("SUPABASE_URL"), required("SUPABASE_ANON_KEY"), {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false },
  });
  const { data: ev } = await user.from("events").select("external_ids").eq("id", body.event_id).maybeSingle();
  const sfid = (ev?.external_ids as Record<string, string | null> | undefined)?.setlistfm;
  if (!sfid) return json({ sets: [], url: null, attribution: null });

  const key = `setlist:v1:${sfid}`;
  const hit = (await cacheGetMany(ctx, [key])).get(key) as SetlistPayload | undefined;
  if (hit) {
    ctx.log.cache = "hit";
    return json(hit);
  }
  ctx.log.cache = "miss";
  if (!(await takeBudget(ctx, "setlistfm"))) throw new HttpError(503, "upstream_rate_limited");
  let s: SFSetlist | null;
  try {
    s = await sfGet<SFSetlist>(ctx, `${SETLISTFM_BASE}/setlist/${encodeURIComponent(sfid)}`);
  } catch (e) {
    if (e instanceof UpstreamUnavailable) throw new HttpError(e.message === "upstream_rate_limited" ? 503 : 502, e.message);
    throw e;
  }
  const payload: SetlistPayload = s ? toSetlistPayload(s) : { sets: [], url: null, attribution: SF_ATTRIBUTION };
  await cachePut(ctx, [{ key, payload, ttl: SETLIST_TTL }]);
  return json(payload);
}

// ---- entry ----------------------------------------------------------------------------------------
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
    if (route === "ping") return finish(json({ ok: true }));

    const authHeader = req.headers.get("Authorization") ?? "";
    const userId = userIdFromAuthHeader(authHeader, Math.floor(Date.now() / 1000));
    if (!userId) return finish(json({ error: "unauthorized" }, 401));

    const admin = createClient(required("SUPABASE_URL"), required("SUPABASE_SERVICE_ROLE_KEY"), { auth: { persistSession: false } });
    const upstream: UpstreamLog[] = [];
    log.upstream = upstream;
    const ctx: Ctx = {
      admin,
      userId,
      today: todayUTC(),
      upstream,
      log,
      keys: { setlistfm: secret("SETLISTFM_API_KEY"), ticketmaster: secret("TICKETMASTER_API_KEY") },
    };
    const body = (await req.json().catch(() => ({}))) as Record<string, unknown>;

    switch (route) {
      case "search":
        return finish(await handleSearch(ctx, body));
      case "resolve":
        return finish(await handleResolve(ctx, body));
      case "resolve-url":
        return finish(await handleResolveURL(ctx, body));
      case "setlist":
        return finish(await handleSetlist(ctx, authHeader, body));
      default:
        return finish(json({ error: "not_found" }, 404));
    }
  } catch (e) {
    logError(FN, route, e);
    if (e instanceof HttpError) {
      return finish(json(
        { error: e.message, ...(e.retryAfter ? { retry_after: e.retryAfter } : {}) },
        e.status,
        e.retryAfter ? { "Retry-After": String(e.retryAfter) } : {},
      ));
    }
    if (e instanceof UpstreamUnavailable) return finish(json({ error: e.message }, 503));
    return finish(json({ error: "internal" }, 500));
  }
});
