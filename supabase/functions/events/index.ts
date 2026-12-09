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

import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2.45.4";
import {
  cacheKey,
  type IngestItem,
  mergeSetlists,
  parseQuery,
  type ParsedQuery,
  resolveURL as sfResolveURL,
  type SearchMode,
  searchURLs,
  type SetlistPayload,
  type SFSearchResponse,
  type SFSetlist,
  songCount,
  toIngestItem,
  toSetlistPayload,
} from "../_shared/setlistfm.ts";
import {
  eventURL as tmEventURL,
  mapSearchResponse,
  searchURL as tmSearchURL,
  searchWindow,
  TM_ATTRIBUTION,
  TM_BASE,
  type TMEvent,
  type TMIngestItem,
  type TMSearchResponse,
  toTMIngestItem,
  withKey,
} from "../_shared/ticketmaster.ts";
import { type CatalogCard, type CatalogEvent, cardToEvent, isStage1Compatible, withoutLicensedContent } from "../_shared/catalog.ts";
import { dedupeEvents, rankCandidates, rankEvents, type ResolveTuple, type ScoredCandidate } from "../_shared/merge.ts";
import { normalizeName } from "../_shared/normalize.ts";
import { parseEventURL } from "../_shared/event_url.ts";
import {
  HttpError,
  json,
  logError,
  logRequest,
  mapLimit,
  type RequestLog,
  settleWithin,
  type UpstreamLog,
  userIdFromAuthHeader,
  corsHeaders,
} from "../_shared/http.ts";

const FN = "events";
const SETLISTFM_BASE = "https://api.setlist.fm/rest/1.0";
const SF_ATTRIBUTION = "Setlist data from setlist.fm";

const SF_SEARCH_TTL = 6 * 60 * 60; // new setlists appear after shows
const TM_SEARCH_TTL = 6 * 60 * 60; // Ticketmaster: cache "for reasonable periods" only
const NEGATIVE_TTL = 30 * 60;
const RESOLVE_MISS_TTL = 7 * 24 * 60 * 60;
const SETLIST_TTL = 30 * 24 * 60 * 60;
const TM_REFRESH_AFTER_MS = 7 * 24 * 60 * 60 * 1000; // refresh-on-access for upcoming TM rows
const SF_TIMEOUT_MS = 6000;
const TM_TIMEOUT_MS = 4000;
const RESOLVE_BUDGET_MS = 3000;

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

/** Let a promise finish after the response is sent (Supabase Edge Runtime), or just let it run. */
function background(p: Promise<unknown>): void {
  const safe = p.catch((e) => logError(FN, "background", e));
  const rt = (globalThis as { EdgeRuntime?: { waitUntil?: (p: Promise<unknown>) => void } }).EdgeRuntime;
  rt?.waitUntil?.(safe);
}

// ---- per-request context ------------------------------------------------------------------------
interface Ctx {
  admin: SupabaseClient;
  userId: string;
  today: string;
  upstream: UpstreamLog[];
  log: RequestLog;
}

class UpstreamUnavailable extends Error {
  constructor(code: string) {
    super(code);
    this.name = "UpstreamUnavailable";
  }
}

// ---- database -----------------------------------------------------------------------------------
interface Preflight {
  allowed: boolean;
  retry_after: number;
  cached: Record<string, unknown>;
}

async function preflight(ctx: Ctx, route: string, keys: string[]): Promise<Preflight> {
  const { data, error } = await ctx.admin.rpc("edge_preflight", { p_user: ctx.userId, p_route: route, p_cache_keys: keys });
  if (error || !data) throw new HttpError(503, "preflight_failed");
  const pf = data as Preflight;
  if (!pf.allowed) throw new HttpError(429, "rate_limited", pf.retry_after);
  return pf;
}

async function takeBudget(ctx: Ctx, source: "setlistfm" | "ticketmaster", n = 1): Promise<boolean> {
  const { data, error } = await ctx.admin.rpc("take_upstream", { p_source: source, p_n: n });
  if (error || !data || !(data as { allowed: boolean }).allowed) {
    ctx.upstream.push({ source, status: "budget", ms: 0 });
    return false;
  }
  return true;
}

async function cachePut(ctx: Ctx, rows: { key: string; payload: unknown; ttl: number }[]): Promise<void> {
  if (!rows.length) return;
  const now = Date.now();
  await ctx.admin.from("events_cache").upsert(rows.map((r) => ({
    cache_key: r.key,
    payload: r.payload,
    fetched_at: new Date(now).toISOString(),
    expires_at: new Date(now + r.ttl * 1000).toISOString(),
  })));
}

