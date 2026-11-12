// Edge Function: `events`
//   POST /functions/v1/events/search   { q: string, mode?: "upcoming"|"past"|"any" }
//   POST /functions/v1/events/setlist  { event_id: uuid }
//
// - Requires a signed-in user (verify_jwt = true in config.toml).
// - The setlist.fm API key lives ONLY in Edge Function secrets (SETLISTFM_API_KEY).
// - Responses are cached in public.events_cache (service-role only table).
// - Search results are upserted into the shared catalog via ingest_setlistfm(), so the
//   app gets canonical event ids and only ever writes its own `entries` row.

import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2.45.4";
import {
  cacheKey,
  filterAndSort,
  type IngestItem,
  mergeSetlists,
  parseQuery,
  type SearchMode,
  type SearchResult,
  searchURLs,
  type SetlistPayload,
  type SFSearchResponse,
  type SFSetlist,
  songCount,
  toIngestItem,
  toSetlistPayload,
} from "../_shared/setlistfm.ts";

const SETLISTFM_BASE = "https://api.setlist.fm/rest/1.0";
const SEARCH_TTL_SECONDS = 6 * 60 * 60; // 6h — new setlists appear after shows
const SETLIST_TTL_SECONDS = 30 * 24 * 60 * 60; // 30d — past setlists rarely change

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}

function env(name: string): string {
  const v = Deno.env.get(name);
  if (!v) throw new Error(`missing secret ${name}`);
  return v;
}

function todayUTC(): string {
  // Lenient by a day either side is handled client-side; server uses UTC.
  return new Date().toISOString().slice(0, 10);
}

// ---- cache --------------------------------------------------------------------
async function cacheGet<T>(admin: SupabaseClient, key: string): Promise<T | null> {
  const { data } = await admin
    .from("events_cache")
    .select("payload, expires_at")
    .eq("cache_key", key)
    .maybeSingle();
  if (!data || new Date(data.expires_at).getTime() < Date.now()) return null;
  return data.payload as T;
}

async function cachePut(admin: SupabaseClient, key: string, payload: unknown, ttl: number) {
  await admin.from("events_cache").upsert({
    cache_key: key,
    payload,
    fetched_at: new Date().toISOString(),
    expires_at: new Date(Date.now() + ttl * 1000).toISOString(),
  });
}

// ---- setlist.fm ---------------------------------------------------------------
async function sfGet(url: string): Promise<SFSearchResponse | SFSetlist | null> {
  const res = await fetch(url, {
    headers: {
      "x-api-key": env("SETLISTFM_API_KEY"),
      "Accept": "application/json",
      "Accept-Language": "en",
      "User-Agent": "Aftie/1.0",
    },
  });
  if (res.status === 404) return null; // setlist.fm answers "no results" with 404
  if (res.status === 429) throw new HttpError(503, "upstream_rate_limited");
  if (!res.ok) throw new HttpError(502, `upstream_${res.status}`);
  return await res.json();
}

class HttpError extends Error {
  constructor(public status: number, message: string) {
    super(message);
  }
}

// ---- handlers -----------------------------------------------------------------
async function handleSearch(admin: SupabaseClient, body: { q?: string; mode?: SearchMode }) {
  const q = parseQuery(String(body.q ?? ""));
  const mode: SearchMode = body.mode === "upcoming" || body.mode === "past" ? body.mode : "any";
  if (q.text.length < 2) return json({ results: [], source: "setlistfm", cached: false });

  const key = cacheKey("search", q);
  let all = await cacheGet<SearchResult[]>(admin, key);
  const cached = all !== null;

  if (!all) {
    const pages = await Promise.all(
      searchURLs(SETLISTFM_BASE, q).map(async (u) => ((await sfGet(u)) as SFSearchResponse | null)?.setlist ?? []),
    );
    const setlists = mergeSetlists(pages);
    const items = setlists.map(toIngestItem).filter((x): x is IngestItem => x !== null);

    const ids = new Map<string, { event_id: string; artist_id: string; venue_id: string | null }>();
    if (items.length) {
      const { data, error } = await admin.rpc("ingest_setlistfm", { payload: items });
      if (error) throw new HttpError(500, "ingest_failed");
      for (const r of data ?? []) ids.set(r.setlistfm_id, r);
    }

    all = [];
    for (const s of setlists) {
      const item = items.find((i) => i.setlistfm_id === s.id);
      const row = ids.get(s.id);
      if (!item || !row) continue;
      all.push({
        event_id: row.event_id,
        setlistfm_id: s.id,
        type: item.type,
        name: item.event_name,
        starts_on: item.event_date,
        artist: { id: row.artist_id, name: item.artist.name },
        venue: item.venue && row.venue_id
          ? { id: row.venue_id, name: item.venue.name, city: item.venue.city, region: item.venue.region, country: item.venue.country }
          : null,
        song_count: songCount(s),
      });
      // Pre-warm setlist cache so the detail screen never needs a second upstream call.
      if (songCount(s) > 0) {
        await cachePut(admin, `setlist:v1:${s.id}`, toSetlistPayload(s), SETLIST_TTL_SECONDS);
      }
    }
    await cachePut(admin, key, all, SEARCH_TTL_SECONDS);
  }

  return json({ results: filterAndSort(all, mode, todayUTC()), source: "setlistfm", cached });
}

async function handleSetlist(admin: SupabaseClient, user: SupabaseClient, body: { event_id?: string }) {
  if (!body.event_id) throw new HttpError(400, "event_id_required");
  // Read through the USER's client so RLS decides visibility.
  const { data: ev } = await user.from("events").select("external_ids").eq("id", body.event_id).maybeSingle();
  const sfid = ev?.external_ids?.setlistfm as string | undefined;
  if (!sfid) return json({ sets: [], url: null, attribution: null });

  const key = `setlist:v1:${sfid}`;
  const hit = await cacheGet<SetlistPayload>(admin, key);
  if (hit) return json(hit);

  const s = (await sfGet(`${SETLISTFM_BASE}/setlist/${encodeURIComponent(sfid)}`)) as SFSetlist | null;
  const payload = s ? toSetlistPayload(s) : { sets: [], url: null, attribution: "Setlist data from setlist.fm" };
  await cachePut(admin, key, payload, SETLIST_TTL_SECONDS);
  return json(payload);
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  try {
    const authHeader = req.headers.get("Authorization") ?? "";
    const url = env("SUPABASE_URL");
    const user = createClient(url, env("SUPABASE_ANON_KEY"), {
      global: { headers: { Authorization: authHeader } },
      auth: { persistSession: false },
    });
    const { data: auth } = await user.auth.getUser();
    if (!auth?.user) return json({ error: "unauthorized" }, 401);

    const admin = createClient(url, env("SUPABASE_SERVICE_ROLE_KEY"), { auth: { persistSession: false } });
    const body = await req.json().catch(() => ({}));
    const route = new URL(req.url).pathname.split("/").filter(Boolean).pop();

    switch (route) {
      case "search":
        return await handleSearch(admin, body);
      case "setlist":
        return await handleSetlist(admin, user, body);
      default:
        return json({ error: "not_found" }, 404);
    }
  } catch (e) {
    if (e instanceof HttpError) return json({ error: e.message }, e.status);
    console.error(e);
    return json({ error: "internal" }, 500);
  }
});
