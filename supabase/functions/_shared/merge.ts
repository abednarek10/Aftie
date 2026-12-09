// Cross-source dedupe, ranking and /resolve scoring (ARCHITECTURE §4.2). Pure; tested in merge_test.ts.
//
// Two items are the same show when all three hold:
//   artist: same MBID, same Ticketmaster attraction id or same catalog id, or names Jaro-Winkler >= 0.92
//           (two different MBIDs always mean two different artists, however alike the names);
//   venue:  same catalog id or source venue id, or coordinates within 250 m, or venue names >= 0.9 in the same city;
//   date:   the same local day (festivals: overlapping day ranges).
// Two different ids from the SAME source (two setlists, two Ticketmaster events) are never merged: that is
// an early and a late show, or a source-side duplicate the review job should handle.

import type { ArtistRef, CatalogEvent } from "./catalog.ts";
import { distanceMeters, nameSimilarity, normalizeName, venueSimilarity } from "./normalize.ts";
import type { SearchMode } from "./setlistfm.ts";

const ARTIST_SIM = 0.92;
const VENUE_SIM = 0.9;
const VENUE_METERS = 250;

interface ArtistLike {
  id?: string | null;
  name: string;
  mbid?: string | null;
  ticketmaster_id?: string | null;
}

function artistsOf(e: CatalogEvent): ArtistLike[] {
  const out: ArtistLike[] = [];
  if (e.artist) out.push(e.artist);
  for (const a of e.lineup ?? []) if (!out.some((x) => x.id && x.id === a.id)) out.push(a);
  return out;
}

export function sameArtist(a: ArtistLike, b: ArtistLike): boolean {
  if (a.id && b.id && a.id === b.id) return true;
  if (a.mbid && b.mbid) return a.mbid.toLowerCase() === b.mbid.toLowerCase();
  if (a.ticketmaster_id && b.ticketmaster_id && a.ticketmaster_id === b.ticketmaster_id) return true;
  return nameSimilarity(a.name, b.name) >= ARTIST_SIM;
}

function sameCity(a: string | null | undefined, b: string | null | undefined): boolean {
  if (!a || !b) return true; // unknown on one side: let the venue name decide
  return normalizeName(a) === normalizeName(b) || nameSimilarity(a, b) >= 0.9;
}

export function sameVenue(a: CatalogEvent["venue"], b: CatalogEvent["venue"]): boolean {
  if (!a || !b) return false;
  if (a.id === b.id) return true;
  if (a.ticketmaster_id && a.ticketmaster_id === b.ticketmaster_id) return true;
  if (a.setlistfm_id && a.setlistfm_id === b.setlistfm_id) return true;
  if (a.lat !== null && a.lng !== null && b.lat !== null && b.lng !== null &&
      distanceMeters(a.lat, a.lng, b.lat, b.lng) <= VENUE_METERS) return true;
  return venueSimilarity(a.name, b.name) >= VENUE_SIM && sameCity(a.city, b.city);
}

function sameDay(a: CatalogEvent, b: CatalogEvent): boolean {
  if (a.starts_on === b.starts_on) return true;
  if (a.type === "festival" || b.type === "festival") {
    const aEnd = a.ends_on ?? a.starts_on;
    const bEnd = b.ends_on ?? b.starts_on;
    return a.starts_on <= bEnd && b.starts_on <= aEnd;
  }
  return false;
}

export function sameShow(a: CatalogEvent, b: CatalogEvent): boolean {
  if (a.event_id === b.event_id) return true;
  if (a.setlistfm_id && b.setlistfm_id) return a.setlistfm_id === b.setlistfm_id;
  if (a.ticketmaster_id && b.ticketmaster_id) return a.ticketmaster_id === b.ticketmaster_id;
  if (!sameDay(a, b)) return false;
  if (!sameVenue(a.venue, b.venue)) return false;
  const as = artistsOf(a);
  const bs = artistsOf(b);
  // headliners must agree; a shared support act alone doesn't make two shows one
  const ah = as[0];
  const bh = bs[0];
  if (!ah || !bh) return false;
  return sameArtist(ah, bh);
}