async function cacheGetMany(ctx: Ctx, keys: string[]): Promise<Map<string, unknown>> {
  const out = new Map<string, unknown>();
  if (!keys.length) return out;
  const { data } = await ctx.admin.from("events_cache").select("cache_key, payload")
    .in("cache_key", keys).gt("expires_at", new Date().toISOString());
  for (const r of (data ?? []) as { cache_key: string; payload: unknown }[]) out.set(r.cache_key, r.payload);
  return out;
}

async function cards(ctx: Ctx, ids: string[]): Promise<CatalogCard[]> {
  if (!ids.length) return [];
  const { data, error } = await ctx.admin.rpc("catalog_cards", { p_ids: ids });
  if (error) throw new HttpError(500, "catalog_read_failed");
  return (data ?? []) as CatalogCard[];
}

async function ingestSetlists(ctx: Ctx, setlists: SFSetlist[]): Promise<CatalogEvent[]> {
  const items = setlists.map(toIngestItem).filter((x): x is IngestItem => x !== null);
  if (!items.length) return [];
  const { data, error } = await ctx.admin.rpc("ingest_setlistfm", { payload: items });
  if (error) throw new HttpError(500, "ingest_failed");
  const rows = (data ?? []) as { setlistfm_id: string; event_id: string; artist_id: string }[];
  const bySfid = new Map(setlists.map((s) => [s.id, s]));
  const byEvent = new Map(rows.map((r) => [r.event_id, r]));
  const out: CatalogEvent[] = [];
  for (const card of await cards(ctx, [...new Set(rows.map((r) => r.event_id))])) {
    const row = byEvent.get(card.event_id)!;
    const s = bySfid.get(row.setlistfm_id);
    out.push(cardToEvent(card, { headlinerId: row.artist_id, songCount: s ? songCount(s) : 0 }));
  }
  // pre-warm the setlist cache in one write, so the detail screen needs no second upstream call
  const setlistRows = setlists.filter((s) => songCount(s) > 0)
    .map((s) => ({ key: `setlist:v1:${s.id}`, payload: toSetlistPayload(s), ttl: SETLIST_TTL }));
  background(cachePut(ctx, setlistRows));
  return out;
}

async function ingestTicketmaster(ctx: Ctx, items: TMIngestItem[]): Promise<CatalogEvent[]> {
  if (!items.length) return [];
  const { data, error } = await ctx.admin.rpc("ingest_ticketmaster", { payload: items });
  if (error) throw new HttpError(500, "ingest_failed");
  const ids = [...new Set(((data ?? []) as { event_id: string }[]).map((r) => r.event_id))];
  return (await cards(ctx, ids)).map((c) => cardToEvent(c));
}

// ---- upstream -------------------------------------------------------------------------------------
async function upstreamGet<T>(
  ctx: Ctx,
  source: "setlistfm" | "ticketmaster",
  url: string,
  headers: Record<string, string>,
  timeoutMs: number,
): Promise<T | null> {
  const started = Date.now();
  let res: Response;
  try {
    res = await fetch(url, { headers, signal: AbortSignal.timeout(timeoutMs) });
  } catch (e) {
    const timeout = e instanceof Error && (e.name === "TimeoutError" || e.name === "AbortError");
    ctx.upstream.push({ source, status: timeout ? "timeout" : "error", ms: Date.now() - started });
    throw new UpstreamUnavailable(timeout ? "upstream_timeout" : "upstream_error");
  }
  ctx.upstream.push({ source, status: res.status, ms: Date.now() - started });
  if (res.status === 404) {
    await res.body?.cancel();
    return null; // setlist.fm answers "no results" with 404; TM uses it for unknown ids
  }
  if (!res.ok) {
    await res.body?.cancel();
    throw new UpstreamUnavailable(res.status === 429 ? "upstream_rate_limited" : `upstream_${res.status}`);
  }
  return (await res.json()) as T;
}

function sfGet<T>(ctx: Ctx, url: string): Promise<T | null> {
  const key = secret("SETLISTFM_API_KEY");
  if (!key) throw new UpstreamUnavailable("setlistfm_not_configured");
  return upstreamGet<T>(ctx, "setlistfm", url, {
    "x-api-key": key,
    "Accept": "application/json",
    "Accept-Language": "en",
    "User-Agent": "Aftie/1.0",
  }, SF_TIMEOUT_MS);
}

function tmGet<T>(ctx: Ctx, url: string): Promise<T | null> {
  const key = secret("TICKETMASTER_API_KEY");
  if (!key) throw new UpstreamUnavailable("ticketmaster_not_configured");
  return upstreamGet<T>(ctx, "ticketmaster", withKey(url, key), { "Accept": "application/json" }, TM_TIMEOUT_MS);
}

