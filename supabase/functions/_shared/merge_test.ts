// Runs under Deno (`deno test supabase/functions/_shared/`) or Node 22+ (`node --experimental-strip-types --test`).
import { test } from "node:test";
import assert from "node:assert/strict";
import { type CatalogCard, type CatalogEvent, cardToEvent, isStage1Compatible, withoutLicensedContent } from "./catalog.ts";
import { dedupeEvents, isPlausible, mergeShows, rankCandidates, rankEvents, sameShow, scoreCandidate } from "./merge.ts";

let seq = 0;
type Over = Omit<Partial<CatalogEvent>, "artist" | "venue"> & {
  artist?: Partial<NonNullable<CatalogEvent["artist"]>> | null;
  venue?: Partial<NonNullable<CatalogEvent["venue"]>> | null;
};
function ev(o: Over = {}): CatalogEvent {
  seq++;
  const artist = o.artist === null ? null : { id: `a${seq}`, name: "Radiohead", mbid: null, ticketmaster_id: null, ...(o.artist ?? {}) };
  const venue = o.venue === null ? null : {
    id: `v${seq}`, name: "Heaton Park", city: "Manchester", region: null, country: "United Kingdom",
    lat: null, lng: null, timezone: null, setlistfm_id: null, ticketmaster_id: null, ...(o.venue ?? {}),
  };
  const { artist: _a, venue: _v, ...rest } = o;
  return {
    event_id: `e${seq}`, setlistfm_id: null, ticketmaster_id: null, type: "show", name: "Radiohead",
    starts_on: "2017-07-01", ends_on: null, starts_at: null, doors_at: null, status: "scheduled",
    source: "setlistfm", sources: [], lineup: artist ? [{ id: artist.id, name: artist.name, billing_order: 0 }] : [],
    ticket_url: null, image_url: null, song_count: 0,
    ...rest, artist, venue,
  };
}

const sf = (o: Over = {}) => ev({ setlistfm_id: `sf${seq + 1}`, sources: ["setlistfm"], source: "setlistfm", ...o });
const tm = (o: Over = {}) => ev({ ticketmaster_id: `tm${seq + 1}`, sources: ["ticketmaster"], source: "ticketmaster", ...o });

const RH_MBID = "a74b1b7f-71a5-4011-9441-d0b5e4122711";

// ---- must merge ---------------------------------------------------------------------------
const mustMerge: [string, CatalogEvent, CatalogEvent][] = [
  ["same catalog event id", ev({ event_id: "same" }), ev({ event_id: "same", name: "other" })],
  ["setlist.fm and Ticketmaster rows for the same night", sf(), tm()],
  ["same MBID, differently spelt names", sf({ artist: { name: "Radiohead", mbid: RH_MBID } }), tm({ artist: { name: "Radiohead (UK)", mbid: RH_MBID } })],
  ["same Ticketmaster attraction id", sf({ artist: { name: "RH", ticketmaster_id: "K8v1" } }), tm({ artist: { name: "Radiohead", ticketmaster_id: "K8v1" } })],
  ["leading 'The'", sf({ artist: { name: "The Rolling Stones" } }), tm({ artist: { name: "Rolling Stones" } })],
  ["diacritics", sf({ artist: { name: "Sigur Rós" } }), tm({ artist: { name: "Sigur Ros" } })],
  ["'+' vs 'and'", sf({ artist: { name: "Florence + the Machine" } }), tm({ artist: { name: "Florence and the Machine" } })],
  ["a typo in the artist name", sf({ artist: { name: "Radiohead" } }), tm({ artist: { name: "Radiohed" } })],
  ["venue names in a different word order", sf({ venue: { name: "O2 Academy Brixton", city: "London" } }), tm({ venue: { name: "Brixton O2 Academy", city: "London" } })],
  ["venue name with noise words", sf({ venue: { name: "The O2 Arena", city: "London" } }), tm({ venue: { name: "O2", city: "London" } })],
  ["venues within 250 m with different names",
    sf({ venue: { name: "Wembley Stadium", lat: 51.5560, lng: -0.2795 } }),
    tm({ venue: { name: "Wembley Stadium connected by EE", lat: 51.5555, lng: -0.2797 } })],
  ["same Ticketmaster venue id, different names", sf({ venue: { name: "Manchester Arena", ticketmaster_id: "KovZ1" } }), tm({ venue: { name: "AO Arena", ticketmaster_id: "KovZ1" } })],
  ["same setlist.fm venue id", sf({ venue: { name: "Hammersmith Odeon", setlistfm_id: "3bd6bc5c" } }), tm({ venue: { name: "Eventim Apollo", setlistfm_id: "3bd6bc5c" } })],
  ["city unknown on one side", sf({ venue: { name: "Red Rocks Amphitheatre", city: "Morrison" } }), tm({ venue: { name: "Red Rocks Amphitheatre", city: null } })],
  ["the same setlist.fm id", ev({ setlistfm_id: "63de4613", starts_on: "2017-07-01" }), ev({ setlistfm_id: "63de4613", starts_on: "2017-07-02", artist: { name: "x" } })],
  ["the same Ticketmaster id", ev({ ticketmaster_id: "G5v1" }), ev({ ticketmaster_id: "G5v1", artist: { name: "x" } })],
  ["a festival day inside a multi-day festival",
    tm({ type: "festival", starts_on: "2027-06-23", ends_on: "2027-06-27", artist: { name: "Glastonbury Festival" }, venue: { name: "Worthy Farm", city: "Pilton" } }),
    sf({ type: "festival", starts_on: "2027-06-24", artist: { name: "Glastonbury Festival" }, venue: { name: "Worthy Farm", city: "Pilton" } })],
  ["case and punctuation", sf({ artist: { name: "AC/DC" } }), tm({ artist: { name: "ac-dc" } })],
];

