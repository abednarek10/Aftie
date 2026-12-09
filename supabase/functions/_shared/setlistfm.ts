// Pure setlist.fm mapping + query logic. No Deno/Node-specific APIs here so it can be
// unit-tested under either runtime (see setlistfm_test.ts).

export type SearchMode = "upcoming" | "past" | "any";

// ---- setlist.fm wire types (subset) -----------------------------------------
export interface SFSong { name?: string; info?: string; cover?: { name?: string }; tape?: boolean }
export interface SFSet { name?: string; encore?: number; song?: SFSong[] }
export interface SFSetlist {
  id: string;
  eventDate: string; // dd-MM-yyyy
  url?: string;
  info?: string;
  artist: { mbid: string; name: string };
  venue?: {
    id?: string;
    name?: string;
    city?: {
      name?: string;
      state?: string;
      stateCode?: string;
      country?: { code?: string; name?: string };
      coords?: { lat?: number; long?: number };
    };
  };
  tour?: { name?: string };
  sets?: { set?: SFSet[] };
}
export interface SFSearchResponse { setlist?: SFSetlist[]; total?: number; page?: number; itemsPerPage?: number }

// ---- what we hand to ingest_setlistfm() -------------------------------------
export interface IngestItem {
  setlistfm_id: string;
  event_date: string; // yyyy-MM-dd
  event_name: string;
  type: "show" | "festival";
  tour: string | null;
  artist: { mbid: string; name: string };
  venue: {
    setlistfm_id: string;
    name: string;
    city: string | null;
    region: string | null;
    country: string | null;
    lat: number | null;
    lng: number | null;
  } | null;
}

// ---- what the app receives ---------------------------------------------------
export interface SearchResult {
  event_id: string;
  setlistfm_id: string;
  type: "show" | "festival";
  name: string;
  starts_on: string;
  artist: { id: string; name: string };
  venue: { id: string; name: string; city: string | null; region: string | null; country: string | null } | null;
  song_count: number;
}

export interface SetlistPayload {
  sets: { name: string | null; encore: boolean; songs: { name: string; info: string | null; cover: string | null }[] }[];
  url: string | null;
  attribution: string;
}

export interface ParsedQuery { text: string; year: number | null; festivalish: boolean }

const FESTIVAL_HINT = /\b(fest|festival|fests|weekend|open\s*air|fair)\b/i;

/** "radiohead 2017" → { text: "radiohead", year: 2017 } */
export function parseQuery(raw: string): ParsedQuery {
  const cleaned = raw.normalize("NFKC").replace(/\s+/g, " ").trim().slice(0, 120);
  let year: number | null = null;
  const text = cleaned
    .replace(/\b(19[5-9]\d|20\d\d|2100)\b/, (m) => {
      year = Number(m);
      return "";
    })
    .replace(/\s+/g, " ")
    .trim();
  return { text, year, festivalish: FESTIVAL_HINT.test(cleaned) };
}

export function cacheKey(kind: string, q: ParsedQuery): string {
  return `${kind}:v1:${q.text.toLowerCase()}|${q.year ?? ""}`;
}

/** dd-MM-yyyy → yyyy-MM-dd (null if malformed) */
export function toISODate(eventDate: string): string | null {
  const m = /^(\d{2})-(\d{2})-(\d{4})$/.exec(eventDate ?? "");
  if (!m) return null;
  return `${m[3]}-${m[2]}-${m[1]}`;
}

export function inferType(s: SFSetlist): "show" | "festival" {
  const hay = `${s.tour?.name ?? ""} ${s.venue?.name ?? ""} ${s.info ?? ""}`;
  return /\bfestival\b/i.test(hay) ? "festival" : "show";
}

