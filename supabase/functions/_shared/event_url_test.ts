// Runs under Deno (`deno test supabase/functions/_shared/`) or Node 22+ (`node --experimental-strip-types --test`).
import { test } from "node:test";
import assert from "node:assert/strict";
import { canonicalURL, parseEventURL } from "./event_url.ts";

const TODAY = "2026-12-09";

test("canonicalURL strips query, fragment, credentials and www; forces https", () => {
  assert.equal(canonicalURL("http://www.Ticketmaster.com/x/event/ABC?utm_source=mail&email=me@example.com#top")?.toString(),
    "https://ticketmaster.com/x/event/ABC");
  assert.equal(canonicalURL("ftp://ticketmaster.com/x"), null);
  assert.equal(canonicalURL("https://user:pw@ticketmaster.com/x"), null);
  assert.equal(canonicalURL("not a url"), null);
});

test("Ticketmaster UK: dd-mm-yyyy slug, Discovery id ref, slug text as a query", () => {
  const p = parseEventURL("https://www.ticketmaster.co.uk/radiohead-manchester-01-06-2027/event/1F005F8AB1C2D3E4?brand=uk", TODAY);
  assert.equal(p.ok, true);
  assert.equal(p.provider, "ticketmaster");
  assert.deepEqual(p.refs, [{ source: "ticketmaster", id: "1F005F8AB1C2D3E4" }]);
  assert.equal(p.facts.day, "2027-06-01");
  assert.equal(p.facts.query, "radiohead manchester");
  assert.equal(p.url, "https://ticketmaster.co.uk/radiohead-manchester-01-06-2027/event/1F005F8AB1C2D3E4");
});

test("Ticketmaster US: mm-dd-yyyy slug", () => {
  const p = parseEventURL("https://www.ticketmaster.com/radiohead-new-york-new-york-06-20-2027/event/3B005F9AA1B2C3D4", TODAY);
  assert.equal(p.facts.day, "2027-06-20");
  assert.equal(p.facts.query, "radiohead new york new york");
});

test("Ticketmaster: an unambiguous date is read either way; 'tickets' splits off the artist", () => {
  assert.equal(parseEventURL("https://www.ticketmaster.com/x-25-12-2027/event/ABCDEF1234", TODAY).facts.day, "2027-12-25");
  const p = parseEventURL("https://www.ticketmaster.ie/phoebe-bridgers-tickets-dublin-14-09-2027/event/1800ABCDEF", TODAY);
  assert.equal(p.facts.artist, "Phoebe Bridgers");
  assert.equal(p.facts.day, "2027-09-14");
});

test("Ticketmaster artist and venue pages are not event pages", () => {
  const p = parseEventURL("https://www.ticketmaster.co.uk/radiohead-tickets/artist/763468", TODAY);
  assert.equal(p.ok, false);
  assert.equal(p.reason, "not_an_event_page");
  assert.equal(p.provider, "ticketmaster");
});

test("Live Nation event URLs carry a Discovery id", () => {
  const p = parseEventURL("https://www.livenation.com/event/vvG1IZ9KBp5W9t/radiohead-tickets", TODAY);
  assert.deepEqual(p.refs, [{ source: "ticketmaster", id: "vvG1IZ9KBp5W9t" }]);
  assert.equal(p.provider, "livenation");
  assert.equal(p.facts.artist, "Radiohead");
  assert.equal(parseEventURL("https://www.livenation.co.uk/artist/radiohead-tickets-adp32", TODAY).reason, "not_an_event_page");
});

test("DICE: artist, day (next occurrence) and venue from the slug", () => {
  const p = parseEventURL("https://dice.fm/event/xr5gk-black-country-new-road-1st-jun-co-op-live-manchester-tickets", TODAY);
  assert.equal(p.ok, true);
  assert.equal(p.provider, "dice");
  assert.deepEqual(p.refs, []);
  assert.equal(p.facts.artist, "Black Country New Road");
  assert.equal(p.facts.day, "2027-06-01");
  assert.equal(p.facts.venue, "Co Op Live Manchester");
  assert.equal(parseEventURL("https://dice.fm/event/ab12c-someone-15th-dec-the-lexington-tickets", TODAY).facts.day, "2026-12-15", "later this year stays this year");
  assert.equal(parseEventURL("https://dice.fm/event/ab12c-someone-31st-feb-x-tickets", TODAY).facts.day, null, "an impossible date gives no day");
  assert.equal(parseEventURL("https://dice.fm/browse/london", TODAY).reason, "not_an_event_page");
});

test("AXS: artist only (no public API)", () => {
  const p = parseEventURL("https://www.axs.com/events/512345/radiohead-tickets", TODAY);
  assert.equal(p.ok, true);
  assert.equal(p.provider, "axs");
  assert.equal(p.facts.artist, "Radiohead");
  assert.equal(p.facts.day, null);
  assert.equal(parseEventURL("https://www.axs.com/venues/1234/the-o2", TODAY).reason, "not_an_event_page");
});

test("other sites and junk are unresolved, never fetched", () => {
  assert.equal(parseEventURL("https://www.eventbrite.com/e/some-show-tickets-1234", TODAY).reason, "unsupported_site");
  assert.equal(parseEventURL("https://ticketmaster.com.evil.example/event/ABC", TODAY).reason, "unsupported_site");
  assert.equal(parseEventURL("javascript:alert(1)", TODAY).reason, "invalid_url");
  assert.equal(parseEventURL("https://x/" + "a".repeat(3000), TODAY).reason, "invalid_url");
});
