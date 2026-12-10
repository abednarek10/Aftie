// Pure Ticketmaster Discovery API v2 mapping + request building (ARCHITECTURE §4.2, DATA_MODEL §4.3/§14).
// No Deno/Node-specific APIs, so it is unit-tested under either runtime (see ticketmaster_test.ts).
//
// Licensing rules encoded here (Ticketmaster terms; DATA_MODEL "Ticketmaster rows are a cache"):
//   * only facts are kept: names, ids, local date, times, status, venue location;
//   * the image is a hot-link URL (https, from Ticketmaster's CDN) and is never downloaded or re-hosted;
//   * the ticket link is Ticketmaster's own event URL ("always link out to buy");
//   * provenance: every mapped row carries the Ticketmaster id; ingest stamps source + fetched_at.

export const TM_BASE = "https://app.ticketmaster.com/discovery/v2";
export const TM_ATTRIBUTION = "Event data from Ticketmaster";

// ---- Discovery v2 wire types (the subset we read) ---------------------------------------------
export interface TMImage { ratio?: string; url?: string; width?: number; height?: number; fallback?: boolean }
export interface TMDateTime {
  localDate?: string; // yyyy-MM-dd
  localTime?: string; // HH:mm:ss
  dateTime?: string; // ISO-8601 UTC instant
  dateTBD?: boolean;
  dateTBA?: boolean;
  timeTBA?: boolean;
  noSpecificTime?: boolean;
}
export interface TMClassification {
  primary?: boolean;
  segment?: { id?: string; name?: string };
  genre?: { id?: string; name?: string };
  subGenre?: { id?: string; name?: string };
  type?: { id?: string; name?: string };
  subType?: { id?: string; name?: string };
}
export interface TMVenue {
  id?: string;
  name?: string;
  timezone?: string;
  city?: { name?: string };
  state?: { name?: string; stateCode?: string };
  country?: { name?: string; countryCode?: string };
  location?: { latitude?: string | number; longitude?: string | number };
}
export interface TMAttraction {
  id?: string;
  name?: string;
  externalLinks?: { musicbrainz?: { id?: string }[] };
  classifications?: TMClassification[];
}
export interface TMEvent {
  id?: string;
  name?: string;
  type?: string;
  test?: boolean;
  url?: string;
  images?: TMImage[];
  dates?: {
    start?: TMDateTime;
    end?: TMDateTime;
    timezone?: string;
    status?: { code?: string };
    spanMultipleDays?: boolean;
  };
  doorsTimes?: TMDateTime;
  classifications?: TMClassification[];
  _embedded?: { venues?: TMVenue[]; attractions?: TMAttraction[] };
}
export interface TMSearchResponse {
  _embedded?: { events?: TMEvent[] };
  page?: { size?: number; totalElements?: number; totalPages?: number; number?: number };
}

// ---- what ingest_ticketmaster() takes (see the Stage 2 migration) ------------------------------
export interface TMIngestItem {
  tm_id: string;
  type: "show" | "festival";
  name: string;
  local_date: string;
  end_date: string | null;
  starts_at: string | null;
  doors_at: string | null;
  status: "scheduled" | "postponed" | "rescheduled" | "cancelled";
  ticket_url: string | null;
  image_url: string | null;
  venue: {
    tm_id: string;
    name: string;
    city: string | null;
    region: string | null;
    country: string | null;
    lat: number | null;
    lng: number | null;
    timezone: string | null;
  } | null;
  attractions: { tm_id: string; mbid: string | null; name: string }[];
}

const ISO_DAY = /^\d{4}-\d{2}-\d{2}$/;
const MBID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const IANA_TZ = /^[A-Za-z_]+(\/[A-Za-z0-9_+\-]+){0,2}$/;
const TM_ID = /^[A-Za-z0-9_\-]{1,64}$/;

// Ticketmaster names some countries differently from setlist.fm; use setlist.fm's names so the
// same venue reads the same whichever source created it.
const COUNTRY_NAMES: Record<string, string> = {
  GB: "United Kingdom",
  US: "United States",
  IE: "Ireland",
  NL: "Netherlands",
  CZ: "Czech Republic",
};

export function mapStatus(code: string | undefined): TMIngestItem["status"] {
  switch ((code ?? "").toLowerCase()) {
    case "cancelled":
    case "canceled":
      return "cancelled";
    case "postponed":
      return "postponed";
    case "rescheduled":
      return "rescheduled";
    default: // onsale, offsale, presale, unknown: it is still happening
      return "scheduled";
  }
}

/** https only, at most 1000 chars (matches the events.ticket_url / image_url CHECKs). */
export function safeHttpsURL(raw: string | undefined | null): string | null {
  if (!raw || raw.length > 1000) return null;
  try {
    const u = new URL(raw);
    return u.protocol === "https:" ? u.toString() : null;
  } catch {
    return null;
  }
}

