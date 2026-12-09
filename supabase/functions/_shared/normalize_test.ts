// Runs under Deno (`deno test supabase/functions/_shared/`) or Node 22+ (`node --experimental-strip-types --test`).
import { test } from "node:test";
import assert from "node:assert/strict";
import golden from "./fixtures/normalize.json" with { type: "json" };
import { distanceMeters, jaroWinkler, nameSimilarity, normalizeName, normalizeVenue, venueSimilarity } from "./normalize.ts";

test("normalizeName matches the golden fixtures", () => {
  for (const c of golden.names) assert.equal(normalizeName(c.in), c.out, JSON.stringify(c.in));
});

test("normalizeVenue matches the golden fixtures", () => {
  for (const c of golden.venues) assert.equal(normalizeVenue(c.in), c.out, JSON.stringify(c.in));
});

test("jaroWinkler: textbook values", () => {
  assert.equal(jaroWinkler("", ""), 0);
  assert.equal(jaroWinkler("abc", "abc"), 1);
  assert.ok(Math.abs(jaroWinkler("martha", "marhta") - 0.961) < 0.001);
  assert.ok(Math.abs(jaroWinkler("dwayne", "duane") - 0.84) < 0.001);
  assert.equal(jaroWinkler("abc", "xyz"), 0);
});

test("nameSimilarity tolerates the usual cross-source differences", () => {
  assert.equal(nameSimilarity("The Rolling Stones", "Rolling Stones"), 1);
  assert.equal(nameSimilarity("Beyoncé", "Beyonce"), 1);
  assert.ok(nameSimilarity("Radiohead", "Radiohed") >= 0.92);
  assert.ok(nameSimilarity("Radiohead", "Portishead") < 0.92);
  assert.equal(nameSimilarity(null, "x"), 0);
});

test("venueSimilarity ignores word order and noise words", () => {
  assert.equal(venueSimilarity("O2 Academy Brixton", "Brixton O2 Academy"), 1);
  assert.equal(venueSimilarity("The O2 Arena", "O2"), 1);
  assert.equal(venueSimilarity("Brixton Academy", "O2 Academy Brixton"), 0.92);
  assert.ok(venueSimilarity("Madison Square Garden", "Royal Albert Hall") < 0.7);
});

test("distanceMeters", () => {
  assert.equal(Math.round(distanceMeters(53.4831, -2.2001, 53.4831, -2.2001)), 0);
  const d = distanceMeters(51.5007, -0.1246, 48.8584, 2.2945); // Big Ben -> Eiffel Tower ~ 340 km
  assert.ok(d > 330_000 && d < 350_000, String(d));
});
