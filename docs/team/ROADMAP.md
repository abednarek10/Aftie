# Build roadmap
This merges NORTH_STAR, DESIGN, ARCHITECTURE (milestones M0–M14), DATA_MODEL and CAPABILITIES. The lead owns it.
Rule: every milestone ships only when CI is green (iOS build + tests on macOS, RLS proof, Deno check/tests, secret scans) and its acceptance checks from ARCHITECTURE §9 / DESIGN pass.

Two streams run in parallel. iOS is serial, because it all lives in one project. Backend touches only `supabase/`.

## Wave A (now)
| Stream | Milestones | Notes |
|---|---|---|
| iOS | **M0** AftieKit package split + CI gates; **M1** launch path (nothing before first frame), MetricKit, UI-test target; **design foundation** (DESIGN §5 tokens, type scale, contrast fix, stub component, no-spinner primitives) | No user-visible behaviour change beyond the design tokens |
| Backend | **M2-server** `apply_mutations`, `pull_changes`, `edge_preflight`, `take_upstream`; **M3** Ticketmaster mapper + `ingest_ticketmaster` wiring, merged search (setlist.fm + TM) with dedupe, `/resolve`, `/resolve-url` | API keys server-only; licensing-safe caching per DATA_MODEL |

## Wave B
| iOS | **M2-client** Sync v2; **M4** local-first search; **new IA**: Home timeline + Show (DESIGN §1–4), one search field where the date decides, stub archive, 5-bar rating |
| Backend | `parse` function (Claude haiku, redaction, quota); `jobs` (eviction, tour refresh, push sender); **fix `pull_changes` paging gap** (a row whose transaction commits late can be skipped; page by commit-ordered sequence instead); JamBase source once licensed (D6) |

## Wave C
| iOS | **M5** ingest core + Share Extension; **M6** OCR / on-device model / Claude fallback; **M8** Find my shows (photos + calendar + venue gazetteer + reveal), pulled forward by D10; **M7** setlist.fm attended + CSV import |

## Wave D
| iOS | **M9** stats ("Show #N", most-seen, firsts); **M10** recap prompts (walk-out notification, morning-after) + On this day; settings/export/delete; share composer |

## Wave E
| iOS | **M11** day-of card + Live Activity; **M12** tour alerts + APNs; **M13** Apple Music; **M14** App Intents/Siri/Spotlight/Lock Screen widgets |

## Later
Your Year Live (Dec 2027), festival clash grid, rare-song tags (pending the setlist.fm licence, D6), "saw them before they were big".

## Blocked on the founder
- D6 data licensing (setlist.fm commercial and/or JamBase). Development continues on setlist.fm + Ticketmaster; not cleared for public launch.
- A Ticketmaster Discovery API key must be set as an Edge Function secret before M3 can be exercised live (code + fixture tests don't need it).

## MVP path (lean mode, 2026-12-14): supersedes the order of waves C–E
Done: A, B, C1 (Find my shows). Remaining, in order, and nothing else until TestFlight feedback:
1. **C2, capture:** Share Extension (links, .pkpass, screenshots via on-device OCR, server `parse` fallback). setlist.fm username import.
2. **D-lite, memory:** walk-out and morning-after recap notifications (local), On this day, the "Show #N" + top-3 stats row, Settings export/delete account.
3. **Release plumbing:** signing, TestFlight, privacy manifest, App Store privacy labels.
Deferred until users ask: Live Activity and day-of card extras, tour alerts/APNs, Apple Music, Siri/App Intents, festival clash tools, Your Year Live, aggregates/editorial, the Aftie Plus purchase flow (the entitlement stub stays).