/** Pick one hot-link image: a 16:9 non-fallback image closest to 640px wide. Never downloaded. */
export function pickImage(images: TMImage[] | undefined): string | null {
  const usable = (images ?? []).filter((i) => safeHttpsURL(i.url));
  if (!usable.length) return null;
  const score = (i: TMImage) =>
    (i.ratio === "16_9" ? 0 : 10_000) + (i.fallback ? 5_000 : 0) + Math.abs((i.width ?? 0) - 640);
  return safeHttpsURL([...usable].sort((a, b) => score(a) - score(b))[0].url);
}

function toNumber(v: string | number | undefined): number | null {
  if (v === undefined || v === null || v === "") return null;
  const n = typeof v === "number" ? v : Number(v);
  return Number.isFinite(n) ? n : null;
}

/** An absolute instant, only when Ticketmaster actually knows the time. */
function instant(d: TMDateTime | undefined): string | null {
  if (!d?.dateTime || d.timeTBA || d.noSpecificTime || d.dateTBA || d.dateTBD) return null;
  const t = Date.parse(d.dateTime);
  return Number.isFinite(t) ? new Date(t).toISOString() : null;
}

function dayDiff(isoA: string, isoB: string): number {
  return Math.round((Date.parse(`${isoA}T00:00:00Z`) - Date.parse(`${isoB}T00:00:00Z`)) / 86_400_000);
}

const FESTIVAL_WORDS = /\b(festival|fest)\b/i;

export function isFestival(e: TMEvent): boolean {
  if (FESTIVAL_WORDS.test(e.name ?? "")) return true;
  const cls = e.classifications ?? [];
  return cls.some((c) => [c.type?.name, c.subType?.name, c.genre?.name, c.subGenre?.name].some((n) => /festival/i.test(n ?? "")));
}

// Ticketmaster lists products alongside shows: multi-night bundles, parking, upgrades, hotel
// and shuttle packages. They are never a show a fan attends, so they must not become catalog facts.
const PRODUCT_WORDS = new RegExp(
  [
    String.raw`\b\d+\s*-?\s*(day|night|show)\s+(ticket|pass|package|bundle)\b`,
    String.raw`\bcannot\s+split\b`,
    String.raw`\bvalid\s+(all|for\s+all)\b`,
    String.raw`\b(ticket|hotel|travel|vip|camping|shuttle|bus|locker|parking)\s+(package|packages|pass|passes|upgrade|add-?on)\b`,
    String.raw`^\s*(parking|premium\s+parking|vip\s+upgrade|upgrade|add-?on|shuttle|locker)\s*[:\-–]`,
    String.raw`\b(parking|upsell)\s*$`,
  ].join("|"),
  "i",
);

/** True for bundles, parking, upgrades and other non-show listings. */
export function isTicketProduct(e: TMEvent): boolean {
  if (PRODUCT_WORDS.test(e.name ?? "")) return true;
  return (e.classifications ?? []).some((c) =>
    [c.subType?.name, c.type?.name].some((n) => /^(parking|upsell|add-?on|merchandise|hotel|transportation)$/i.test(n ?? ""))
  );
}

/** Discovery event -> ingest item. Null when it can't become a catalog fact (test events, no date, bad id). */
export function toTMIngestItem(e: TMEvent): TMIngestItem | null {
  if (!e?.id || !TM_ID.test(e.id) || e.test || isTicketProduct(e)) return null;
  const start = e.dates?.start;
  const localDate = start?.localDate;
  if (!localDate || !ISO_DAY.test(localDate) || start?.dateTBD || start?.dateTBA) return null;
  const name = (e.name ?? "").trim().slice(0, 200);
  if (!name) return null;

  let endDate: string | null = null;
  const endLocal = e.dates?.end?.localDate;
  if (endLocal && ISO_DAY.test(endLocal) && endLocal > localDate) endDate = endLocal;

  // The schema rejects a start instant more than a day from the show day (a parsing bug, not a fact).
  let startsAt = instant(start);
  if (startsAt) {
    const maxDay = endDate ?? localDate;
    const utcDay = startsAt.slice(0, 10);
    if (dayDiff(utcDay, localDate) < -1 || dayDiff(utcDay, maxDay) > 1) startsAt = null;
  }
  let doorsAt = instant(e.doorsTimes);
  if (doorsAt && startsAt && doorsAt > startsAt) doorsAt = null; // schema: doors_at <= starts_at
  if (doorsAt && Math.abs(dayDiff(doorsAt.slice(0, 10), localDate)) > 1) doorsAt = null;

  const v = e._embedded?.venues?.[0];
  const venue = v?.id && TM_ID.test(v.id) && v.name
    ? {
      tm_id: v.id,
      name: v.name.trim().slice(0, 200),
      city: v.city?.name?.trim().slice(0, 120) || null,
      region: v.state?.name?.trim().slice(0, 120) || null,
      country: (v.country?.countryCode && COUNTRY_NAMES[v.country.countryCode.toUpperCase()]) ||
        v.country?.name?.trim().slice(0, 120) || null,
      lat: toNumber(v.location?.latitude),
      lng: toNumber(v.location?.longitude),
      timezone: (v.timezone ?? e.dates?.timezone) && IANA_TZ.test(v.timezone ?? e.dates?.timezone ?? "")
        ? (v.timezone ?? e.dates?.timezone)!
        : null,
    }
    : null;

  const seen = new Set<string>();
  const attractions: TMIngestItem["attractions"] = [];
  for (const a of e._embedded?.attractions ?? []) {
    if (!a?.id || !TM_ID.test(a.id) || !a.name?.trim() || seen.has(a.id)) continue;
    seen.add(a.id);
    const mbid = a.externalLinks?.musicbrainz?.find((m) => m.id && MBID.test(m.id))?.id?.toLowerCase() ?? null;
    attractions.push({ tm_id: a.id, mbid, name: a.name.trim().slice(0, 200) });
  }

  return {
    tm_id: e.id,
    type: isFestival(e) || !!endDate ? "festival" : "show",
    name,
    local_date: localDate,
    end_date: endDate,
    starts_at: startsAt,
    doors_at: doorsAt,
    status: mapStatus(e.dates?.status?.code),
    ticket_url: safeHttpsURL(e.url),
    image_url: pickImage(e.images),
    venue,
    attractions,
  };
}