// ---- must NOT merge ------------------------------------------------------------------------
const mustNotMerge: [string, CatalogEvent, CatalogEvent][] = [
  ["same artist and venue, next day", sf(), tm({ starts_on: "2017-07-02" })],
  ["same artist and day, a different city", sf({ venue: { name: "O2 Academy", city: "Bristol" } }), tm({ venue: { name: "O2 Academy", city: "Leeds" } })],
  ["different headliners at the same venue and day", sf({ artist: { name: "Radiohead" } }), tm({ artist: { name: "Arctic Monkeys" } })],
  ["two artists sharing a name but not an MBID",
    sf({ artist: { name: "Nirvana", mbid: "9282c8b4-ca0b-4c6b-b7e3-4f7762dfc4d6" } }),
    tm({ artist: { name: "Nirvana", mbid: "5b11f4ce-a62d-471e-81fc-a69a8278c7da" } })],
  ["two setlists the same night (early and late show)", ev({ setlistfm_id: "early" }), ev({ setlistfm_id: "late" })],
  ["two Ticketmaster events the same night (matinee)", ev({ ticketmaster_id: "G5v-matinee" }), ev({ ticketmaster_id: "G5v-evening" })],
  ["venues 2 km apart with different names",
    sf({ venue: { name: "Albert Hall", city: "Manchester", lat: 53.4776, lng: -2.2475 } }),
    tm({ venue: { name: "Co-op Live", city: "Manchester", lat: 53.4831, lng: -2.2001 } })],
  ["similar but different artist names", sf({ artist: { name: "Radiohead" } }), tm({ artist: { name: "Portishead" } })],
  ["venue unknown on one side", sf(), tm({ venue: null })],
  ["a shared support act, different headliners",
    (() => { const x = sf({ artist: { id: "h1", name: "Phoebe Bridgers" } }); x.lineup.push({ id: "s1", name: "Muna", billing_order: 1 }); return x; })(),
    (() => { const x = tm({ artist: { id: "h2", name: "boygenius" } }); x.lineup.push({ id: "s1", name: "Muna", billing_order: 1 }); return x; })()],
  ["festival editions that don't overlap",
    tm({ type: "festival", starts_on: "2027-06-23", ends_on: "2027-06-27", artist: { name: "Glastonbury" }, venue: { name: "Worthy Farm" } }),
    sf({ type: "festival", starts_on: "2026-06-24", ends_on: "2026-06-28", artist: { name: "Glastonbury" }, venue: { name: "Worthy Farm" } })],
  ["no headliner on one side", sf(), tm({ artist: null })],
];

test(`${mustMerge.length} must-merge pairs merge (in both orders)`, () => {
  for (const [name, a, b] of mustMerge) {
    assert.ok(sameShow(a, b), `should merge: ${name}`);
    assert.ok(sameShow(b, a), `should merge (reversed): ${name}`);
  }
});

test(`${mustNotMerge.length} must-not-merge pairs stay apart (in both orders)`, () => {
  for (const [name, a, b] of mustNotMerge) {
    assert.ok(!sameShow(a, b), `should NOT merge: ${name}`);
    assert.ok(!sameShow(b, a), `should NOT merge (reversed): ${name}`);
  }
});

