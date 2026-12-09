// APNs (token-based auth) and tour-alert rendering for `jobs/push-send` (ARCHITECTURE §4.7).
// Web-standard APIs only (crypto.subtle, TextEncoder, atob/btoa), so it runs and is tested under
// both Deno and Node. Nothing here logs; callers log counts only.

export const APNS_HOST = { production: "https://api.push.apple.com", sandbox: "https://api.sandbox.push.apple.com" } as const;
export type ApnsEnvironment = keyof typeof APNS_HOST;
export const DEFAULT_APNS_TOPIC = "com.aftie.app";
/** Apple accepts a provider token for up to an hour and rejects refreshes more often than every 20 minutes. */
export const APNS_JWT_TTL_S = 50 * 60;

function b64url(bytes: Uint8Array): string {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

const b64urlJSON = (o: unknown) => b64url(new TextEncoder().encode(JSON.stringify(o)));

/** PKCS#8 DER bytes from the .p8 file's PEM text (base64 between the BEGIN/END lines). */
export function pemToDer(pem: string): Uint8Array {
  const body = pem.replace(/-----BEGIN [A-Z ]+-----|-----END [A-Z ]+-----|\s+/g, "");
  if (!body || /[^A-Za-z0-9+/=]/.test(body)) throw new Error("apns_key_invalid");
  const bin = atob(body);
  return Uint8Array.from(bin, (c) => c.charCodeAt(0));
}

export async function importApnsKey(pem: string): Promise<CryptoKey> {
  const der = pemToDer(pem);
  return await crypto.subtle.importKey("pkcs8", der.buffer.slice(der.byteOffset, der.byteOffset + der.byteLength) as ArrayBuffer,
    { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
}

/** ES256 provider token: header {alg, kid}, claims {iss: team id, iat}. WebCrypto's ECDSA output is r||s, as JWS wants. */
export async function signApnsJwt(key: CryptoKey, keyId: string, teamId: string, iatSeconds: number): Promise<string> {
  const input = `${b64urlJSON({ alg: "ES256", kid: keyId })}.${b64urlJSON({ iss: teamId, iat: iatSeconds })}`;
  const sig = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(input)));
  return `${input}.${b64url(sig)}`;
}

/** Module-scope cache: one token per isolate, refreshed after APNS_JWT_TTL_S. */
export class ApnsTokenCache {
  #token: string | null = null;
  #iat = 0;
  #key: Promise<CryptoKey> | null = null;
  #pem: string;
  #keyId: string;
  #teamId: string;
  constructor(pem: string, keyId: string, teamId: string) {
    this.#pem = pem;
    this.#keyId = keyId;
    this.#teamId = teamId;
  }
  async get(nowSeconds: number): Promise<string> {
    if (this.#token && nowSeconds - this.#iat < APNS_JWT_TTL_S) return this.#token;
    this.#key ??= importApnsKey(this.#pem);
    this.#token = await signApnsJwt(await this.#key, this.#keyId, this.#teamId, nowSeconds);
    this.#iat = nowSeconds;
    return this.#token;
  }
  invalidate(): void {
    this.#token = null;
  }
}

// ---- rendering ------------------------------------------------------------------------------------
export interface TourAlertItem {
  event_id: string;
  starts_on: string;
  artist: string | null;
  venue: string | null;
  city: string | null;
}

const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];

export function shortDate(day: string): string {
  const d = new Date(`${day}T12:00:00Z`);
  if (Number.isNaN(d.getTime())) return day;
  return `${DAYS[d.getUTCDay()]} ${d.getUTCDate()} ${MONTHS[d.getUTCMonth()]} ${d.getUTCFullYear()}`;
}

/** The APNs payload for one user's rolled-up tour alerts (at most one per day). Catalog facts only. */
export function renderTourAlert(items: TourAlertItem[]): Record<string, unknown> | null {
  const list = items.filter((i) => i && typeof i.event_id === "string");
  if (!list.length) return null;
  const artists = [...new Set(list.map((i) => i.artist).filter((a): a is string => !!a))];
  let title: string;
  let body: string;
  if (artists.length <= 1) {
    const first = list[0];
    const where = [first.venue, first.city].filter(Boolean).join(", ");
    title = artists[0] ? `${artists[0]} just announced a show near you` : "A show near you was just announced";
    body = [where, shortDate(first.starts_on)].filter(Boolean).join(" · ");
    if (list.length > 1) body += ` (+${list.length - 1} more)`;
  } else {
    title = `${artists.length} artists you love just announced dates`;
    body = artists.length === 2 ? `${artists[0]} and ${artists[1]}` : `${artists[0]}, ${artists[1]} and more`;
  }
  return {
    aps: { alert: { title, body }, sound: "default", "thread-id": "tour-alerts" },
    kind: "tour_alert",
    event_ids: list.map((i) => i.event_id),
  };
}

// ---- response handling ----------------------------------------------------------------------------
export type ApnsVerdict = "sent" | "dead_token" | "retry" | "auth_error";

/** Classify an APNs response (status + its small JSON {reason}). */
export function classifyApns(status: number, reason: string | null): ApnsVerdict {
  if (status === 200) return "sent";
  if (status === 410) return "dead_token";
  if (status === 400 && (reason === "BadDeviceToken" || reason === "DeviceTokenNotForTopic")) return "dead_token";
  if (status === 403) return "auth_error"; // InvalidProviderToken, ExpiredProviderToken, ...
  return "retry"; // 429, 5xx, and anything unexpected: the claim expires and the next run tries again
}

/** One user's outcome from the verdicts of each of their tokens. */
export function userOutcome(verdicts: ApnsVerdict[]): "sent" | "failed" | "retry" {
  if (verdicts.includes("sent")) return "sent";
  if (verdicts.length > 0 && verdicts.every((v) => v === "dead_token")) return "failed";
  if (verdicts.length === 0) return "failed"; // no token left
  return "retry";
}

/** Constant-time comparison for the cron secret header. */
export function secretsEqual(given: string | null | undefined, expected: string): boolean {
  if (!given || !expected) return false;
  const a = new TextEncoder().encode(given);
  const b = new TextEncoder().encode(expected);
  let diff = a.length ^ b.length;
  for (let i = 0; i < Math.max(a.length, b.length); i++) diff |= (a[i] ?? 0) ^ (b[i] ?? 0);
  return diff === 0;
}
