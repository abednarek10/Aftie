// Runs under Deno (`deno test supabase/functions`) or Node 22+ (`node --experimental-strip-types --test`).
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  cacheKey,
  filterAndSort,
  mergeSetlists,
  parseQuery,
  resolveURL,
  searchURLs,
  type SFSetlist,
  songCount,
  toIngestItem,
  toISODate,
  toSetlistPayload,
} from "./setlistfm.ts";

const fixture: SFSetlist = {
  id: "63de4613",
  eventDate: "01-07-2017",
  url: "https://www.setlist.fm/setlist/radiohead/2017/x.html",
  artist: { mbid: "a74b1b7f-71a5-4011-9441-d0b5e4122711", name: "Radiohead" },
  venue: {
    id: "6bd6ca6e",
    name: "Heaton Park",
    city: { name: "Manchester", state: "England", country: { code: "GB", name: "United Kingdom" }, coords: { lat: 53.5, long: -2.2 } },
  },
  tour: { name: "A Moon Shaped Pool" },
  sets: { set: [{ song: [{ name: "Daydreaming" }, { name: "Intro", tape: true }, { name: "Lucky" }] }, { encore: 1, song: [{ name: "Creep", cover: { name: "x" } }] }] },
};

test("parseQuery extracts a year and normalises whitespace", () => {
  assert.deepEqual(parseQuery("  radiohead   2017 "), { text: "radiohead", year: 2017, festivalish: false });
  assert.deepEqual(parseQuery("Glastonbury Festival"), { text: "Glastonbury Festival", year: null, festivalish: true });
  assert.equal(parseQuery("blink-182").year, null, "band names with numbers are not years");
});

test("cacheKey is case-insensitive", () => {
  assert.equal(cacheKey("search", parseQuery("Radiohead")), cacheKey("search", parseQuery("radiohead")));
});

test("toISODate converts setlist.fm dates", () => {
  assert.equal(toISODate("01-07-2017"), "2017-07-01");
  assert.equal(toISODate("2017-07-01"), null);
});

test("toIngestItem maps a setlist to the catalog shape", () => {
  const item = toIngestItem(fixture)!;
  assert.equal(item.event_date, "2017-07-01");
  assert.equal(item.type, "show");
  assert.equal(item.event_name, "Radiohead");
  assert.equal(item.venue?.country, "United Kingdom");
  assert.equal(item.venue?.lng, -2.2);
  assert.equal(toIngestItem({ ...fixture, artist: { mbid: "", name: "x" } }), null);
});

test("festival setlists are named after the festival", () => {
  const item = toIngestItem({ ...fixture, tour: { name: "Glastonbury Festival 2023" } })!;
  assert.equal(item.type, "festival");
  assert.equal(item.event_name, "Glastonbury Festival 2023");
});

test("songCount ignores tape intros", () => assert.equal(songCount(fixture), 3));

test("toSetlistPayload keeps encores and covers, drops tapes", () => {
  const p = toSetlistPayload(fixture);
  assert.equal(p.sets.length, 2);
  assert.deepEqual(p.sets[0].songs.map((s) => s.name), ["Daydreaming", "Lucky"]);
  assert.equal(p.sets[1].encore, true);
  assert.equal(p.sets[1].songs[0].cover, "x");
});

test("mergeSetlists de-duplicates across artist/venue searches", () => {
  assert.equal(mergeSetlists([[fixture], [fixture, { ...fixture, id: "b" }]]).length, 2);
});

test("filterAndSort splits upcoming vs past", () => {
  const rows = [{ starts_on: "2026-01-01" }, { starts_on: "2027-03-01" }, { starts_on: "2026-12-01" }];
  assert.deepEqual(filterAndSort(rows, "upcoming", "2026-11-12").map((r) => r.starts_on), ["2026-12-01", "2027-03-01"]);
  assert.deepEqual(filterAndSort(rows, "past", "2026-11-12").map((r) => r.starts_on), ["2026-01-01"]);
  assert.equal(filterAndSort(rows, "any", "2026-11-12").length, 3);
});

test("searchURLs stays within setlist.fm's rate budget", () => {
  assert.equal(searchURLs("b", parseQuery("phish")).length, 2);
  assert.equal(searchURLs("b", parseQuery("bonnaroo festival 2019")).length, 3);
  assert.match(searchURLs("b", parseQuery("phish 1997"))[0], /artistName=phish&year=1997/);
});

test("resolveURL searches one night by artist, else venue + city", () => {
  const a = new URL(resolveURL("https://api.setlist.fm/rest/1.0", { artist: "Radiohead", venue: "Heaton Park", day: "2017-07-01" })!);
  assert.equal(a.pathname, "/rest/1.0/search/setlists");
  assert.equal(a.searchParams.get("artistName"), "Radiohead");
  assert.equal(a.searchParams.get("venueName"), null);
  assert.equal(a.searchParams.get("date"), "01-07-2017");
  const v = new URL(resolveURL("https://api.setlist.fm/rest/1.0", { venue: "Heaton Park", city: "Manchester", day: "2017-07-01" })!);
  assert.equal(v.searchParams.get("venueName"), "Heaton Park");
  assert.equal(v.searchParams.get("cityName"), "Manchester");
  assert.equal(resolveURL("b", { day: "2017-07-01" }), null);
  assert.equal(resolveURL("b", { artist: "x", day: "01-07-2017" }), null);
});