const tmConfigured = () => secret("TICKETMASTER_API_KEY") !== null;
const sfConfigured = () => secret("SETLISTFM_API_KEY") !== null;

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
  const useTM = v2 && mode !== "past" && tmConfigured() && searchWindow(ctx.today, q.year) !== null;
  const useSF = (!v2 || mode !== "upcoming" || !useTM) && sfConfigured();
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
    if (s.state === "late") background(p); // finishes ingest + cache; the next keystroke or re-poll gets it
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

// ---- /resolve -----------------------------------------------------------------------------------
type Ref = { source: "ticketmaster" | "setlistfm"; id: string };

interface Match {
  kind: "ref" | "tuple";
  idx: number;
  candidates: Omit<ScoredCandidate, "score">[];
  error?: "invalid";
}

const ISO_DAY = /^\d{4}-\d{2}-\d{2}$/;
const REF_ID = /^[A-Za-z0-9_-]{1,64}$/;

function str(v: unknown, max = 200): string | null {
  return typeof v === "string" && v.trim() ? v.trim().slice(0, max) : null;
}

function parseTuple(raw: unknown): ResolveTuple | null {
  if (!raw || typeof raw !== "object") return null;
  const t = raw as Record<string, unknown>;
  const day = str(t.day, 10);
  if (!day || !ISO_DAY.test(day) || Number.isNaN(Date.parse(`${day}T00:00:00Z`))) return null;
  const ext = t.venue_ext as Record<string, unknown> | undefined;
  const venueExt = ext && (ext.source === "ticketmaster" || ext.source === "setlistfm") && typeof ext.id === "string" && REF_ID.test(ext.id)
    ? { source: ext.source, id: ext.id }
    : null;
  const tuple: ResolveTuple = { artist: str(t.artist), venue: str(t.venue), city: str(t.city, 120), venue_ext: venueExt, query: str(t.query), day };
  return tuple.artist || tuple.venue || tuple.venue_ext || tuple.query ? tuple : null;
}

function parseRef(raw: unknown): Ref | null {
  if (!raw || typeof raw !== "object") return null;
  const r = raw as Record<string, unknown>;
  if ((r.source === "ticketmaster" || r.source === "setlistfm") && typeof r.id === "string" && REF_ID.test(r.id)) {
    return { source: r.source, id: r.id };
  }
  return null;
}

const exact = (event: CatalogEvent) => ({ event, artist_sim: 1, venue_sim: 1, date_sim: 1 });
const strip = ({ score: _s, ...rest }: ScoredCandidate) => rest;

function resolveMissKey(t: ResolveTuple): string {
  const parts = [t.artist, t.venue, t.city, t.query].map((x) => normalizeName(x));
  return `resolve:v1:${parts.join("|")}|${t.venue_ext ? `${t.venue_ext.source}:${t.venue_ext.id}` : ""}|${t.day}`;
}

/** Look refs up in the catalog; fetch the missing (and stale upcoming Ticketmaster) ones upstream. */
async function resolveRefs(ctx: Ctx, refs: Ref[], deadlineAt: number): Promise<{ found: Map<string, CatalogEvent>; partial: boolean }> {
  const found = new Map<string, CatalogEvent>();
  let partial = false;
  const refKey = (r: Ref) => `${r.source}:${r.id}`;
  for (const source of ["ticketmaster", "setlistfm"] as const) {
    const ids = refs.filter((r) => r.source === source).map((r) => r.id);
    if (!ids.length) continue;
    const { data, error } = await ctx.admin.rpc("catalog_by_external", { p_source: source, p_ids: ids });
    if (error) throw new HttpError(500, "catalog_read_failed");
    for (const card of (data ?? []) as CatalogCard[]) {
      const e = cardToEvent(card);
      const id = source === "ticketmaster" ? e.ticketmaster_id : e.setlistfm_id;
      const stale = source === "ticketmaster" && e.starts_on >= ctx.today && card.fetched_at !== null &&
        Date.now() - Date.parse(card.fetched_at) > TM_REFRESH_AFTER_MS;
      if (id) found.set(`${source}:${id}`, e);
      if (id && stale) found.set(`stale:${source}:${id}`, e);
    }
  }
  const todo = refs.filter((r) => !found.has(refKey(r)) || found.has(`stale:${refKey(r)}`));
  await mapLimit(todo, 2, async (r) => {
    if (Date.now() > deadlineAt) {
      partial = true;
      return;
    }
    try {
      if (r.source === "ticketmaster") {
        const url = tmEventURL(TM_BASE, r.id);
        if (!url || !tmConfigured() || !(await takeBudget(ctx, "ticketmaster"))) {
          if (tmConfigured()) partial = true;
          return;
        }
        const ev = await tmGet<TMEvent>(ctx, url);
        const item = ev ? toTMIngestItem(ev) : null;
        const [e] = item ? await ingestTicketmaster(ctx, [item]) : [];
        if (e) found.set(refKey(r), e);
      } else {
        if (!sfConfigured() || !(await takeBudget(ctx, "setlistfm"))) {
          partial = true;
          return;
        }
        const s = await sfGet<SFSetlist>(ctx, `${SETLISTFM_BASE}/setlist/${encodeURIComponent(r.id)}`);
        const [e] = s ? await ingestSetlists(ctx, [s]) : [];
        if (e) found.set(refKey(r), e);
      }
    } catch (e) {
      if (!(e instanceof UpstreamUnavailable)) throw e;
      partial = true; // a stale row we already had is still served
    }
  });
  return { found, partial };
}

