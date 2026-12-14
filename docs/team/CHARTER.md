# Aftie — Team Charter

Owner: the founder (the user). Operator: Claude (lead), running a team of agents with limited oversight.
The founder expects updates and is asked only for decisions that truly need them.

## The brief (founder's words, condensed)
- Native iOS app for **concert heads**: people who go to dozens of shows and several festivals a year and feel empty without live music. It's their **lifelong live-music home**.
- Core object: a **SHOW**, with a lifecycle of GOING → COUNTDOWN → DAY-OF → RECAP (rate/caption/photos) → ARCHIVE.
- The product sits at the core of a **music media empire**. The experience must be extraordinary: "100x faster, more effective and more user-friendly than you think it could be."
- **Radical simplicity in UI/UX. Hide the complexity in data ingestion and value generation underneath.**
- Principles: jaw-dropping first impression, with no blank states. Speed: adding a show takes under 10s. Trust and privacy by architecture: minimum collection, private by default, photos never uploaded unless explicitly posted. Editorial music-magazine design: dark-first, bold type, generous motion, tactile haptics, a premium object.
- Stack (keep unless there's a strong reason): SwiftUI iOS 17+, Swift Concurrency, SwiftData, Supabase (Postgres, Auth with Apple only, Storage, Edge Functions), RLS everywhere, WidgetKit, Live Activities later. API keys only in Edge Function secrets.

## Current state (Stage 1, shipped and CI green)
See /README.md. Schema + RLS (proven by test), the `events` Edge Function (setlist.fm search/setlist with cache), the SwiftUI app (Apple sign-in, Home with Up next/Archive, add-a-show via search or 4-field manual entry, show detail, offline outbox sync, lifecycle promotion), the countdown widget, and first-party analytics. CI builds and tests iOS on macOS.

## Decisions already made (by the lead, on the founder's behalf)
1. Supabase publishable key in the binary is allowed (public by design, RLS is the boundary). No other keys.
2. `created_by` on catalog tables keeps manual entries private. Keep.
3. `analytics_events` and service-role `ingest_setlistfm` stay.
4. Apple sign-in requests name + email (Supabase needs email); email is never copied into app tables.
5. Countdown defaults to ~8pm doors when the time is unknown; use real times when a source provides them. The countdown window is 30 days.
6. Shared-catalog (sourced) events are read-only; manual events are editable.
7. Upcoming-events source: OPEN. To be decided from the Capability research.

## Organisation
| Role | Output |
|---|---|
| Mission & Vision lead | docs/strategy/NORTH_STAR.md: mission, vision, principles, decision rubric, metrics. Steers everyone. |
| CCO team: Voice of Customer | docs/customer/VOICE.md + LEXICON.md |
| CCO team: Competitive & reviews | docs/customer/COMPETITIVE.md |
| CCO team: Segments & jobs-to-be-done | docs/customer/SEGMENTS_JTBD.md |
| Capability lead (data ingestion & value generation) | docs/product/CAPABILITIES.md |
| Product Design lead | docs/product/DESIGN.md (IA, flows, screens, copy, motion) |
| Architecture lead | docs/architecture/ARCHITECTURE.md |
| Data Structure lead | docs/architecture/DATA_MODEL.md + migration plan |
| Lead (Claude) | Synthesis, docs/team/ROADMAP.md, DECISIONS.md, implementation, founder updates |

## Operating rules
- Research and design agents write only their own docs files. They never touch app code.
- Cite sources for factual or customer claims (URL + short quote). Mark speculation as such.
- Simplicity test for every proposal: can a first-time user do it without reading anything? If not, hide it or cut it.
- Privacy test: does it collect anything we don't need? Is it private by default? Does anything leave the device without explicit intent?

## Operating mode: lean (from 2026-12-14, founder directive)
Token budget is a hard constraint. Quality bar unchanged.
1. **No parallel or background agents by default.** The lead builds directly. Each agent re-read thousands of lines of docs and code (300–600k tokens per agent). An agent is spawned only for a self-contained mechanical task, on a cheaper model, with the exact files named.
2. **Specs are frozen.** No new research or spec documents. Docs are consulted by section (grep), never re-read whole.
3. **Ship the MVP, then learn.** Scope is cut to what a TestFlight user needs (see ROADMAP "MVP path"). Everything else waits for real usage data.
4. **Cheap CI loop.** One batched push per coherent change. On red, read only `error:` / failing-test lines. No polling loops: check CI once when returning to it.
5. **Targeted reading and editing.** grep and line ranges instead of whole files; small diffs instead of rewrites.
6. **Short updates.** Outcome, blockers, next step.
