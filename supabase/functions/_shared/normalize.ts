// Name normalisation and fuzzy comparison shared by search dedupe and /resolve scoring.
// Pure; no Deno/Node APIs. The golden cases in fixtures/normalize.json are meant to be read by the
// app's Swift normaliser tests too (ARCHITECTURE §4.1), so both sides agree on what "the same name" is.

const DIACRITICS = /[̀-ͯ]/g;

/** "The Beatles & Friends!" -> "beatles and friends"; "Sigur Rós" -> "sigur ros". */
export function normalizeName(raw: string | null | undefined): string {
  if (!raw) return "";
  let s = raw.normalize("NFKD").replace(DIACRITICS, "").toLowerCase();
  s = s.replace(/[’'`]/g, "") // apostrophes join words: "guns n' roses" -> "guns n roses"
    .replace(/&|\+/g, " and ")
    .replace(/[^\p{L}\p{N}]+/gu, " ")
    .replace(/\s+/g, " ")
    .trim();
  if (s.startsWith("the ") && s.length > 4) s = s.slice(4);
  return s;
}

// Words that vary between sources for the same building ("O2 Academy Brixton" / "Brixton Academy").
const VENUE_NOISE = new Set([
  "the", "arena", "stadium", "theatre", "theater", "hall", "centre", "center", "club", "venue",
  "amphitheatre", "amphitheater", "auditorium", "ballroom", "music", "live", "presented", "by",
]);

/** Venue key: normalised, noise words dropped, remaining words sorted (word order varies by source). */
export function normalizeVenue(raw: string | null | undefined): string {
  const words = normalizeName(raw).split(" ").filter((w) => w && !VENUE_NOISE.has(w));
  return words.sort().join(" ");
}

/** Jaro-Winkler similarity in [0, 1]. */
export function jaroWinkler(a: string, b: string): number {
  if (a === b) return a.length ? 1 : 0;
  if (!a.length || !b.length) return 0;
  const window = Math.max(0, Math.floor(Math.max(a.length, b.length) / 2) - 1);
  const aMatch = new Array<boolean>(a.length).fill(false);
  const bMatch = new Array<boolean>(b.length).fill(false);
  let matches = 0;
  for (let i = 0; i < a.length; i++) {
    const lo = Math.max(0, i - window);
    const hi = Math.min(b.length - 1, i + window);
    for (let j = lo; j <= hi; j++) {
      if (bMatch[j] || a[i] !== b[j]) continue;
      aMatch[i] = bMatch[j] = true;
      matches++;
      break;
    }
  }
  if (!matches) return 0;
  let k = 0;
  let transpositions = 0;
  for (let i = 0; i < a.length; i++) {
    if (!aMatch[i]) continue;
    while (!bMatch[k]) k++;
    if (a[i] !== b[k]) transpositions++;
    k++;
  }
  const m = matches;
  const jaro = (m / a.length + m / b.length + (m - transpositions / 2) / m) / 3;
  let prefix = 0;
  while (prefix < 4 && prefix < a.length && prefix < b.length && a[prefix] === b[prefix]) prefix++;
  return jaro + prefix * 0.1 * (1 - jaro);
}

/** Similarity of two names after normalisation. Empty on either side -> 0. */
export function nameSimilarity(a: string | null | undefined, b: string | null | undefined): number {
  return jaroWinkler(normalizeName(a), normalizeName(b));
}

/** Similarity of two venue names (noise words dropped, word order ignored). */
export function venueSimilarity(a: string | null | undefined, b: string | null | undefined): number {
  const x = normalizeVenue(a);
  const y = normalizeVenue(b);
  if (!x || !y) return 0;
  if (x === y) return 1;
  // one name contained in the other ("brixton" vs "academy brixton o2"): strong but not certain
  const xs = new Set(x.split(" "));
  const ys = new Set(y.split(" "));
  const [small, big] = xs.size <= ys.size ? [xs, ys] : [ys, xs];
  if ([...small].every((w) => big.has(w))) return 0.92;
  return jaroWinkler(x, y);
}

/** Great-circle distance in metres. */
export function distanceMeters(lat1: number, lng1: number, lat2: number, lng2: number): number {
  const R = 6_371_000;
  const toRad = (d: number) => (d * Math.PI) / 180;
  const dLat = toRad(lat2 - lat1);
  const dLng = toRad(lng2 - lng1);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLng / 2) ** 2;
  return 2 * R * Math.asin(Math.min(1, Math.sqrt(h)));
}
