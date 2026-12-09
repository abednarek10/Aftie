// Catalog resolution shared by Edge Functions (`events` /resolve and /resolve-url, `parse`).
// Catalog first (catalog_candidates / catalog_by_external), then one upstream lookup per item when
// the caller's context carries an upstream key. A context with no keys resolves against the catalog
// only and never calls out (that is how `parse` uses it: its secret allowlist has no upstream keys).
//
// Database access goes through the service-role client in the context. Upstream API keys are passed
// in by the caller (ctx.keys); this module never reads the environment.

import type { SupabaseClient } from "npm:@supabase/supabase-js@2.45.4";
import {
  type IngestItem,
  mergeSetlists,
  resolveURL as sfResolveURL,
  type SFSearchResponse,
  type SFSetlist,
  songCount,
  toIngestItem,
  toSetlistPayload,
} from "./setlistfm.ts";
import {
  eventURL as tmEventURL,
  mapSearchResponse,
  searchURL as tmSearchURL,
  TM_BASE,
  type TMEvent,
  type TMIngestItem,
  type TMSearchResponse,
  toTMIngestItem,
  withKey,
} from "./ticketmaster.ts";
import { type CatalogCard, type CatalogEvent, cardToEvent } from "./catalog.ts";
import { rankCandidates, type ResolveTuple, type ScoredCandidate } from "./merge.ts";
import { normalizeName } from "./normalize.ts";
import { HttpError, logError, mapLimit, type RequestLog, type UpstreamLog } from "./http.ts";

export const SETLISTFM_BASE = "https://api.setlist.fm/rest/1.0";
export const SF_ATTRIBUTION = "Setlist data from setlist.fm";

export const SF_SEARCH_TTL = 6 * 60 * 60; // new setlists appear after shows
export const TM_SEARCH_TTL = 6 * 60 * 60; // Ticketmaster: cache "for reasonable periods" only
export const NEGATIVE_TTL = 30 * 60;
export const RESOLVE_MISS_TTL = 7 * 24 * 60 * 60;
export const SETLIST_TTL = 30 * 24 * 60 * 60;
export const TM_REFRESH_AFTER_MS = 7 * 24 * 60 * 60 * 1000; // refresh-on-access for upcoming TM rows
export const SF_TIMEOUT_MS = 6000;
export const TM_TIMEOUT_MS = 4000;
export const RESOLVE_BUDGET_MS = 3000;

/** Let a promise finish after the response is sent (Supabase Edge Runtime), or just let it run. */
export function background(ctx: Ctx, p: Promise<unknown>): void {
  const safe = p.catch((e) => logError(ctx.log.fn, "background", e));
  const rt = (globalThis as { EdgeRuntime?: { waitUntil?: (p: Promise<unknown>) => void } }).EdgeRuntime;
  rt?.waitUntil?.(safe);
}

// ---- per-request context ------------------------------------------------------------------------
export interface Ctx {
  admin: SupabaseClient;
  userId: string;
  today: string;
  upstream: UpstreamLog[];
  log: RequestLog;
  /** Upstream API keys this caller may use; null = that source is off (catalog only). */
  keys: { setlistfm: string | null; ticketmaster: string | null };
}

export class UpstreamUnavailable extends Error {
  constructor(code: string) {
    super(code);
    this.name = "UpstreamUnavailable";
  }
}

// ---- database -----------------------------------------------------------------------------------
export interface Preflight {
  allowed: boolean;
  retry_after: number;
  cached: Record<string, unknown>;
}

export async function preflight(ctx: Ctx, route: string, keys: string[]): Promise<Preflight> {
  const { data, error } = await ctx.admin.rpc("edge_preflight", { p_user: ctx.userId, p_route: route, p_cache_keys: keys });
  if (error || !data) throw new HttpError(503, "preflight_failed");
  const pf = data as Preflight;
  if (!pf.allowed) throw new HttpError(429, "rate_limited", pf.retry_after);
  return pf;
}