test("at least 20 merge pairs are covered", () => assert.ok(mustMerge.length + mustNotMerge.length >= 20));

test("mergeShows: setlist.fm keeps the id and setlist, Ticketmaster brings times, link and image", () => {
  const a = tm({
    starts_on: "2027-06-01", starts_at: "2027-06-01T19:00:00Z", doors_at: "2027-06-01T17:30:00Z", status: "rescheduled",
    ticket_url: "https://www.ticketmaster.co.uk/x", image_url: "https://s1.ticketm.net/x.jpg",
    artist: { name: "Radiohead", ticketmaster_id: "K8v1" },
    venue: { name: "Co-op Live", lat: 53.48, lng: -2.2, timezone: "Europe/London", ticketmaster_id: "KovZ1" },
  });
  a.lineup.push({ id: "opener", name: "Support Act", billing_order: 1 });
  const b = sf({ starts_on: "2027-06-01", song_count: 24, artist: { name: "Radiohead", mbid: RH_MBID }, venue: { name: "Co-op Live", setlistfm_id: "sfv" } });
  const m = mergeShows(a, b);
  assert.equal(m.event_id, b.event_id);
  assert.equal(m.setlistfm_id, b.setlistfm_id);
  assert.equal(m.ticketmaster_id, a.ticketmaster_id);
  assert.equal(m.starts_at, "2027-06-01T19:00:00Z");
  assert.equal(m.doors_at, "2027-06-01T17:30:00Z");
  assert.equal(m.status, "rescheduled");
  assert.equal(m.ticket_url, "https://www.ticketmaster.co.uk/x");
  assert.equal(m.image_url, "https://s1.ticketm.net/x.jpg");
  assert.deepEqual(m.sources, ["setlistfm", "ticketmaster"]);
  assert.equal(m.song_count, 24);
  assert.deepEqual(m.artist, { id: b.artist!.id, name: "Radiohead", mbid: RH_MBID, ticketmaster_id: "K8v1" });
  assert.deepEqual(m.lineup.map((x) => x.name), ["Radiohead", "Support Act"]);
  assert.equal(m.venue?.timezone, "Europe/London");
  assert.equal(m.venue?.ticketmaster_id, "KovZ1");
  assert.equal(m.venue?.setlistfm_id, "sfv");
  assert.ok(isStage1Compatible(m), "the merged row is still a valid Stage 1 search result");
});

test("dedupeEvents merges across sources and keeps distinct shows", () => {
  const sfList = [sf({ starts_on: "2017-07-01" }), sf({ starts_on: "2016-05-20" })];
  const tmList = [tm({ starts_on: "2017-07-01" }), tm({ starts_on: "2027-06-01" })];
  const out = dedupeEvents([tmList, sfList]);
  assert.equal(out.length, 3);
  const merged = out.find((e) => e.starts_on === "2017-07-01")!;
  assert.deepEqual(merged.sources, ["setlistfm", "ticketmaster"]);
  assert.equal(merged.event_id, sfList[0].event_id);
});

test("rankEvents: artist-prefix matches first, upcoming soonest then past newest; mode filters", () => {
  const today = "2026-12-09";
  const rows = [
    ev({ starts_on: "2015-01-01", artist: { name: "Radiohead" } }),
    ev({ starts_on: "2027-03-01", artist: { name: "Radiohead" } }),
    ev({ starts_on: "2026-12-20", artist: { name: "Radiohead" } }),
    ev({ starts_on: "2020-01-01", artist: { name: "Radiohead" } }),
    ev({ starts_on: "2026-12-10", artist: { name: "Thom Yorke" } }),
  ];
  assert.deepEqual(rankEvents(rows, "any", today, "radio").map((r) => r.starts_on),
    ["2026-12-20", "2027-03-01", "2020-01-01", "2015-01-01", "2026-12-10"]);
  assert.deepEqual(rankEvents(rows, "upcoming", today).map((r) => r.starts_on), ["2026-12-10", "2026-12-20", "2027-03-01"]);
  assert.deepEqual(rankEvents(rows, "past", today).map((r) => r.starts_on), ["2020-01-01", "2015-01-01"]);
  assert.equal(rankEvents(rows, "any", today, "", 2).length, 2);
  const fest = ev({ type: "festival", starts_on: "2026-12-08", ends_on: "2026-12-10" });
  assert.equal(rankEvents([fest], "upcoming", today).length, 1, "a festival still running counts as upcoming");
});

