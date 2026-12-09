// Runs under Deno (`deno test supabase/functions/_shared/`) or Node 22+ (`node --experimental-strip-types --test`).
import { test } from "node:test";
import assert from "node:assert/strict";
import { leakCheck, MAX_REDACTED_CHARS, redact } from "./parse_redact.ts";

// Leak corpus: realistic shares, with every secret listed next to the facts that must survive.
interface Case {
  name: string;
  text: string;
  secrets: string[];
  keep: string[];
}

const CORPUS: Case[] = [
  {
    name: "ticket confirmation email",
    text: `Dear Jane Q. Public,
Thanks for your order! Order #48213977 is confirmed.
Confirmation code: QX7-99KD-2210
RADIOHEAD — A Moon Shaped Pool Tour
Co-op Live, Manchester
Sat 01 Jun 2027 · Doors 18:30 · Show 19:45
Section 112 Row G Seats 14-15
Ticket holder: Jane Public
Billing address: 221B Baker Street, London NW1 6XE
Paid with Visa ending in 4242 — £89.50
Questions? Call +44 20 7946 0958 or write to jane.public+tix@example.co.uk
Manage your booking: https://tickets.example.com/order/48213977?token=a8f3e9c1d2b4`,
    secrets: ["Jane", "Public", "48213977", "QX7-99KD-2210", "Row G", "14-15", "Section 112", "221B Baker", "NW1 6XE", "4242",
      "7946", "0958", "jane.public", "example.co.uk", "tickets.example.com", "a8f3e9c1d2b4"],
    keep: ["RADIOHEAD", "Co-op Live", "Manchester", "Sat 01 Jun 2027", "18:30", "19:45", "£89.50"],
  },
  {
    name: "OCR of a printed ticket with barcode digits",
    text: `PHOEBE BRIDGERS
MADISON SQUARE GARDEN NEW YORK NY 10001
FRI 10/14/2022 8:00PM DOORS 7PM
SEC 105 ROW 12 SEAT 7
GA FLOOR
EVENT CODE 0B005C1AE4F2
5512 3401 9978 1123 4
Order: 77-1294-AB55 Purchased by JOHN SMITH
4111 1111 1111 1111
eyJ0aWNrZXQiOiIxMjM0NTY3ODkwIiwic2VhdCI6IjEyQSJ9`,
    secrets: ["10001", "SEC 105", "ROW 12", "SEAT 7", "0B005C1AE4F2", "5512 3401", "9978", "77-1294-AB55", "JOHN SMITH", "4111",
      "eyJ0aWNrZXQi"],
    keep: ["PHOEBE BRIDGERS", "MADISON SQUARE GARDEN", "NEW YORK", "10/14/2022", "8:00PM", "7PM", "GA FLOOR"],
  },
  {
    name: "pasted text with a phone number and a US street address",
    text: `hi Marco Rossi! your tix for Khruangbin @ Red Rocks Amphitheatre, Morrison CO 80465 on 2026-08-21 at 7:30 pm.
Venue: 18300 W Alameda Pkwy. Call (303) 697-4939 if lost. Acct number 99812-0034. Member ID: MX4412`,
    secrets: ["Marco", "Rossi", "80465", "18300", "697-4939", "(303)", "99812-0034", "MX4412"],
    keep: ["Khruangbin", "Red Rocks Amphitheatre", "Morrison", "2026-08-21", "7:30 pm"],
  },
  {
    name: "masked card, e-ticket serial and a QR payload line",
    text: `Hello Siobhán O'Neill
Fontaines D.C. · Vicar Street, Dublin · 12.03.2027 · 20:00
Card **** **** **** 1881
E-ticket no. 7f3a9c2e44b1d0
QR: 3F2A9C7E1B4D8F6A0C2E5B7D9F1A3C5E
Seat: 3B`,
    secrets: ["Siobhán", "O'Neill", "1881", "7f3a9c2e44b1d0", "3F2A9C7E1B4D8F6A0C2E5B7D9F1A3C5E", "3B"],
    keep: ["Fontaines D.C.", "Vicar Street", "Dublin", "12.03.2027", "20:00"],
  },
];

for (const c of CORPUS) {
  test(`redact removes every secret: ${c.name}`, () => {
    const r = redact(c.text);
    for (const s of c.secrets) assert.ok(!r.text.includes(s), `leaked ${JSON.stringify(s)} in:\n${r.text}`);
    assert.deepEqual(leakCheck(r.text), [], `second pass still finds something in:\n${r.text}`);
  });
  test(`redact keeps the show facts: ${c.name}`, () => {
    const r = redact(c.text);
    for (const k of c.keep) assert.ok(r.text.includes(k), `lost ${JSON.stringify(k)} in:\n${r.text}`);
  });
}

test("redact reports counts per kind, never values", () => {
  const r = redact(CORPUS[0].text);
  assert.ok((r.removed.email ?? 0) >= 1);
  assert.ok((r.removed.name ?? 0) >= 2);
  assert.ok((r.removed.reference ?? 0) >= 2);
  assert.ok((r.removed.seat ?? 0) >= 1);
  assert.ok((r.removed.phone ?? 0) >= 1);
  assert.ok((r.removed.card ?? 0) >= 1);
  assert.ok((r.removed.address ?? 0) >= 1);
  for (const v of Object.values(r.removed)) assert.equal(typeof v, "number");
});

test("band and venue names that look like seat or address words survive", () => {
  for (const s of ["Skid Row Live at the Roundhouse", "Level 42 at the Royal Albert Hall", "Box Car Racer at the Hollywood Palladium", "UB40 at Wembley Arena"]) {
    const r = redact(s);
    assert.equal(r.text, s);
  }
});

test("a greeting without a name is left alone", () => {
  assert.equal(redact("Hi there, see you at Brixton Academy on 2027-02-02").text, "Hi there, see you at Brixton Academy on 2027-02-02");
});

test("dates, times and prices survive the number rules", () => {
  const s = "2027-06-01 19:30 · 01/06/2027 · 7pm · 8 p.m. · $45.00 · 2027-06-01T19:30:00Z · 35 EUR";
  assert.equal(redact(s).text, s);
});

test("output is capped at 2,000 characters and says so", () => {
  const r = redact("Wilco at the Ryman. ".repeat(300));
  assert.equal(r.text.length, MAX_REDACTED_CHARS);
  assert.equal(r.truncated, true);
  assert.equal(redact("short").truncated, false);
});

test("zero-width characters cannot split a pattern past the rules", () => {
  const r = redact("mail a​b@exam​ple.com or call 0​7700 900​123");
  assert.ok(!r.text.includes("example"), r.text);
  assert.deepEqual(leakCheck(r.text), [], r.text);
});

test("leakCheck flags what redact() would have removed", () => {
  assert.deepEqual(leakCheck("write to a@b.co"), ["email"]);
  assert.ok(leakCheck("call 07700 900123").includes("phone"));
  assert.deepEqual(leakCheck("see https://x.example"), ["link"]);
  assert.ok(leakCheck("card 4111 1111 1111 1111").includes("card"));
  assert.deepEqual(leakCheck("ref 99812"), ["number"]);
  assert.deepEqual(leakCheck("Doors 19:30, 2027-06-01, £40.00"), []);
});
