// Runs under Deno (`deno test supabase/functions/_shared/`) or Node 22+ (`node --experimental-strip-types --test`).
// Fixtures are hand-written from the public Discovery API v2 docs; no live key is needed.
import { test } from "node:test";
import assert from "node:assert/strict";
import searchFixture from "./fixtures/ticketmaster/search_radiohead.json" with { type: "json" };
import detailFixture from "./fixtures/ticketmaster/event_detail.json" with { type: "json" };
import emptyFixture from "./fixtures/ticketmaster/search_empty.json" with { type: "json" };
import {
  eventURL,
  mapSearchResponse,
  mapStatus,
  pickImage,
  safeHttpsURL,
  searchURL,
  searchWindow,
  TM_BASE,
  type TMEvent,
  type TMSearchResponse,
  tmInstant,
  toTMIngestItem,
  withKey,
  isTicketProduct,
} from "./ticketmaster.ts";

const search = searchFixture as unknown as TMSearchResponse;
const detail = detailFixture as unknown as TMEvent;

test("a search response maps to ingest items: test, undated and duplicate events dropped", () => {
  const items = mapSearchResponse(search);
  assert.deepEqual(items.map((i) => i.tm_id), ["G5vYZb2qWpU7A", "vvG1IZ9KBp5W9t", "Z698xZu0ZaJ7K", "G5vYZb2qWpCAN"]);
  assert.deepEqual(mapSearchResponse(emptyFixture as unknown as TMSearchResponse), []);
  assert.deepEqual(mapSearchResponse(null), []);
});

test("a regular show: venue, times, lineup in billing order, MBID, link and hot-linked image", () => {
  const coop = mapSearchResponse(search)[0];
  assert.deepEqual(coop, {
    tm_id: "G5vYZb2qWpU7A",
    type: "show",
    name: "Radiohead",
    local_date: "2027-06-01",
    end_date: null,
    starts_at: "2027-06-01T19:00:00.000Z",
    doors_at: "2027-06-01T17:30:00.000Z",
    status: "scheduled",
    ticket_url: "https://www.ticketmaster.co.uk/radiohead-manchester-01-06-2027/event/1F005F8AB1C2D3E4",
    image_url: "https://s1.ticketm.net/dam/a/1d1/aaaa-1d1_RETINA_PORTRAIT_16_9.jpg",
    venue: {
      tm_id: "KovZ9177hgV",
      name: "Co-op Live",
      city: "Manchester",
      region: "Greater Manchester",
      country: "United Kingdom",
      lat: 53.4831,
      lng: -2.2001,
      timezone: "Europe/London",
    },
    attractions: [
      { tm_id: "K8vZ9171ob7", mbid: "a74b1b7f-71a5-4011-9441-d0b5e4122711", name: "Radiohead" },
      { tm_id: "K8vZ917Kx9V", mbid: null, name: "Support Act" },
    ],
  });
});

test("time TBA means no instant; status rescheduled; duplicate attractions collapse; MBID lower-cased", () => {
  const msg = mapSearchResponse(search)[1];
  assert.equal(msg.starts_at, null);
  assert.equal(msg.doors_at, null);
  assert.equal(msg.status, "rescheduled");
  assert.equal(msg.venue?.country, "United States");
  assert.equal(msg.venue?.lat, 40.7497062);
  assert.deepEqual(msg.attractions, [{ tm_id: "K8vZ9171ob7", mbid: "a74b1b7f-71a5-4011-9441-d0b5e4122711", name: "Radiohead" }]);
  assert.equal(msg.image_url, "https://s1.ticketm.net/dam/a/1d1/bbbb_CUSTOM.jpg", "a fallback image is used only when nothing better exists");
});

test("a multi-day festival becomes one festival row with an end date", () => {
  const glasto = mapSearchResponse(search)[2];
  assert.equal(glasto.type, "festival");
  assert.equal(glasto.local_date, "2027-06-23");
  assert.equal(glasto.end_date, "2027-06-27");
  assert.equal(glasto.status, "scheduled", "offsale is still happening");
  assert.equal(glasto.image_url, null);
  assert.equal(glasto.attractions.length, 2);
});

test("Ticketmaster's 'canceled' spelling maps to cancelled; venue without timezone falls back to the event's", () => {
  const cancelled = mapSearchResponse(search)[3];
  assert.equal(cancelled.status, "cancelled");
  assert.equal(cancelled.venue?.timezone, "Europe/Berlin");
  assert.equal(cancelled.venue?.name, "Waldbühne");
  assert.equal(cancelled.venue?.country, "Germany");
});

test("an event detail: UTC date after the local day is fine; doors after start are dropped", () => {
  const item = toTMIngestItem(detail)!;
  assert.equal(item.local_date, "2027-09-14");
  assert.equal(item.starts_at, "2027-09-15T02:30:00.000Z");
  assert.equal(item.doors_at, null, "doors after the start time would violate the schema");
  assert.equal(item.status, "postponed");
  assert.equal(item.attractions[0].mbid, null, "a malformed MBID is not trusted");
  assert.equal(item.image_url, "https://s1.ticketm.net/dam/a/0c2/cccc_RETINA_LANDSCAPE_16_9.jpg");
});

