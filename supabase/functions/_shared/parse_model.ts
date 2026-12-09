// The model call behind the `parse` Edge Function (ARCHITECTURE §4.3, DECISIONS D7).
// Pure request building and response validation, plus a fetch wrapper that takes the fetch function
// as a parameter so it can be tested without a network. No runtime-specific APIs.
//
// Privacy: the caller passes text that has already been through parse_redact.ts. Nothing here logs,
// stores or echoes the request or the response body; errors carry only a status code.

export const DEFAULT_PARSE_MODEL = "claude-haiku-5-5";
export const ANTHROPIC_URL = "https://api.anthropic.com/v1/messages";
export const ANTHROPIC_VERSION = "2023-06-01";
export const MAX_CANDIDATES = 10;

/** One show the text describes. Unknown fields are null; never guessed. */
export interface ShowCandidate {
  artist: string | null;
  venue: string | null;
  city: string | null;
  /** YYYY-MM-DD */
  day: string;
  /** HH:MM, 24h, local to the venue */
  start_time: string | null;
  doors_time: string | null;
  /** 0..1, the model's own estimate */
  confidence: number;
}

export type TextSource = "ocr" | "email" | "paste";

const nullable = (type: "string" | "number") => ({ anyOf: [{ type }, { type: "null" }] });

/** Structured-output schema (output_config.format). Kept to the supported subset: no numeric bounds or patterns; validated below instead. */
export const SHOWS_SCHEMA = {
  type: "object",
  properties: {
    shows: {
      type: "array",
      items: {
        type: "object",
        properties: {
          artist: nullable("string"),
          venue: nullable("string"),
          city: nullable("string"),
          day: nullable("string"),
          start_time: nullable("string"),
          doors_time: nullable("string"),
          confidence: { type: "number" },
        },
        required: ["artist", "venue", "city", "day", "start_time", "doors_time", "confidence"],
        additionalProperties: false,
      },
    },
  },
  required: ["shows"],
  additionalProperties: false,
} as const;

// Fixed, so it is identical on every request (prompt-cache friendly). Per-request facts (today's
// date, the kind of text) go in the user turn.
export const SYSTEM_PROMPT = [
  "You read text a person shared from a concert ticket, a ticket email, a screenshot (OCR text) or a note,",
  "and list the live music shows it describes.",
  "Personal details were removed before you see the text and replaced with placeholders such as [name],",
  "[email], [reference], [seat] or [address]; ignore them.",
  "For each distinct show give: artist (the headliner as written; for a festival, the festival name),",
  "venue, city, day as YYYY-MM-DD, start_time and doors_time as 24-hour HH:MM in the venue's local time,",
  "and confidence from 0 to 1 that this show is right.",
  "Use null for anything the text does not state. Do not guess or fill in from general knowledge.",
  "If a date has no year, choose the year that puts it nearest after the reference date unless the text says otherwise.",
  "If the text describes no show, return an empty list.",
].join(" ");

export interface AnthropicRequest {
  model: string;
  max_tokens: number;
  system: string;
  messages: { role: "user"; content: { type: "text"; text: string }[] }[];
  output_config: { effort: "low"; format: { type: "json_schema"; schema: typeof SHOWS_SCHEMA } };
}

export function buildRequest(model: string, redactedText: string, today: string, source: TextSource): AnthropicRequest {
  const kind = source === "ocr" ? "OCR text of a ticket or screenshot" : source === "email" ? "an email" : "pasted text";
  return {
    model,
    max_tokens: 2048,
    system: SYSTEM_PROMPT,
    messages: [{
      role: "user",
      content: [{ type: "text", text: `Reference date: ${today}\nKind of text: ${kind}\n\n<text>\n${redactedText}\n</text>` }],
    }],
    output_config: { effort: "low", format: { type: "json_schema", schema: SHOWS_SCHEMA } },
  };
}

// ---- validation -------------------------------------------------------------------------------------
const ISO_DAY = /^(\d{4})-(\d{2})-(\d{2})$/;
const HHMM = /^([01]?\d|2[0-3]):([0-5]\d)$/;

function cleanStr(v: unknown, max = 200): string | null {
  if (typeof v !== "string") return null;
  const s = v.replace(/\s+/g, " ").trim();
  if (!s || /^\[[a-z]+\]$/.test(s)) return null; // a redaction placeholder is not a fact
  return s.slice(0, max);
}

function cleanDay(v: unknown): string | null {
  const m = typeof v === "string" ? ISO_DAY.exec(v.trim()) : null;
  if (!m) return null;
  const d = new Date(Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3])));
  if (d.getUTCFullYear() !== Number(m[1]) || d.getUTCMonth() !== Number(m[2]) - 1 || d.getUTCDate() !== Number(m[3])) return null;
  if (Number(m[1]) < 1950 || Number(m[1]) > 2100) return null;
  return v as string;
}

function cleanTime(v: unknown): string | null {
  const m = typeof v === "string" ? HHMM.exec(v.trim()) : null;
  return m ? `${m[1].padStart(2, "0")}:${m[2]}` : null;
}

