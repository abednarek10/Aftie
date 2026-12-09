// Parse a ticketing-site event URL into what /resolve-url can look up (ARCHITECTURE §4.1).
// Pure and offline: the URL itself is parsed; no page is fetched, so there is no SSRF surface, no
// robots.txt question and no HTML to store. Query strings and fragments are dropped before anything
// else (they carry tracking ids and sometimes personal data).
//
//   Ticketmaster  .../event/<id>                    -> a Discovery id to try + slug hints (artist, city, day)
//   Live Nation   /event/<discovery id>/<slug>      -> a Discovery id (Live Nation lists Ticketmaster inventory)
//   DICE          /event/<id>-<artist>-<dd><th>-<mon>-<venue...>-tickets -> hints (artist, day, venue)
//   AXS           /events/<id>/<artist>-tickets      -> hints (artist only; AXS has no public API)
// Anything else -> {status: "unresolved", reason: "unsupported_site"}.

export type Provider = "ticketmaster" | "livenation" | "dice" | "axs";

export interface ShowFacts {
  artist: string | null;
  venue: string | null;
  city: string | null;
  day: string | null; // yyyy-MM-dd
  /** free text from the slug when the artist can't be cut out of it (e.g. "radiohead manchester") */
  query: string | null;
}

export interface ParsedEventURL {
  ok: boolean;
  provider: Provider | null;
  /** ids the server can look up directly */
  refs: { source: "ticketmaster"; id: string }[];
  /** hints from the URL's slug, for a catalog/upstream match */
  facts: ShowFacts;
  /** why nothing could be extracted */
  reason?: "invalid_url" | "unsupported_site" | "not_an_event_page";
  /** canonical form: https, no query, no fragment (never logged) */
  url: string | null;
}

const EMPTY: ShowFacts = { artist: null, venue: null, city: null, day: null, query: null };

const MONTHS: Record<string, number> = {
  jan: 1, feb: 2, mar: 3, apr: 4, may: 5, jun: 6, jul: 7, aug: 8, sep: 9, sept: 9, oct: 10, nov: 11, dec: 12,
};

function pad(n: number): string {
  return String(n).padStart(2, "0");
}

function validDay(y: number, m: number, d: number): string | null {
  if (m < 1 || m > 12 || d < 1 || d > 31) return null;
  const dt = new Date(Date.UTC(y, m - 1, d));
  if (dt.getUTCFullYear() !== y || dt.getUTCMonth() !== m - 1 || dt.getUTCDate() !== d) return null;
  return `${y}-${pad(m)}-${pad(d)}`;
}

function words(slugPart: string): string {
  return slugPart.split("-").filter(Boolean).join(" ").trim();
}

function titleCase(s: string): string {
  return s.replace(/\b\p{L}/gu, (c) => c.toUpperCase());
}

/** Strip query + fragment; https only for the canonical form. */
export function canonicalURL(raw: string): URL | null {
  let u: URL;
  try {
    u = new URL(raw.trim());
  } catch {
    return null;
  }
  if (u.protocol !== "https:" && u.protocol !== "http:") return null;
  if (u.username || u.password) return null;
  u.protocol = "https:";
  u.search = "";
  u.hash = "";
  u.hostname = u.hostname.toLowerCase().replace(/^www\./, "").replace(/^m\./, "");
  u.port = "";
  return u;
}

const TM_HOST = /^(?:[a-z0-9-]+\.)?ticketmaster\.(?:com|ca|co\.uk|ie|com\.au|co\.nz|com\.mx|de|nl|be|es|fr|at|ch|dk|fi|no|se|pl|cz|ae|co\.za|it|com\.br)$/;
const LN_HOST = /^(?:[a-z0-9-]+\.)?livenation\.(?:com|co\.uk|ie|ca|com\.au|de|nl|fr|es|it|se|no|dk|fi|be|ch|at|pl)$/;
const DICE_HOST = /^dice\.fm$/;
const AXS_HOST = /^(?:[a-z0-9-]+\.)?axs\.(?:com|co\.uk|com\.au|de|se)$/;
const DISCOVERY_ID = /^[A-Za-z0-9_-]{6,40}$/;

/** The day at the end of a Ticketmaster slug. US/Canada slugs are MM-DD-YYYY, the rest DD-MM-YYYY. */
function tmSlugDay(slug: string, host: string): { day: string | null; rest: string } {
  const m = /-(\d{2})-(\d{2})-(\d{4})$/.exec(slug);
  if (!m) return { day: null, rest: slug };
  const a = Number(m[1]);
  const b = Number(m[2]);
  const y = Number(m[3]);
  const monthFirst = /ticketmaster\.(com|ca)$/.test(host);
  let day = monthFirst ? validDay(y, a, b) : validDay(y, b, a);
  if (!day) day = monthFirst ? validDay(y, b, a) : validDay(y, a, b); // unambiguous the other way round
  return { day, rest: slug.slice(0, m.index) };
}

