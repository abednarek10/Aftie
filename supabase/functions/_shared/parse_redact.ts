// Server-side redaction for the `parse` Edge Function (ARCHITECTURE §4.3, §6.2; DECISIONS D5).
// Pure, no runtime-specific APIs; tested under Node and Deno (parse_redact_test.ts).
//
// The app redacts before it sends; this is the server's own pass, so a client bug cannot leak.
// What goes: barcodes / QR payloads and other long codes, order / confirmation / booking numbers,
// seat / section / row, emails, phone numbers, names after a greeting or a "Name:" label,
// postal addresses and postcodes, card numbers (full or masked), links.
// What stays: what a show is: artist, venue, city, dates, times, "doors", prices.
//
// Approach: dates, times and prices are first swapped for opaque markers so the number-shaped rules
// below cannot eat them, then every rule runs, then the markers are restored. leakCheck() is an
// independent second pass over the result (email, phone-like and long-digit patterns); the function
// refuses to call the model if it finds anything.

export type RedactionKind =
  | "link"
  | "email"
  | "reference"
  | "name"
  | "address"
  | "postcode"
  | "card"
  | "phone"
  | "seat"
  | "code"
  | "number";

export interface Redacted {
  text: string;
  /** how many of each kind were removed (counts only; never the values) */
  removed: Partial<Record<RedactionKind, number>>;
  truncated: boolean;
}

export const MAX_REDACTED_CHARS = 2000;

const MARK = "\u0001";
// deno-lint-ignore no-control-regex
const MARK_RE = /\u0001(\d+)\u0001/g;

// Things that look like numbers but are what we want the model to read.
const PROTECT: RegExp[] = [
  /\b\d{4}-\d{1,2}-\d{1,2}(?:[T ]\d{1,2}:\d{2}(?::\d{2})?(?:Z|[+-]\d{2}:?\d{2})?)?\b/g, // ISO date (+ time)
  /\b\d{1,2}[/.]\d{1,2}[/.](?:\d{4}|\d{2})\b/g, // 12/09/2026, 9.12.26
  /\b\d{1,2}[:.]\d{2}\s?(?:[ap]\.?m\.?)?(?![\d:.])/gi, // 19:30, 7.30pm
  /\b\d{1,2}\s?[ap]\.?m\.?(?![a-z])/gi, // 7pm, 8 p.m.
  /[$£€¥]\s?\d{1,5}(?:[.,]\d{2})?\b/g, // $45.00
  /\b\d{1,5}(?:[.,]\d{2})?\s?(?:USD|GBP|EUR|CAD|AUD)\b/g,
  /\b(?:19|20)\d{2}\b/g, // a bare year
];

function protect(text: string): { text: string; saved: string[] } {
  const saved: string[] = [];
  let out = text;
  for (const re of PROTECT) {
    out = out.replace(re, (m) => {
      saved.push(m);
      return `${MARK}${saved.length - 1}${MARK}`;
    });
  }
  return { text: out, saved };
}

function restore(text: string, saved: string[]): string {
  // markers can nest (a protected year inside an earlier marker never happens, but be safe)
  let out = text;
  for (let i = 0; i < 3 && out.includes(MARK); i++) out = out.replace(MARK_RE, (_m, n) => saved[Number(n)] ?? "");
  return out.replaceAll(MARK, "");
}

const NAME_WORD = String.raw`[A-ZÀ-ÖØ-Þ][\p{L}'’.-]*`;
const STREET_SUFFIX = String.raw`(?:Street|St|Avenue|Ave|Road|Rd|Lane|Ln|Boulevard|Blvd|Drive|Dr|Court|Ct|Place|Pl|Way|Terrace|Close|Crescent|Square|Sq|Parkway|Pkwy|Highway|Hwy|Gardens|Grove|Mews|Row)`;

interface Rule {
  kind: RedactionKind;
  re: RegExp;
  /** replacement; default `[kind]` for the whole match */
  to?: (m: string, ...groups: string[]) => string;
}