/** Keep only well-formed candidates: a valid day and an artist or a venue. Deduped, at most MAX_CANDIDATES. */
export function validateCandidates(raw: unknown): ShowCandidate[] {
  const shows = (raw && typeof raw === "object" ? (raw as { shows?: unknown }).shows : null);
  if (!Array.isArray(shows)) return [];
  const out: ShowCandidate[] = [];
  const seen = new Set<string>();
  for (const s of shows) {
    if (!s || typeof s !== "object") continue;
    const r = s as Record<string, unknown>;
    const day = cleanDay(r.day);
    const artist = cleanStr(r.artist);
    const venue = cleanStr(r.venue);
    if (!day || (!artist && !venue)) continue;
    const c: ShowCandidate = {
      artist,
      venue,
      city: cleanStr(r.city, 120),
      day,
      start_time: cleanTime(r.start_time),
      doors_time: cleanTime(r.doors_time),
      confidence: typeof r.confidence === "number" && Number.isFinite(r.confidence)
        ? Math.round(Math.min(Math.max(r.confidence, 0), 1) * 100) / 100
        : 0.5,
    };
    const key = `${(artist ?? "").toLowerCase()}|${(venue ?? "").toLowerCase()}|${day}`;
    if (seen.has(key)) continue;
    seen.add(key);
    out.push(c);
    if (out.length >= MAX_CANDIDATES) break;
  }
  return out;
}

// ---- the call --------------------------------------------------------------------------------------
export type ModelOutcome =
  | { kind: "ok"; candidates: ShowCandidate[]; stop: string }
  | { kind: "refused" }
  | { kind: "unavailable"; reason: "timeout" | "upstream_error" | "rate_limited" | "auth" | "bad_request" | "malformed" | "truncated"; status?: number };

interface MessageResponse {
  stop_reason?: string | null;
  content?: { type: string; text?: string }[];
}

/** Read a Messages API response body. Never throws; never returns any text from the body. */
export function readResponse(body: unknown): ModelOutcome {
  const r = (body ?? {}) as MessageResponse;
  if (r.stop_reason === "refusal") return { kind: "refused" };
  if (r.stop_reason === "max_tokens") return { kind: "unavailable", reason: "truncated" };
  const text = (r.content ?? []).find((b) => b && b.type === "text" && typeof b.text === "string")?.text;
  if (!text) return { kind: "unavailable", reason: "malformed" };
  let parsed: unknown;
  try {
    parsed = JSON.parse(text);
  } catch {
    return { kind: "unavailable", reason: "malformed" };
  }
  return { kind: "ok", candidates: validateCandidates(parsed), stop: String(r.stop_reason ?? "end_turn") };
}

export type FetchLike = (url: string, init: { method: string; headers: Record<string, string>; body: string; signal?: AbortSignal }) => Promise<{
  status: number;
  ok: boolean;
  json(): Promise<unknown>;
  body?: { cancel(): Promise<void> } | null;
}>;

/**
 * POST the request; one retry on 429/5xx/529 while time remains. totalMs bounds both attempts.
 * The key goes only in the x-api-key header.
 */
export async function callModel(
  fetchFn: FetchLike,
  apiKey: string,
  req: AnthropicRequest,
  opts: { totalMs?: number; retryDelayMs?: number; now?: () => number } = {},
): Promise<ModelOutcome> {
  const now = opts.now ?? Date.now;
  const deadline = now() + (opts.totalMs ?? 8000);
  const payload = JSON.stringify(req);
  let last: ModelOutcome = { kind: "unavailable", reason: "upstream_error" };
  for (let attempt = 0; attempt < 2; attempt++) {
    const left = deadline - now();
    if (left < 500) return attempt === 0 ? { kind: "unavailable", reason: "timeout" } : last;
    let res;
    try {
      res = await fetchFn(ANTHROPIC_URL, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-api-key": apiKey,
          "anthropic-version": ANTHROPIC_VERSION,
        },
        body: payload,
        signal: AbortSignal.timeout(left),
      });
    } catch (e) {
      const timeout = e instanceof Error && (e.name === "TimeoutError" || e.name === "AbortError");
      return { kind: "unavailable", reason: timeout ? "timeout" : "upstream_error" };
    }
    if (res.ok) {
      let body: unknown;
      try {
        body = await res.json();
      } catch {
        return { kind: "unavailable", reason: "malformed" };
      }
      return readResponse(body);
    }
    await res.body?.cancel().catch(() => {});
    const s = res.status;
    if (s === 401 || s === 403) return { kind: "unavailable", reason: "auth", status: s };
    if (s === 400 || s === 404 || s === 413 || s === 422) return { kind: "unavailable", reason: "bad_request", status: s };
    last = { kind: "unavailable", reason: s === 429 ? "rate_limited" : "upstream_error", status: s };
    if (!(s === 429 || s >= 500)) return last;
    if (attempt === 0 && opts.retryDelayMs !== 0) await new Promise((r) => setTimeout(r, opts.retryDelayMs ?? 400));
  }
  return last;
}