export async function takeBudget(ctx: Ctx, source: "setlistfm" | "ticketmaster", n = 1): Promise<boolean> {
  const { data, error } = await ctx.admin.rpc("take_upstream", { p_source: source, p_n: n });
  if (error || !data || !(data as { allowed: boolean }).allowed) {
    ctx.upstream.push({ source, status: "budget", ms: 0 });
    return false;
  }
  return true;
}

export async function cachePut(ctx: Ctx, rows: { key: string; payload: unknown; ttl: number }[]): Promise<void> {
  if (!rows.length) return;
  const now = Date.now();
  await ctx.admin.from("events_cache").upsert(rows.map((r) => ({
    cache_key: r.key,
    payload: r.payload,
    fetched_at: new Date(now).toISOString(),
    expires_at: new Date(now + r.ttl * 1000).toISOString(),
  })));
}

export async function cacheGetMany(ctx: Ctx, keys: string[]): Promise<Map<string, unknown>> {
  const out = new Map<string, unknown>();
  if (!keys.length) return out;
  const { data } = await ctx.admin.from("events_cache").select("cache_key, payload")
    .in("cache_key", keys).gt("expires_at", new Date().toISOString());
  for (const r of (data ?? []) as { cache_key: string; payload: unknown }[]) out.set(r.cache_key, r.payload);
  return out;
}

export async function cards(ctx: Ctx, ids: string[]): Promise<CatalogCard[]> {
  if (!ids.length) return [];
  const { data, error } = await ctx.admin.rpc("catalog_cards", { p_ids: ids });
  if (error) throw new HttpError(500, "catalog_read_failed");
  return (data ?? []) as CatalogCard[];
}

export async function ingestSetlists(ctx: Ctx, setlists: SFSetlist[]): Promise<CatalogEvent[]> {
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
  background(ctx, cachePut(ctx, setlistRows));
  return out;
}

export async function ingestTicketmaster(ctx: Ctx, items: TMIngestItem[]): Promise<CatalogEvent[]> {
  if (!items.length) return [];
  const { data, error } = await ctx.admin.rpc("ingest_ticketmaster", { payload: items });
  if (error) throw new HttpError(500, "ingest_failed");
  const ids = [...new Set(((data ?? []) as { event_id: string }[]).map((r) => r.event_id))];
  return (await cards(ctx, ids)).map((c) => cardToEvent(c));
}

