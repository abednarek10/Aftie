// HTTP plumbing shared by Edge Functions. Uses only web-standard APIs (Response, atob, setTimeout),
// so it runs and is tested under both Deno and Node.

export const corsHeaders: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-aftie-intent",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

export function json(body: unknown, status = 200, extra: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json", "Cache-Control": "no-store", ...extra },
  });
}

/** An error whose message is a stable, non-sensitive code that is safe to return and log. */
export class HttpError extends Error {
  status: number;
  retryAfter: number | null;
  constructor(status: number, code: string, retryAfter: number | null = null) {
    super(code);
    this.name = "HttpError";
    this.status = status;
    this.retryAfter = retryAfter;
  }
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function base64UrlDecode(s: string): string {
  const b64 = s.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((s.length + 3) % 4);
  const bin = atob(b64);
  const bytes = Uint8Array.from(bin, (c) => c.charCodeAt(0));
  return new TextDecoder().decode(bytes);
}

/**
 * The signed-in user's id from `Authorization: Bearer <jwt>`, without a network round trip
 * (ARCHITECTURE §4.1). The signature is verified by the Supabase gateway (verify_jwt = true in
 * config.toml) before the function runs; here we only read the claims and refuse anything that is
 * not a live `authenticated` token. Routes that act with the user's own rights (/setlist) still go
 * through PostgREST with the original header, which verifies it again.
 */
export function userIdFromAuthHeader(header: string | null | undefined, nowSeconds: number): string | null {
  const m = /^Bearer\s+([A-Za-z0-9_-]+)\.([A-Za-z0-9_-]+)\.([A-Za-z0-9_-]*)$/.exec(header ?? "");
  if (!m) return null;
  let claims: { sub?: unknown; role?: unknown; exp?: unknown };
  try {
    claims = JSON.parse(base64UrlDecode(m[2]));
  } catch {
    return null;
  }
  if (claims.role !== "authenticated") return null;
  if (typeof claims.sub !== "string" || !UUID.test(claims.sub)) return null;
  if (typeof claims.exp === "number" && claims.exp <= nowSeconds) return null;
  return claims.sub.toLowerCase();
}

// ---- logging: shape only, never content (ARCHITECTURE §6.3) -----------------------------------
export interface UpstreamLog {
  source: "setlistfm" | "ticketmaster" | "anthropic" | "apns";
  status: number | "timeout" | "error" | "budget";
  ms: number;
}

export interface RequestLog {
  fn: string;
  route: string;
  status: number;
  ms: number;
  cache?: "hit" | "miss" | "partial";
  upstream?: UpstreamLog[];
  partial?: boolean;
  /** a short enum-like outcome code (e.g. a model stop reason or a job summary); never content */
  outcome?: string;
  /** counts only (jobs) */
  counts?: Record<string, number>;
}

/** One line per request. Never pass query text, URLs, bodies, user ids or tokens in here. */
export function logRequest(line: RequestLog): void {
  console.log(JSON.stringify(line));
}

export function logError(fn: string, route: string, e: unknown): void {
  const name = e instanceof Error ? e.name : typeof e;
  const status = e instanceof HttpError ? e.status : 500;
  console.error(JSON.stringify({ fn, route, error: name, status }));
}

// ---- soft deadlines ---------------------------------------------------------------------------
export type Settled<T> = { state: "done"; value: T } | { state: "failed"; error: unknown } | { state: "late" };

/** Wait for `p` up to `ms`. A late promise keeps running; the caller decides what to do with it. */
export function settleWithin<T>(p: Promise<T>, ms: number): Promise<Settled<T>> {
  return new Promise((resolve) => {
    const timer = setTimeout(() => resolve({ state: "late" }), ms);
    p.then(
      (value) => {
        clearTimeout(timer);
        resolve({ state: "done", value });
      },
      (error) => {
        clearTimeout(timer);
        resolve({ state: "failed", error });
      },
    );
  });
}

/** Run `fn` over `items` with at most `limit` in flight; results keep input order. */
export async function mapLimit<T, R>(items: T[], limit: number, fn: (item: T, index: number) => Promise<R>): Promise<R[]> {
  const out = new Array<R>(items.length);
  let next = 0;
  const worker = async () => {
    while (next < items.length) {
      const i = next++;
      out[i] = await fn(items[i], i);
    }
  };
  await Promise.all(Array.from({ length: Math.min(Math.max(limit, 1), items.length) }, worker));
  return out;
}
