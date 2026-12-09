// The catalog event shape the app receives (CatalogEventDTO, ARCHITECTURE §4.1), built from the
// server-side "card" that public.catalog_card() returns. Pure; no runtime-specific APIs.

export type EventStatus = "scheduled" | "postponed" | "rescheduled" | "cancelled";

/** What public.catalog_card(uuid) returns (shared catalog rows only). */
export interface CatalogCard {
  event_id: string;
  type: "show" | "festival";
  name: string;
  starts_on: string;
  ends_on: string | null;
  starts_at: string | null;
  doors_at: string | null;
  status: EventStatus;
  source: string;
  fetched_at: string | null;
  external_ids: Record<string, string | null>;
  ticket_url: string | null;
  image_url: string | null;
  venue: {
    id: string;
    name: string;
    city: string | null;
    region: string | null;
    country: string | null;
    lat: number | null;
    lng: number | null;
    timezone: string | null;
    external_ids: Record<string, string | null>;
  } | null;
  lineup: { id: string; name: string; billing_order: number; external_ids: Record<string, string | null> }[];
}

export interface ArtistRef {
  id: string;
  name: string;
  mbid: string | null;
  ticketmaster_id: string | null;
}

export interface VenueRef {
  id: string;
  name: string;
  city: string | null;
  region: string | null;
  country: string | null;
  lat: number | null;
  lng: number | null;
  timezone: string | null;
  setlistfm_id: string | null;
  ticketmaster_id: string | null;
}

/**
 * CatalogEventDTO. A superset of the Stage 1 SearchResultDTO
 * ({event_id, setlistfm_id, type, name, starts_on, artist{id,name}, venue{id,name,city,region,country}?, song_count}):
 * every Stage 1 field keeps its name and type; everything else is additive.
 */
export interface CatalogEvent {
  event_id: string;
  setlistfm_id: string | null;
  ticketmaster_id: string | null;
  type: "show" | "festival";
  name: string;
  starts_on: string;
  ends_on: string | null;
  starts_at: string | null;
  doors_at: string | null;
  status: EventStatus;
  /** where the row's core facts came from */
  source: string;
  /** every upstream that knows this show */
  sources: string[];
  artist: ArtistRef | null;
  lineup: { id: string; name: string; billing_order: number }[];
  venue: VenueRef | null;
  /** link out to buy (Ticketmaster's own page); never re-hosted */
  ticket_url: string | null;
  /** hot-linked image URL; the app must not cache or re-host it */
  image_url: string | null;
  song_count: number;
}

const UPSTREAMS = ["setlistfm", "ticketmaster"] as const;

export function cardToEvent(card: CatalogCard, opts: { headlinerId?: string | null; songCount?: number } = {}): CatalogEvent {
  const lineup = [...(card.lineup ?? [])].sort((a, b) => a.billing_order - b.billing_order || a.name.localeCompare(b.name));
  const head = (opts.headlinerId && lineup.find((a) => a.id === opts.headlinerId)) || lineup[0] || null;
  const ids = card.external_ids ?? {};
  const v = card.venue;
  return {
    event_id: card.event_id,
    setlistfm_id: ids.setlistfm ?? null,
    ticketmaster_id: ids.ticketmaster ?? null,
    type: card.type,
    name: card.name,
    starts_on: card.starts_on,
    ends_on: card.ends_on ?? null,
    starts_at: card.starts_at ?? null,
    doors_at: card.doors_at ?? null,
    status: card.status ?? "scheduled",
    source: card.source,
    sources: UPSTREAMS.filter((s) => !!ids[s]),
    artist: head
      ? {
        id: head.id,
        name: head.name,
        mbid: head.external_ids?.mbid ?? null,
        ticketmaster_id: head.external_ids?.ticketmaster ?? null,
      }
      : null,
    lineup: lineup.map((a) => ({ id: a.id, name: a.name, billing_order: a.billing_order })),
    venue: v
      ? {
        id: v.id,
        name: v.name,
        city: v.city,
        region: v.region,
        country: v.country,
        lat: v.lat,
        lng: v.lng,
        timezone: v.timezone,
        setlistfm_id: v.external_ids?.setlistfm ?? null,
        ticketmaster_id: v.external_ids?.ticketmaster ?? null,
      }
      : null,
    ticket_url: card.ticket_url ?? null,
    image_url: card.image_url ?? null,
    song_count: opts.songCount ?? 0,
  };
}

/** Stage 1 clients decode setlistfm_id and artist as non-optional; only rows that have both may reach them. */
export function isStage1Compatible(e: CatalogEvent): boolean {
  return typeof e.setlistfm_id === "string" && e.setlistfm_id.length > 0 && e.artist !== null;
}

/** Drop Ticketmaster-only content before a row is cached under a non-Ticketmaster key (DATA_MODEL §14). */
export function withoutLicensedContent(e: CatalogEvent): CatalogEvent {
  return { ...e, ticket_url: null, image_url: null };
}