// ---- upstream -------------------------------------------------------------------------------------
export async function upstreamGet<T>(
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

export function sfGet<T>(ctx: Ctx, url: string): Promise<T | null> {
  const key = ctx.keys.setlistfm;
  if (!key) throw new UpstreamUnavailable("setlistfm_not_configured");
  return upstreamGet<T>(ctx, "setlistfm", url, {
    "x-api-key": key,
    "Accept": "application/json",
    "Accept-Language": "en",
    "User-Agent": "Aftie/1.0",
  }, SF_TIMEOUT_MS);
}

export function tmGet<T>(ctx: Ctx, url: string): Promise<T | null> {
  const key = ctx.keys.ticketmaster;
  if (!key) throw new UpstreamUnavailable("ticketmaster_not_configured");
  return upstreamGet<T>(ctx, "ticketmaster", withKey(url, key), { "Accept": "application/json" }, TM_TIMEOUT_MS);
}

export const tmConfigured = (ctx: Ctx) => ctx.keys.ticketmaster !== null;
export const sfConfigured = (ctx: Ctx) => ctx.keys.setlistfm !== null;

// ---- /resolve -----------------------------------------------------------------------------------
export type Ref = { source: "ticketmaster" | "setlistfm"; id: string };

export interface Match {
  kind: "ref" | "tuple";
  idx: number;
  candidates: Omit<ScoredCandidate, "score">[];
  error?: "invalid";
}

export const ISO_DAY = /^\d{4}-\d{2}-\d{2}$/;
export const REF_ID = /^[A-Za-z0-9_-]{1,64}$/;

export function str(v: unknown, max = 200): string | null {
  return typeof v === "string" && v.trim() ? v.trim().slice(0, max) : null;
}

export function parseTuple(raw: unknown): ResolveTuple | null {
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

export function parseRef(raw: unknown): Ref | null {
  if (!raw || typeof raw !== "object") return null;
  const r = raw as Record<string, unknown>;
  if ((r.source === "ticketmaster" || r.source === "setlistfm") && typeof r.id === "string" && REF_ID.test(r.id)) {
    return { source: r.source, id: r.id };
  }
  return null;
}

export const exact = (event: CatalogEvent) => ({ event, artist_sim: 1, venue_sim: 1, date_sim: 1 });
export const strip = ({ score: _s, ...rest }: ScoredCandidate) => rest;

export function resolveMissKey(t: ResolveTuple): string {
  const parts = [t.artist, t.venue, t.city, t.query].map((x) => normalizeName(x));
  return `resolve:v1:${parts.join("|")}|${t.venue_ext ? `${t.venue_ext.source}:${t.venue_ext.id}` : ""}|${t.day}`;
}

/** Look refs up in the catalog; fetch the missing (and stale upcoming Ticketmaster) ones upstream. */
export async function resolveRefs(ctx: Ctx, refs: Ref[], deadlineAt: number): Promise<{ found: Map<string, CatalogEvent>; partial: boolean }> {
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
        if (!url || !tmConfigured(ctx) || !(await takeBudget(ctx, "ticketmaster"))) {
          if (tmConfigured(ctx)) partial = true;
          return;
        }
        const ev = await tmGet<TMEvent>(ctx, url);
        const item = ev ? toTMIngestItem(ev) : null;
        const [e] = item ? await ingestTicketmaster(ctx, [item]) : [];
        if (e) found.set(refKey(r), e);
      } else {
        if (!sfConfigured(ctx) || !(await takeBudget(ctx, "setlistfm"))) {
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
export async function resolveTuple(ctx: Ctx, t: ResolveTuple, deadlineAt: number, missCached: boolean): Promise<{ candidates: ScoredCandidate[]; partial: boolean }> {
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
      if (!tmConfigured(ctx)) return { candidates, partial: false };
      if (!(await takeBudget(ctx, "ticketmaster"))) return { candidates, partial: true };
      const venueId = t.venue_ext?.source === "ticketmaster" ? t.venue_ext.id : undefined;
      const keyword = t.artist ?? t.query ?? (venueId ? undefined : t.venue ?? undefined);
      const res = await tmGet<TMSearchResponse>(ctx, tmSearchURL(TM_BASE, { keyword, venueId, fromDay: t.day, toDay: t.day, size: 20 }));
      events = await ingestTicketmaster(ctx, mapSearchResponse(res));
    } else {
      const url = sfResolveURL(SETLISTFM_BASE, { artist: t.artist ?? t.query, venue: t.venue, city: t.city, day: t.day });
      if (!url || !sfConfigured(ctx)) return { candidates, partial: false };
      if (!(await takeBudget(ctx, "setlistfm"))) return { candidates, partial: true };
      const res = await sfGet<SFSearchResponse>(ctx, url);
      events = await ingestSetlists(ctx, mergeSetlists([res?.setlist ?? []]));
    }
    candidates = rankCandidates(t, events);
    if (!candidates.length) background(ctx, cachePut(ctx, [{ key: resolveMissKey(t), payload: [], ttl: RESOLVE_MISS_TTL }]));
    return { candidates, partial: false };
  } catch (e) {
    if (e instanceof UpstreamUnavailable) return { candidates, partial: true };
    throw e;
  }
}

export async function resolveAll(ctx: Ctx, refs: (Ref | null)[], tuples: (ResolveTuple | null)[]): Promise<{ matches: Match[]; partial: boolean }> {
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