test("scoreCandidate / rankCandidates for /resolve", () => {
  const coop = tm({ starts_on: "2027-06-01", artist: { name: "Radiohead" }, venue: { name: "Co-op Live", city: "Manchester", ticketmaster_id: "KovZ1" } });
  const other = tm({ starts_on: "2027-06-02", artist: { name: "Radiohead" }, venue: { name: "Hampden Park", city: "Glasgow" } });
  const wrong = tm({ starts_on: "2027-06-01", artist: { name: "Portishead" }, venue: { name: "Co-op Live", city: "Manchester" } });

  const s = scoreCandidate({ artist: "radiohead", venue: "Co-op Live Arena", city: "Manchester", day: "2027-06-01" }, coop);
  assert.deepEqual([s.artist_sim, s.venue_sim, s.date_sim], [1, 1, 1]);
  assert.equal(scoreCandidate({ venue_ext: { source: "ticketmaster", id: "KovZ1" }, day: "2027-06-01" }, coop).venue_sim, 1);
  assert.equal(scoreCandidate({ artist: "Radiohead", day: "2027-06-03" }, coop).date_sim, 0);
  assert.equal(scoreCandidate({ artist: "Radiohead", day: "2027-06-02" }, coop).date_sim, 0.5);
  assert.equal(scoreCandidate({ venue: "Co-op Live", city: "Leeds", day: "2027-06-01" }, coop).venue_sim, 0.5, "a different city caps the venue score");

  const ranked = rankCandidates({ artist: "Radiohead", venue: "Co-op Live", day: "2027-06-01" }, [other, wrong, coop, coop]);
  assert.deepEqual(ranked.map((c) => c.event.event_id), [coop.event_id], "one match: the wrong artist and the wrong city/day are not offered");
  assert.deepEqual(rankCandidates({ artist: "Radiohead", day: "2027-06-01" }, [other, coop]).map((c) => c.event.event_id),
    [coop.event_id, other.event_id], "without a venue, the next-day show is offered after the exact day");
  assert.ok(!isPlausible(scoreCandidate({ day: "2027-06-01" }, coop)), "a date alone is not evidence");
  assert.ok(isPlausible(scoreCandidate({ venue: "Co-op Live", day: "2027-06-01" }, coop)), "venue + day is enough without an artist");
  assert.equal(scoreCandidate({ query: "radiohead manchester", day: "2027-06-01" }, coop).artist_sim, 1, "a URL slug that starts with the artist");
  assert.equal(scoreCandidate({ query: "radioheadache tour", day: "2027-06-01" }, coop).artist_sim, 0, "whole words only");
});

test("cardToEvent builds the DTO from a catalog card", () => {
  const card: CatalogCard = {
    event_id: "e1", type: "show", name: "Radiohead", starts_on: "2027-06-01", ends_on: null,
    starts_at: "2027-06-01T19:00:00+00:00", doors_at: null, status: "scheduled", source: "ticketmaster", fetched_at: null,
    external_ids: { ticketmaster: "G5v1", setlistfm: null },
    ticket_url: "https://www.ticketmaster.co.uk/x", image_url: "https://s1.ticketm.net/x.jpg",
    venue: { id: "v1", name: "Co-op Live", city: "Manchester", region: null, country: "United Kingdom", lat: 53.48, lng: -2.2, timezone: "Europe/London", external_ids: { ticketmaster: "KovZ1" } },
    lineup: [
      { id: "a2", name: "Support Act", billing_order: 1, external_ids: {} },
      { id: "a1", name: "Radiohead", billing_order: 0, external_ids: { mbid: RH_MBID, ticketmaster: "K8v1" } },
    ],
  };
  const e = cardToEvent(card);
  assert.deepEqual(e.artist, { id: "a1", name: "Radiohead", mbid: RH_MBID, ticketmaster_id: "K8v1" });
  assert.deepEqual(e.lineup.map((x) => x.id), ["a1", "a2"]);
  assert.deepEqual(e.sources, ["ticketmaster"]);
  assert.equal(e.setlistfm_id, null);
  assert.equal(e.venue?.ticketmaster_id, "KovZ1");
  assert.ok(!isStage1Compatible(e), "a Ticketmaster-only row is not sent to Stage 1 clients");
  assert.equal(cardToEvent(card, { headlinerId: "a2", songCount: 3 }).artist?.id, "a2");
  assert.deepEqual([withoutLicensedContent(e).ticket_url, withoutLicensedContent(e).image_url], [null, null]);
});