/** Catalog first; then one upstream search for the night (Ticketmaster if upcoming, setlist.fm if past). */
async function resolveTuple(ctx: Ctx, t: ResolveTuple, deadlineAt: number, missCached: boolean): Promise<{ candidates: ScoredCandidate[]; partial: boolean }> {
  const { data, error } = await ctx.admin.rpc("catalog_candidates", {
    p_day: t.day,
    p_artist: t.artist ?? t.query ?? null,
    p_venue: t.venue ?? null,
    p_city: t.city ?? null,
  });
  if (error) throw new HttpError(500, "catalog_read_failed");
  let candidates = rankCandidates(t, ((data ?? []) as CatalogCard[]).map((c) => cardToEvent(c)));
  if (candidates.length || missCached) return { candidates, partial: false };
  if (Date.now() > deadlineAt) return { candidates, partial: true };

  try {
    let events: CatalogEvent[] = [];
    if (t.day >= ctx.today) {
      if (!tmConfigured()) return { candidates, partial: false };
      if (!(await takeBudget(ctx, "ticketmaster"))) return { candidates, partial: true };
      const venueId = t.venue_ext?.source === "ticketmaster" ? t.venue_ext.id : undefined;
      const keyword = t.artist ?? t.query ?? (venueId ? undefined : t.venue ?? undefined);
      const res = await tmGet<TMSearchResponse>(ctx, tmSearchURL(TM_BASE, { keyword, venueId, fromDay: t.day, toDay: t.day, size: 20 }));
      events = await ingestTicketmaster(ctx, mapSearchResponse(res));
    } else {
      const url = sfResolveURL(SETLISTFM_BASE, { artist: t.artist ?? t.query, venue: t.venue, city: t.city, day: t.day });
      if (!url || !sfConfigured()) return { candidates, partial: false };
      if (!(await takeBudget(ctx, "setlistfm"))) return { candidates, partial: true };
      const res = await sfGet<SFSearchResponse>(ctx, url);
      events = await ingestSetlists(ctx, mergeSetlists([res?.setlist ?? []]));
    }
    candidates = rankCandidates(t, events);
    if (!candidates.length) background(cachePut(ctx, [{ key: resolveMissKey(t), payload: [], ttl: RESOLVE_MISS_TTL }]));
    return { candidates, partial: false };
  } catch (e) {
    if (e instanceof UpstreamUnavailable) return { candidates, partial: true };
    throw e;
  }
}

async function resolveAll(ctx: Ctx, refs: (Ref | null)[], tuples: (ResolveTuple | null)[]): Promise<{ matches: Match[]; partial: boolean }> {
  const deadlineAt = Date.now() + RESOLVE_BUDGET_MS;
  const goodRefs = refs.filter((r): r is Ref => r !== null);
  const { found, partial: refsPartial } = await resolveRefs(ctx, goodRefs, deadlineAt);
  let partial = refsPartial;
  const matches: Match[] = refs.map((r, idx) => {
    if (!r) return { kind: "ref", idx, candidates: [], error: "invalid" };
    const e = found.get(`${r.source}:${r.id}`);
    return { kind: "ref", idx, candidates: e ? [exact(e)] : [] };
  });
  const goodTuples = tuples.filter((t): t is ResolveTuple => t !== null);
  const misses = await cacheGetMany(ctx, goodTuples.map(resolveMissKey));
  const results = await mapLimit(tuples, 4, (t) =>
    t ? resolveTuple(ctx, t, deadlineAt, misses.has(resolveMissKey(t))) : Promise.resolve(null));
  results.forEach((r, idx) => {
    if (!r) {
      matches.push({ kind: "tuple", idx, candidates: [], error: "invalid" });
      return;
    }
    partial = partial || r.partial;
    matches.push({ kind: "tuple", idx, candidates: r.candidates.map(strip) });
  });
  return { matches, partial };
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
    const ctx: Ctx = { admin, userId, today: todayUTC(), upstream, log };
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