test("a start instant far from the local day is dropped (the schema would reject it)", () => {
  const bad: TMEvent = {
    id: "X1",
    name: "x",
    dates: { start: { localDate: "2027-01-10", dateTime: "2027-03-01T20:00:00Z" } },
  };
  assert.equal(toTMIngestItem(bad)?.starts_at, null);
});

test("unusable events map to null", () => {
  assert.equal(toTMIngestItem({ id: "bad id with spaces", name: "x", dates: { start: { localDate: "2027-01-01" } } }), null);
  assert.equal(toTMIngestItem({ id: "A1", name: "  ", dates: { start: { localDate: "2027-01-01" } } }), null);
  assert.equal(toTMIngestItem({ id: "A1", name: "x", dates: { start: { localDate: "01/02/2027" } } }), null);
  assert.equal(toTMIngestItem({ id: "A1", name: "x", dates: { start: { localDate: "2027-01-01", dateTBD: true } } }), null);
});

test("mapStatus, safeHttpsURL and pickImage", () => {
  assert.equal(mapStatus("onsale"), "scheduled");
  assert.equal(mapStatus(undefined), "scheduled");
  assert.equal(mapStatus("Postponed"), "postponed");
  assert.equal(safeHttpsURL("http://example.com/x"), null);
  assert.equal(safeHttpsURL("javascript:alert(1)"), null);
  assert.equal(safeHttpsURL("https://" + "a".repeat(1000)), null);
  assert.equal(pickImage([]), null);
  assert.equal(pickImage([{ url: "http://insecure.example/x.jpg", ratio: "16_9", width: 640 }]), null);
});

test("search and event URLs: music only, padded day window, no api key until withKey", () => {
  const u = new URL(searchURL(TM_BASE, { keyword: "radiohead", fromDay: "2026-12-09", countryCode: "gb" }));
  assert.equal(u.origin + u.pathname, "https://app.ticketmaster.com/discovery/v2/events.json");
  assert.equal(u.searchParams.get("keyword"), "radiohead");
  assert.equal(u.searchParams.get("classificationName"), "music");
  assert.equal(u.searchParams.get("startDateTime"), "2026-12-08T00:00:00Z");
  assert.equal(u.searchParams.get("endDateTime"), null);
  assert.equal(u.searchParams.get("countryCode"), "GB");
  assert.equal(u.searchParams.get("apikey"), null);
  const v = new URL(searchURL(TM_BASE, { venueId: "KovZ9177hgV", fromDay: "2027-06-01", toDay: "2027-06-01" }));
  assert.equal(v.searchParams.get("venueId"), "KovZ9177hgV");
  assert.equal(v.searchParams.get("endDateTime"), "2027-06-02T23:59:59Z");
  assert.equal(new URL(searchURL(TM_BASE, { venueId: "../../etc" })).searchParams.get("venueId"), null);
  assert.equal(eventURL(TM_BASE, "G5vYZb2qWpU7A"), "https://app.ticketmaster.com/discovery/v2/events/G5vYZb2qWpU7A.json");
  assert.equal(eventURL(TM_BASE, "../secret"), null);
  assert.equal(new URL(withKey(eventURL(TM_BASE, "A1")!, "k&y")).searchParams.get("apikey"), "k&y");
  assert.equal(tmInstant(new Date("2026-12-09T10:11:12.345Z")), "2026-12-09T10:11:12Z");
});

test("searchWindow: upcoming only; a past year skips Ticketmaster", () => {
  assert.deepEqual(searchWindow("2026-12-09", null), { fromDay: "2026-12-09" });
  assert.equal(searchWindow("2026-12-09", 2017), null);
  assert.deepEqual(searchWindow("2026-12-09", 2026), { fromDay: "2026-12-09", toDay: "2026-12-31" });
  assert.deepEqual(searchWindow("2026-12-09", 2027), { fromDay: "2027-01-01", toDay: "2027-12-31" });
});

test("ticket products (bundles, parking, upgrades) never become shows", () => {
  const ev = (name: string, extra: Record<string, unknown> = {}) =>
    ({ id: "vvG1zZ9pYkZ1kA", name, dates: { start: { localDate: "2026-12-30" } }, ...extra }) as never;
  for (const name of [
    "Phish 4-Day Ticket (12/30-1/2) VALID ALL 4 DAYS, CANNOT SPLIT BY DAY",
    "Parking: Phish",
    "Phish - Premium Parking",
    "VIP Upgrade - Phish",
    "Hotel Package: Coachella Weekend 1",
    "3 Night Pass - Dead & Company",
  ]) {
    assert.equal(isTicketProduct(ev(name)), true, name);
    assert.equal(toTMIngestItem(ev(name)), null, name);
  }
  for (const name of ["Phish", "Fred again..", "Parquet Courts", "Primavera Sound 2026", "Passion Pit", "Day6", "Upgrade Your Life Tour"]) {
    assert.equal(isTicketProduct(ev(name)), false, name);
  }
  assert.equal(isTicketProduct(ev("Phish", { classifications: [{ subType: { name: "Parking" } }] })), true);
});