function fillArtist(a: ArtistRef | null, b: ArtistRef | null): ArtistRef | null {
  if (!a) return b;
  if (!b) return a;
  return { ...a, mbid: a.mbid ?? b.mbid, ticketmaster_id: a.ticketmaster_id ?? b.ticketmaster_id };
}

/**
 * Merge two items that are the same show. The row that has a setlist.fm id keeps its event_id (Stage 1
 * clients key on it and it carries the setlist); times, status, link and image come from Ticketmaster.
 */
export function mergeShows(a: CatalogEvent, b: CatalogEvent): CatalogEvent {
  const [base, other] = b.setlistfm_id && !a.setlistfm_id ? [b, a] : [a, b];
  const tm = base.ticketmaster_id ? base : other.ticketmaster_id ? other : base;
  const lineup = [...base.lineup];
  for (const x of other.lineup) {
    if (!lineup.some((y) => y.id === x.id || nameSimilarity(y.name, x.name) >= ARTIST_SIM)) {
      lineup.push({ ...x, billing_order: lineup.length });
    }
  }
  const venue = base.venue && other.venue
    ? {
      ...base.venue,
      lat: base.venue.lat ?? other.venue.lat,
      lng: base.venue.lng ?? other.venue.lng,
      timezone: base.venue.timezone ?? other.venue.timezone,
      setlistfm_id: base.venue.setlistfm_id ?? other.venue.setlistfm_id,
      ticketmaster_id: base.venue.ticketmaster_id ?? other.venue.ticketmaster_id,
    }
    : base.venue ?? other.venue;
  return {
    ...base,
    setlistfm_id: base.setlistfm_id ?? other.setlistfm_id,
    ticketmaster_id: base.ticketmaster_id ?? other.ticketmaster_id,
    type: base.type === "festival" || other.type === "festival" ? "festival" : "show",
    ends_on: base.ends_on ?? other.ends_on,
    starts_at: tm.starts_at ?? base.starts_at ?? other.starts_at,
    doors_at: tm.doors_at ?? base.doors_at ?? other.doors_at,
    status: tm.ticketmaster_id ? tm.status : base.status,
    sources: [...new Set([...base.sources, ...other.sources])].sort(),
    artist: fillArtist(base.artist, other.artist),
    lineup,
    venue,
    ticket_url: tm.ticket_url ?? base.ticket_url ?? other.ticket_url,
    image_url: tm.image_url ?? base.image_url ?? other.image_url,
    song_count: Math.max(base.song_count, other.song_count),
  };
}

/** Merge per-source lists into one list of distinct shows. Order: first appearance. */
export function dedupeEvents(lists: CatalogEvent[][]): CatalogEvent[] {
  const out: CatalogEvent[] = [];
  for (const list of lists) {
    for (const e of list) {
      const i = out.findIndex((x) => sameShow(x, e));
      if (i >= 0) out[i] = mergeShows(out[i], e);
      else out.push(e);
    }
  }
  return out;
}

/**
 * Server-side ranking (ARCHITECTURE §4.2): text match only, never personal history.
 *   1. the artist's name starts with the query;
 *   2. upcoming soonest first, then past newest first ("upcoming"/"past" filter to one side).
 */
export function rankEvents<T extends CatalogEvent>(rows: T[], mode: SearchMode, today: string, queryText = "", limit = 25): T[] {
  const q = normalizeName(queryText);
  const isUpcoming = (r: T) => (r.ends_on ?? r.starts_on) >= today;
  const filtered = rows.filter((r) => mode === "any" || (mode === "upcoming" ? isUpcoming(r) : !isUpcoming(r)));
  const prefix = (r: T) => (q && r.artist && normalizeName(r.artist.name).startsWith(q) ? 0 : 1);
  return filtered.sort((a, b) => {
    const p = prefix(a) - prefix(b);
    if (p) return p;
    const ua = isUpcoming(a);
    const ub = isUpcoming(b);
    if (ua !== ub) return ua ? -1 : 1;
    return ua ? a.starts_on.localeCompare(b.starts_on) : b.starts_on.localeCompare(a.starts_on);
  }).slice(0, limit);
}