const ph = (k: RedactionKind) => `[${k}]`;
/** a case-insensitive literal without the i flag (so the rest of the pattern stays case-sensitive) */
const ci = (word: string) => [...word].map((c) => `[${c.toUpperCase()}${c.toLowerCase()}]`).join("");
const SEAT_VALUE = String.raw`(?:\d{1,4}[A-Z]?|[A-Z]{1,2}\d{0,3})`;

const RULES: Rule[] = [
  // links first (they can contain @, long tokens and digits)
  { kind: "link", re: /\b(?:https?:\/\/|www\.)[^\s<>"')\]]+/gi },
  { kind: "email", re: /[\p{L}\p{N}._%+-]+@[\p{L}\p{N}.-]+\.[\p{L}]{2,}/gu },
  // card numbers: masked forms and "ending in 1234"
  { kind: "card", re: /(?:[*xX•·]{2,}[ -]?){1,3}\d{2,4}\b/g },
  {
    kind: "card",
    re: /\b(ending(?:\s+in)?|last\s+(?:4|four)(?:\s+digits)?)\s*[:#]?\s*\d{4}\b/gi,
    to: (_m, lead) => `${lead} ${ph("card")}`,
  },
  // labelled references: Order #, Confirmation, Booking ref, Barcode ... (a value with a digit)
  {
    kind: "reference",
    re:
      /\b((?:order|confirmation|confirm|booking|reservation|reference|ref|transaction|invoice|receipt|ticket|barcode|bar code|qr(?: code)?|account|member(?:ship)?|customer|loyalty|voucher|access|serial|pass|e-?ticket)(?:\s+(?:no\.?|number|num|#|id|code|ref(?:erence)?))?)\s*[:#.]?\s*(?=[A-Z0-9-]*\d)[A-Z0-9][A-Z0-9-]{3,}\b/gi,
    to: (_m, label) => `${label} ${ph("reference")}`,
  },
  // names after a greeting, and labelled names
  {
    kind: "name",
    re: new RegExp(String.raw`\b((?:[Dd]ear|[Hh]i|[Hh]ello|[Hh]ey|[Tt]hanks|[Tt]hank you|[Cc]ongratulations|[Cc]ongrats),?[ \t]+)${NAME_WORD}(?:[ \t]+${NAME_WORD}){0,2}`, "gu"),
    to: (_m, lead) => `${lead}${ph("name")}`,
  },
  {
    kind: "name",
    re: /\b((?:full\s+)?name|ticket\s*holder|attendee|purchaser|purchased by|customer|guest|billing name|card\s*holder|bearer|recipient)\s*:\s*[^\n]+/gi,
    to: (_m, label) => `${label}: ${ph("name")}`,
  },
  {
    kind: "name",
    re: new RegExp(String.raw`\b((?:[Pp]urchased|[Bb]ought|[Oo]rdered|[Ii]ssued|[Ss]old|[Rr]egistered)[ \t]+(?:[Bb]y|[Tt]o|[Ff]or)[ \t]*:?[ \t]*)${NAME_WORD}(?:[ \t]+${NAME_WORD}){0,2}`, "gu"),
    to: (_m, lead) => `${lead}${ph("name")}`,
  },
  // addresses: labelled lines, then street-shaped text, then postcodes
  {
    kind: "address",
    re: /\b((?:billing|shipping|delivery|mailing|home|postal)?\s*address)\s*:\s*[^\n]+/gi,
    to: (_m, label) => `${label.trim()}: ${ph("address")}`,
  },
  {
    kind: "address",
    re: new RegExp(String.raw`\b\d{1,5}[A-Za-z]?\s+(?:${NAME_WORD}\s+){1,4}${STREET_SUFFIX}\b\.?(?:,?\s*(?:Apt|Apartment|Suite|Unit|Flat)\.?\s*\w+)?`, "gu"),
  },
  { kind: "postcode", re: /\b[A-Z]{1,2}\d[A-Z\d]?\s*\d[A-Z]{2}\b/g }, // UK
  { kind: "postcode", re: /\b([A-Z]{2},?\s+)\d{5}(?:-\d{4})?\b/g, to: (_m, st) => `${st}${ph("postcode")}` }, // US state + ZIP
  // seat / section / row / block. The keyword is case-insensitive, the value is not: it must be
  // digits or one or two CAPITAL letters (+ digits), so "Skid Row Live" and "Level 42" survive.
  {
    kind: "seat",
    re: new RegExp(
      String.raw`\b(?:${ci("seats")}|${ci("seat")}|${ci("row")}|${ci("section")}|${ci("sec")}|${ci("block")}|${ci("box")}|${ci("aisle")}|${ci("stand")}|${ci("table")})\b\.?\s*[:#]?\s*` +
        String.raw`${SEAT_VALUE}(?:\s*(?:-|–|,|&|and|to)\s*${SEAT_VALUE})*\b`,
      "g",
    ),
  },
  // card numbers in full (13-19 digits, spaced or dashed)
  { kind: "card", re: /\b\d(?:[ -]?\d){12,18}\b/g },
  // phone numbers: 7-15 digits with the usual separators
  {
    kind: "phone",
    re: /(?:\+|\b00)?\(?\d[\d \t().-]{5,}\d\b/g,
    to: (m) => {
      const digits = m.replace(/\D/g, "").length;
      return digits >= 7 && digits <= 15 ? ph("phone") : m;
    },
  },
  // barcode / QR payloads and other machine codes: long tokens mixing letters and digits, base64-ish blobs
  {
    kind: "code",
    re: /(?<![\p{L}\p{N}\[])(?=[A-Za-z0-9+/=_-]*\d)(?=[A-Za-z0-9+/=_-]*[A-Za-z])[A-Za-z0-9+/=_-]{10,}(?![\p{L}\p{N}])/gu,
  },
  { kind: "code", re: /[A-Za-z0-9+/]{24,}={0,2}/g },
  // anything left that is a long run of digits
  { kind: "number", re: /\d{5,}/g },
];

export function redact(input: string, maxChars = MAX_REDACTED_CHARS): Redacted {
  const removed: Partial<Record<RedactionKind, number>> = {};
  // drop control and zero-width characters (they can split a pattern) and our marker byte
  // deno-lint-ignore no-control-regex
  let text = input.normalize("NFKC").replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F​-‏⁠﻿]/g, "");
  // links and emails go before protection, so a date inside a URL cannot shield it
  for (const rule of RULES.slice(0, 2)) text = apply(text, rule, removed);
  const p = protect(text);
  text = p.text;
  for (const rule of RULES.slice(2)) text = apply(text, rule, removed);
  text = restore(text, p.saved);
  text = text.replace(/[ \t]+/g, " ").replace(/ *\n */g, "\n").replace(/\n{3,}/g, "\n\n").trim();
  const truncated = text.length > maxChars;
  if (truncated) text = text.slice(0, maxChars);
  return { text, removed, truncated };
}

function apply(text: string, rule: Rule, removed: Partial<Record<RedactionKind, number>>): string {
  return text.replace(rule.re, (...args) => {
    const m = args[0] as string;
    const groups = args.slice(1).filter((g) => typeof g === "string") as string[];
    const out = rule.to ? rule.to(m, ...groups) : ph(rule.kind);
    if (out !== m) removed[rule.kind] = (removed[rule.kind] ?? 0) + 1;
    return out;
  });
}

/**
 * Second, independent pass (ARCHITECTURE §4.3 "redact_check"): kinds of personal data still present.
 * Empty means safe to send. Dates and times are ignored the same way redact() ignores them.
 */
export function leakCheck(text: string): RedactionKind[] {
  const found = new Set<RedactionKind>();
  const p = protect(text).text;
  if (/[\p{L}\p{N}._%+-]+@[\p{L}\p{N}.-]+\.[\p{L}]{2,}/u.test(text)) found.add("email");
  if (/\b(?:https?:\/\/|www\.)\S/i.test(text)) found.add("link");
  for (const m of p.matchAll(/\+?\d[\d \t().-]{5,}\d/g)) {
    const n = m[0].replace(/\D/g, "").length;
    if (n >= 7) found.add(n >= 13 ? "card" : "phone");
  }
  // deno-lint-ignore no-control-regex
  if (/\d{5,}/.test(p.replace(/\u0001\d+\u0001/g, ""))) found.add("number");
  return [...found];
}
