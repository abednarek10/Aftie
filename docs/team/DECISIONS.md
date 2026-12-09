# Decision log
Decisions the lead made on the founder's behalf, plus those that are waiting on the founder.

| # | Date | Decision | Why | Status |
|---|---|---|---|---|
| D1 | 2026-12-09 | FOUNDER: no ads, ever. A paywall is allowed. Lead's scope for it: logging, countdown, the archive and export of your own data stay free (never hold someone's memories hostage). **Aftie Plus** subscription for premium value: full photo/calendar history import beyond the first year, deep stats, the deluxe Year Live, festival planner/clash tools, unlimited tour alerts, premium share-card styles | Founder decision 2026-12-09; scope per NORTH_STAR trust rubric | FOUNDER DECIDED (scope may be vetoed) |
| D2 | 2026-12-08 | Beachhead is "The Regular" (15–60 shows/yr, multi-genre city fan); lighthouse community is jam-band archivists | SEGMENTS_JTBD | Decided |
| D3 | 2026-12-08 | Upcoming events: Ticketmaster Discovery API (free) + JamBase (see D6) merged, deduped by MBID/venue+date | CAPABILITIES | Decided (superseded in part by D6) |
| D4 | 2026-12-08 | Music service: Apple Music (MusicKit). Spotify is deep-links only for now | Spotify dev-mode caps since Feb 2026 | Decided |
| D5 | 2026-12-08 | No Gmail OAuth, no background GPS, no photo uploads for recognition. Ingestion is on-device first; Claude parsing only on user-initiated, stripped text with no retention | Privacy principle | Decided |
| D6 | 2026-12-09 | Data licensing = BOTH: JamBase (~$500–600/mo, startup tier) is the commercial backbone for past and upcoming shows; ask setlist.fm for a setlist-only licence. If they decline, setlists become a live link-out (no caching) | Unblocks launch without depending on setlist.fm saying yes | FOUNDER DECIDED; founder sends outreach (drafts in docs/team/outreach/) |
| D7 | 2026-12-08 | The `parse` Edge Function defaults to `claude-haiku-5-5`, escalating to `claude-opus-5-5` only when fixture accuracy demands it | Extraction from short, redacted text is a simple task; cost matters at scale | Decided |
| D8 | 2026-12-08 | Architecture: one local package AftieKit (Core/Ingest/Design); Sync v2 (batched, field patches, incremental pull, tombstones); milestones M0–M14 | ARCHITECTURE.md | Decided |
| D9 | 2026-12-08 | IA: two screens (Home + Show), no tabs; everything else is a dismissable layer. Search has one field and the date decides the status (the toggle is removed). The archive is a wall of ticket stubs. Rating is a 5-bar meter stored as 1–10 | DESIGN.md | Decided |
| D10 | 2026-12-08 | "Find my shows" (on-device photo + calendar scan) moves from Next into Now. The first 60 seconds is the #1 moment of truth, so it can't wait | SEGMENTS_JTBD moments of truth | Decided |
| D11 | 2026-12-08 | Year-end recap working name "Your Year Live"; trademark/conflict check before Dec 2027 launch, fallback "Your Year in Shows" | Avoid confusion with Live Nation "Year in Live" | Decided, check pending |
| D12 | 2026-12-08 | Photo references sync only as the opaque PHCloudIdentifier string (so they survive a device swap); no pixels/EXIF/location ever leave the device. ARCHITECTURE §11 is superseded on this point | Lifelong means lifelong, without breaking privacy | Decided |
| D13 | 2026-12-08 | Crowd-sourced set-time consensus counts only aggregate-opted-in users | Trust > reach | Decided |
| D14 | 2026-12-09 | Ticketmaster key stored by the founder as Supabase secret TICKETMASTER_API_KEY | Decision 2 | Done |