// ---- /resolve scoring ----------------------------------------------------------------------
export interface ResolveTuple {
  artist?: string | null;
  venue?: string | null;
  city?: string | null;
  /** a source venue id the client already knows, e.g. {source: "ticketmaster", id: "KovZ9177hgV"} */
  venue_ext?: { source: string; id: string } | null;
  /** free text that starts with the artist's name (a ticket URL slug such as "radiohead manchester") */
  query?: string | null;
  day: string; // yyyy-MM-dd
}

/** "radiohead manchester" names Radiohead: the normalised query starts with the whole normalised name. */
function queryNamesArtist(query: string, name: string): boolean {
  const q = normalizeName(query);
  const n = normalizeName(name);
  return !!n && (q === n || q.startsWith(`${n} `));
}

export interface ScoredCandidate {
  event: CatalogEvent;
  artist_sim: number | null;
  venue_sim: number | null;
  date_sim: number;
  score: number;
}

const round2 = (n: number) => Math.round(n * 100) / 100;

function daysApart(a: string, b: string): number {
  return Math.abs(Math.round((Date.parse(`${a}T00:00:00Z`) - Date.parse(`${b}T00:00:00Z`)) / 86_400_000));
}

export function scoreCandidate(t: ResolveTuple, e: CatalogEvent): ScoredCandidate {
  const artistSim = t.artist
    ? Math.max(0, ...artistsOf(e).map((a) => nameSimilarity(t.artist, a.name)))
    : t.query
    ? (artistsOf(e).some((a) => queryNamesArtist(t.query!, a.name)) ? 1 : 0)
    : null;

  let venueSim: number | null = null;
  const ext = t.venue_ext;
  if (ext && e.venue && ((ext.source === "ticketmaster" && e.venue.ticketmaster_id === ext.id) ||
      (ext.source === "setlistfm" && e.venue.setlistfm_id === ext.id))) {
    venueSim = 1;
  } else if (t.venue) {
    venueSim = e.venue ? venueSimilarity(t.venue, e.venue.name) : 0;
    if (t.city && e.venue?.city && !sameCity(t.city, e.venue.city)) venueSim = Math.min(venueSim, 0.5);
  }

  const end = e.ends_on ?? e.starts_on;
  const inRange = t.day >= e.starts_on && t.day <= end;
  const apart = inRange ? 0 : Math.min(daysApart(t.day, e.starts_on), daysApart(t.day, end));
  const dateSim = apart === 0 ? 1 : apart === 1 ? 0.5 : 0;

  const score = (artistSim ?? 0) * 0.5 + (venueSim ?? 0) * 0.3 + dateSim * 0.2;
  return {
    event: e,
    artist_sim: artistSim === null ? null : round2(artistSim),
    venue_sim: venueSim === null ? null : round2(venueSim),
    date_sim: dateSim,
    score: round2(score),
  };
}

/** A candidate is offered only when the date is within a day and the name evidence is strong. */
export function isPlausible(c: ScoredCandidate): boolean {
  if (c.date_sim === 0) return false;
  if (c.artist_sim !== null) return c.artist_sim >= 0.85 && (c.venue_sim === null || c.venue_sim >= 0.5 || c.date_sim === 1);
  return c.venue_sim !== null && c.venue_sim >= 0.85;
}

export function rankCandidates(t: ResolveTuple, events: CatalogEvent[], limit = 5): ScoredCandidate[] {
  const seen = new Set<string>();
  return events
    .filter((e) => !seen.has(e.event_id) && seen.add(e.event_id))
    .map((e) => scoreCandidate(t, e))
    .filter(isPlausible)
    .sort((a, b) => b.score - a.score || a.event.starts_on.localeCompare(b.event.starts_on))
    .slice(0, limit);
}