export function toIngestItem(s: SFSetlist): IngestItem | null {
  const date = toISODate(s.eventDate);
  if (!date || !s.id || !s.artist?.mbid || !s.artist?.name) return null;
  const type = inferType(s);
  const city = s.venue?.city;
  return {
    setlistfm_id: s.id,
    event_date: date,
    // For festivals the event's name is the festival (tour) name; for shows, the headliner.
    event_name: type === "festival" && s.tour?.name ? s.tour.name : s.artist.name,
    type,
    tour: s.tour?.name ?? null,
    artist: { mbid: s.artist.mbid, name: s.artist.name },
    venue: s.venue?.id && s.venue?.name
      ? {
        setlistfm_id: s.venue.id,
        name: s.venue.name,
        city: city?.name ?? null,
        region: city?.state ?? null,
        country: city?.country?.name ?? null,
        lat: city?.coords?.lat ?? null,
        lng: city?.coords?.long ?? null,
      }
      : null,
  };
}

export function songCount(s: SFSetlist): number {
  return (s.sets?.set ?? []).reduce((n, set) => n + (set.song?.filter((x) => !x.tape).length ?? 0), 0);
}

export function toSetlistPayload(s: SFSetlist): SetlistPayload {
  return {
    sets: (s.sets?.set ?? []).map((set) => ({
      name: set.name ?? null,
      encore: (set.encore ?? 0) > 0,
      songs: (set.song ?? [])
        .filter((x) => !x.tape && x.name)
        .map((x) => ({ name: x.name!, info: x.info ?? null, cover: x.cover?.name ?? null })),
    })).filter((set) => set.songs.length > 0),
    url: s.url ?? null,
    attribution: "Setlist data from setlist.fm",
  };
}

/** Merge several result pages, drop dupes/malformed, keep order stable. */
export function mergeSetlists(pages: SFSetlist[][]): SFSetlist[] {
  const seen = new Set<string>();
  const out: SFSetlist[] = [];
  for (const page of pages) {
    for (const s of page) {
      if (!s?.id || seen.has(s.id) || !toISODate(s.eventDate) || !s.artist?.mbid) continue;
      seen.add(s.id);
      out.push(s);
    }
  }
  return out;
}

/** Filter by mode relative to `today` (yyyy-MM-dd) and sort: upcoming soonest-first, past newest-first. */
export function filterAndSort<T extends { starts_on: string }>(rows: T[], mode: SearchMode, today: string, limit = 25): T[] {
  const filtered = rows.filter((r) =>
    mode === "any" ? true : mode === "upcoming" ? r.starts_on >= today : r.starts_on < today
  );
  filtered.sort((a, b) =>
    mode === "upcoming" ? a.starts_on.localeCompare(b.starts_on) : b.starts_on.localeCompare(a.starts_on)
  );
  return filtered.slice(0, limit);
}

/**
 * setlist.fm search for one known night (/resolve): artist and/or venue (+ city) on a date.
 * Null when there is nothing to search by or the day isn't yyyy-MM-dd.
 */
export function resolveURL(
  base: string,
  t: { artist?: string | null; venue?: string | null; city?: string | null; day: string },
): string | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(t.day ?? "");
  if (!m || (!t.artist && !t.venue)) return null;
  const qs = new URLSearchParams();
  if (t.artist) qs.set("artistName", t.artist.slice(0, 120));
  else if (t.venue) {
    qs.set("venueName", t.venue.slice(0, 120));
    if (t.city) qs.set("cityName", t.city.slice(0, 120));
  }
  qs.set("date", `${m[3]}-${m[2]}-${m[1]}`);
  qs.set("p", "1");
  return `${base}/search/setlists?${qs.toString()}`;
}

/** Which setlist.fm search URLs to call for a query. Kept to ≤2 calls normally (setlist.fm allows ~2 req/s). */
export function searchURLs(base: string, q: ParsedQuery): string[] {
  const year = q.year ? `&year=${q.year}` : "";
  const enc = encodeURIComponent(q.text);
  const urls = [
    `${base}/search/setlists?artistName=${enc}${year}&p=1`,
    `${base}/search/setlists?venueName=${enc}${year}&p=1`,
  ];
  if (q.festivalish) urls.push(`${base}/search/setlists?tourName=${enc}${year}&p=1`);
  return urls;
}