/** All usable events of a search response, de-duplicated by Ticketmaster id, order kept. */
export function mapSearchResponse(res: TMSearchResponse | null | undefined): TMIngestItem[] {
  const seen = new Set<string>();
  const out: TMIngestItem[] = [];
  for (const e of res?._embedded?.events ?? []) {
    const item = toTMIngestItem(e);
    if (!item || seen.has(item.tm_id)) continue;
    seen.add(item.tm_id);
    out.push(item);
  }
  return out;
}

// ---- request building (the api key is added by the caller and never logged) ------------------
/** Ticketmaster wants instants as yyyy-MM-ddTHH:mm:ssZ (no milliseconds). */
export function tmInstant(d: Date): string {
  return d.toISOString().replace(/\.\d{3}Z$/, "Z");
}

function addDays(isoDay: string, n: number): string {
  const d = new Date(`${isoDay}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}

export interface TMSearchParams {
  keyword?: string;
  attractionId?: string;
  venueId?: string;
  /** inclusive local-ish day window (padded by a day each side for timezones) */
  fromDay?: string;
  toDay?: string;
  countryCode?: string;
  size?: number;
}

/** events.json search URL without the apikey parameter. */
export function searchURL(base: string, p: TMSearchParams): string {
  const qs = new URLSearchParams();
  if (p.keyword) qs.set("keyword", p.keyword.slice(0, 120));
  if (p.attractionId && TM_ID.test(p.attractionId)) qs.set("attractionId", p.attractionId);
  if (p.venueId && TM_ID.test(p.venueId)) qs.set("venueId", p.venueId);
  qs.set("classificationName", "music");
  if (p.fromDay && ISO_DAY.test(p.fromDay)) qs.set("startDateTime", `${addDays(p.fromDay, -1)}T00:00:00Z`);
  if (p.toDay && ISO_DAY.test(p.toDay)) qs.set("endDateTime", `${addDays(p.toDay, 1)}T23:59:59Z`);
  if (p.countryCode && /^[A-Za-z]{2}$/.test(p.countryCode)) qs.set("countryCode", p.countryCode.toUpperCase());
  qs.set("size", String(Math.min(Math.max(p.size ?? 50, 1), 100)));
  qs.set("sort", "date,asc");
  return `${base}/events.json?${qs.toString()}`;
}

/** events/{id}.json URL without the apikey parameter; null for an id that can't be a TM id. */
export function eventURL(base: string, id: string): string | null {
  return TM_ID.test(id) ? `${base}/events/${encodeURIComponent(id)}.json` : null;
}

/** Search window for a free-text query: upcoming only; a past year means "don't ask Ticketmaster". */
export function searchWindow(today: string, year: number | null): { fromDay: string; toDay?: string } | null {
  const thisYear = Number(today.slice(0, 4));
  if (year === null) return { fromDay: today };
  if (year < thisYear) return null;
  return { fromDay: year === thisYear ? today : `${year}-01-01`, toDay: `${year}-12-31` };
}

/** Adds the key to a URL built above. Kept separate so the key never appears in anything we log. */
export function withKey(url: string, apiKey: string): string {
  return `${url}${url.includes("?") ? "&" : "?"}apikey=${encodeURIComponent(apiKey)}`;
}