// US slugs end "...-<city>-<state>"; we only take the artist reliably (the part before the city is not
// delimited). Words that commonly separate them:
const TM_SLUG_SPLIT = /-(?:tickets?|live|in)-/;

function parseTicketmaster(u: URL): ParsedEventURL {
  const parts = u.pathname.split("/").filter(Boolean);
  const i = parts.indexOf("event");
  if (i < 0 || !parts[i + 1]) {
    return { ok: false, provider: "ticketmaster", refs: [], facts: EMPTY, reason: "not_an_event_page", url: u.toString() };
  }
  const id = parts[i + 1];
  const slug = i > 0 ? parts[i - 1].toLowerCase() : "";
  const { day, rest } = tmSlugDay(slug, u.hostname);
  const artistPart = rest.split(TM_SLUG_SPLIT)[0];
  const split = !!artistPart && artistPart !== rest;
  return {
    ok: true,
    provider: "ticketmaster",
    refs: DISCOVERY_ID.test(id) ? [{ source: "ticketmaster", id }] : [],
    facts: {
      artist: split ? titleCase(words(artistPart)) : null,
      venue: null,
      city: null,
      day,
      query: !split && rest ? words(rest) : null,
    },
    url: u.toString(),
  };
}

function parseLiveNation(u: URL): ParsedEventURL {
  const parts = u.pathname.split("/").filter(Boolean);
  const i = parts.indexOf("event");
  const id = i >= 0 ? parts[i + 1] : undefined;
  if (!id || !DISCOVERY_ID.test(id)) {
    return { ok: false, provider: "livenation", refs: [], facts: EMPTY, reason: "not_an_event_page", url: u.toString() };
  }
  const slug = (parts[i + 2] ?? "").toLowerCase().replace(/-tickets?$/, "");
  return {
    ok: true,
    provider: "livenation",
    refs: [{ source: "ticketmaster", id }],
    facts: { ...EMPTY, artist: slug ? titleCase(words(slug)) : null },
    url: u.toString(),
  };
}

/** DICE: /event/<id>-<artist>-<1st|2nd|..>-<mon>-<venue and city>-tickets. The year is the next occurrence. */
function parseDice(u: URL, today: string): ParsedEventURL {
  const m = /^\/event\/([a-z0-9]+)-(.+)$/i.exec(u.pathname.replace(/\/+$/, ""));
  if (!m) return { ok: false, provider: "dice", refs: [], facts: EMPTY, reason: "not_an_event_page", url: u.toString() };
  const slug = m[2].toLowerCase().replace(/-tickets?$/, "");
  const d = /^(.*?)-(\d{1,2})(?:st|nd|rd|th)-([a-z]{3,4})(?:-(.*))?$/.exec(slug);
  if (!d || !MONTHS[d[3]]) {
    return { ok: true, provider: "dice", refs: [], facts: { ...EMPTY, artist: titleCase(words(slug)) || null }, url: u.toString() };
  }
  const month = MONTHS[d[3]];
  const dom = Number(d[2]);
  const ty = Number(today.slice(0, 4));
  let day = validDay(ty, month, dom);
  // DICE lists upcoming events; a day well in the past this year means next year
  if (day && day < addDaysISO(today, -7)) day = validDay(ty + 1, month, dom);
  return {
    ok: true,
    provider: "dice",
    refs: [],
    facts: { ...EMPTY, artist: titleCase(words(d[1])) || null, venue: d[4] ? titleCase(words(d[4])) : null, day },
    url: u.toString(),
  };
}

function parseAxs(u: URL): ParsedEventURL {
  const m = /^\/events\/(\d+)\/([^/]+)$/i.exec(u.pathname.replace(/\/+$/, ""));
  if (!m) return { ok: false, provider: "axs", refs: [], facts: EMPTY, reason: "not_an_event_page", url: u.toString() };
  const slug = m[2].toLowerCase().replace(/-tickets?$/, "");
  return { ok: true, provider: "axs", refs: [], facts: { ...EMPTY, artist: titleCase(words(slug)) || null }, url: u.toString() };
}

function addDaysISO(iso: string, n: number): string {
  const d = new Date(`${iso}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}

export function parseEventURL(raw: string, today: string): ParsedEventURL {
  if (typeof raw !== "string" || raw.length > 2048) {
    return { ok: false, provider: null, refs: [], facts: EMPTY, reason: "invalid_url", url: null };
  }
  const u = canonicalURL(raw);
  if (!u) return { ok: false, provider: null, refs: [], facts: EMPTY, reason: "invalid_url", url: null };
  const h = u.hostname;
  if (TM_HOST.test(h)) return parseTicketmaster(u);
  if (LN_HOST.test(h)) return parseLiveNation(u);
  if (DICE_HOST.test(h)) return parseDice(u, today);
  if (AXS_HOST.test(h)) return parseAxs(u);
  return { ok: false, provider: null, refs: [], facts: EMPTY, reason: "unsupported_site", url: u.toString() };
}
