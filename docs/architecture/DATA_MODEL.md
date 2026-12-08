# Aftie Data Model

Owner: Data Structure lead. Status: v1 (Stage 2), 2026-12-08.
Implements: `supabase/migrations/20261208000000_stage2_catalog_and_ingest.sql`. The proof is `supabase/tests/rls_test.sql`, run by `scripts/test-rls.sh`: **185 assertions, all passing.**
Inputs: NORTH_STAR (§2 never-list, §3 principles, §10 Data Structure guidance), CAPABILITIES (§6 deltas, §2.3 licensing), SEGMENTS_JTBD (jobs), ARCHITECTURE (§4, §5 and the §11 data needs), DECISIONS D1–D6.

**How to read this doc.** The SQL is the authority on types and constraints. This doc says **why** each table and column exists, and which job (`JTBD id`) or capability (`CAP #`) it serves. A column with no "why" would fail the NORTH_STAR §8 "data minimum" bar, so every column has one. Where I disagree with, or go beyond, another lead's doc, it is listed in §20.

---

## 0. The big calls

1. **The catalog stays one set of tables with `created_by` (NULL = shared, a uuid = private to that user)**, as in Stage 1. The new catalog tables (`event_series`, `performances`) use the same pattern. One RLS shape covers every catalog fact, and "private by default" stays structural.
2. **Provenance on every catalog row:** `source` (where its core facts came from) + `fetched_at` (when they were last confirmed). A CHECK ties them to ownership: private rows are always `source='user'`, and shared rows never are. Licensing eviction, refresh-on-access and the "times from festival timetable" label all read these two columns.
3. **MusicBrainz MBIDs are the canonical join key.** Every source ID lives in `external_ids` under a fixed set of keys, with string values only, and each one has a partial unique index on the shared catalog. A CHECK enforces the key registry.
4. **Dedupe never loses a memory.** `merge_catalog()` folds duplicate shared rows into a survivor, combines a user's two entries (attended beats going; rating, caption and photos are all kept), and writes a **redirect**. Triggers resolve redirects on write, so a Stage 1 phone with an old event id in its offline outbox still lands on the right show.
5. **Ticketmaster rows are a cache.** `evict_licensed_catalog()` deletes TM-only rows 30 days after the show unless a user logged them. If a user did, it drops the TM content (ticket link, image) and keeps only the fact tuple and IDs.
6. **Import candidates and import sessions never reach the server.** They are SwiftData-only (§9). Only a confirmed show becomes a row, an ordinary `entries` row with `added_via` provenance.
7. **Photos:** the server holds one opaque `PHCloudIdentifier` string per attached photo, so attachments survive a new phone. It never holds pixels, EXIF, location or capture time. The device-local `localIdentifier` never leaves the phone (§10). *Approved by the lead, 2026-12-08.*
8. **Consent is data.** `user_settings.aggregate_opt_in` defaults to false and its timestamp is stamped by the server. Aggregates are recomputed from scratch each cycle from opted-in users only. **`aggregate_cells.contributors >= 50` is a table CHECK**, so not even the service role can store a cell below k. That table has no user column.
9. **Fully additive.** No Stage 1 column is dropped, renamed or retyped. Every new column has a default or is nullable, and `ingest_setlistfm` keeps its signature. This was verified by upgrading a populated Stage 1 database and replaying the Stage 1 client's exact writes and its embed query (§19).

---

## 1. ERD (text)

```
                                   auth.users
                                       │ 1
          ┌──────────────┬─────────────┼──────────────┬──────────────┬───────────────┐
          │1             │1            │*             │*             │*              │*
      profiles     user_settings    entries ──────┐  artist_follows push_tokens   notifications_outbox
                   (consent, home,    │ *    │    │      │ *                          │ * event_id, artist_id
                    notify prefs)     │      │1   │*     │                            │
                                      │  entry_photos    │                            │
                                      │  (cloud id only) │                            │
                                      ▼ 1                ▼ 1                          ▼
   event_series 1 ──────* events *──────────────────── artists ◄──────────────────────┘
   (tour|festival|        │  │ venue_id                  ▲ ▲ artist_id (tours)
    residency)            │  └──────────► venues         │ │
        ▲ artist_id ──────┼──────────────────────────────┘ │
                          │1                               │
                          ├──* event_artists *─────────────┤   (lineup + billing order; Stage 1)
                          └──* performances  *─────────────┘   (day, stage, set times; shared or private)

   catalog_redirects (kind, from_id → to_id)       every merged-away id → survivor, forever
   sync_tombstones   (user, entity, row_id, ver)   deletes of user-owned rows, 90 days

   aggregate_cycles 1 ──* aggregate_cells  (event|artist|venue, year, value, contributors ≥ 50; NO user column)
                    1 ──* aggregate_contributions (cycle, user)   ← the contribution log

   Server-only:  events_cache · parse_quota · rate_buckets (unlogged) · upstream_budget · aggregate_cycles
   Insert-only:  analytics_events (Stage 1, own rows readable) · client_diagnostics (no user id, unreadable)
```

Cardinalities: a user has at most one entry per event (`unique(user_id, event_id)`, Stage 1). A festival is **one** `events` row (`type='festival'`, `starts_on..ends_on`), with **many** `performances` across its days. A tour, a festival brand or a residency is one `event_series` row with many events.

---

## 2. Shared catalog vs. private

| Data | Shared catalog (`created_by IS NULL`) | Private to one user |
|---|---|---|
| Venues, artists, events, lineups | Written **only** by the service role (ingest, merge, consensus). Readable by any signed-in user. Never by anon | Manual entries (`created_by = user`). Only the creator reads or writes them |
| Series (tours, festival brands, runs) | From setlist.fm `tour`, Wikidata or TM | A user's own "Barn residency" |
| Performances (set times) | Licensed source, or ≥ 3 **opted-in** users' timetables agreeing (`source='consensus'`), with no user linkage | One user's parsed timetable screenshot |
| Redirects | Readable by all signed-in users (they describe only shared rows) | n/a: shared rows are never merged with private ones |
| Aggregate cells | Readable by all signed-in users. Only ≥ 50-person cells, from opted-in users | n/a |
| Entries, photos, follows, settings, push tokens, tombstones, outbox, contribution log | n/a | **Always private**, own rows only |
| Diagnostics, analytics | n/a | Analytics: own rows readable (export). Diagnostics: no user id and unreadable |

Who can **see** a shared row does not change who **owns** a memory. Every user-to-show fact lives in `entries`, which is private. `entries.is_private` (default true, forever) is the switch for *public display* of an entry later. Contributing anonymously to aggregates is governed separately, by the per-user opt-in (§16).

---

## 3. Conventions

- **Dates and times.** `starts_on`/`ends_on` (`date`) are the canonical **local show day** (`ShowDay`). They drive the lifecycle, the countdown day and the archive order. `starts_at`/`doors_at` (`timestamptz`) are absolute instants used only when a source gives them. A CHECK keeps `starts_at` within ±1 day of the show days, so a timezone parsing bug fails loudly. The venue's IANA `timezone` renders instants as local times ("Doors 7pm" in the venue's zone, whatever zone the phone is in). Decision 5 stands: with no `doors_at`, the client assumes about 8pm doors.
- **IDs:** random `uuid` everywhere and stable forever. Merges never reuse an id; they redirect it.
- **Ownership columns:** `user_id` on user tables, `created_by` on catalog tables. Pin-owner triggers make both immutable.
- **Enums over free text** wherever the set is closed: `catalog_source`, `event_status`, `series_kind`, `follow_source`, `entry_origin`, `notification_kind/status`, `sync_entity`, `aggregate_metric`, `push_environment`. Free text remains only where the real world is open (names, stage names, captions), and it is length-capped.
- **RLS on every table.** `anon` has no grants on anything. Every privileged function has `EXECUTE` revoked from `public, anon, authenticated`, because Supabase's default privileges grant new functions to both roles.

---

## 4. Catalog tables

### 4.1 `venues` (Stage 1, extended)
Serves G1 (search finds it), X1 (day-of logistics), A3 (venue stats, miles), CAP #3 (gazetteer matching).

| Column | Type / constraint | Why |
|---|---|---|
| id, name, city, region, country | Stage 1 | Identity and display ("Brixton, London") |
| lat, lng | Stage 1 | Miles travelled (A3); tour-alert radius (CAP #7); photo-night matching (CAP #3) |
| external_ids | jsonb, **registry CHECK** | Joins to setlist.fm, TM, MusicBrainz place (`mbid`), Wikidata |
| created_by | Stage 1 | Shared vs private |
| **timezone** | text, IANA-shaped CHECK, null | Renders `doors_at`/set times in local time (X1). TM supplies it |
| **source** | `catalog_source`, default `'user'`; CHECK `(created_by is null) = (source <> 'user')` | Provenance; eviction targets TM-origin rows |
| **fetched_at** | timestamptz | Refresh on access; eviction of stale cache rows |
| **row_version** | bigint, trigger-stamped | Incremental sync (§17) |

Indexes: Stage 1 plus `venues_ticketmaster_key`, `venues_mbid_key` (partial unique, shared), `venues_shared_name_idx` (exact match in ingest), `venues_name_trgm_idx` (`pg_trgm`, fuzzy resolve), `venues_version_idx`.
RLS: unchanged from Stage 1 (shared readable by signed-in users; private rows only by their creator; users write only their private rows).
Deferred: `capacity`. It feeds only "before they were big" (CAP #15, Later). It is added with that feature.

### 4.2 `artists` (Stage 1, extended)
Serves A3/S6 ("seen them 7 times"), CAP #7 (alerts), CAP #13 (rarity).

| Column | Why |
|---|---|
| Stage 1 columns | identity |
| **source**, **fetched_at**, **row_version** | as for venues |
| **tour_checked_at** | Round-robin cursor for the nightly `tour-refresh` (ARCHITECTURE §4.5). Service-role use only |

Indexes: `artists_mbid_key` (Stage 1), `artists_ticketmaster_key`, `artists_wikidata_key`, `artists_name_trgm_idx`, `artists_tour_checked_idx` (TM-linked shared artists, oldest-checked first), `artists_version_idx`.

### 4.3 `events` (Stage 1, extended)
Serves G1, C1 (countdown), X1 (doors, set times), B3 (link to the ticket), A1.

| Column | Type / constraint | Why |
|---|---|---|
| Stage 1 columns | | `type` (`show`/`festival`), `starts_on`/`ends_on` (local days), `venue_id`, lineup via `event_artists` |
| **starts_at** | timestamptz null; within ±1 day of the show days | Real countdown to the minute; "On stage 9:15pm" |
| **doors_at** | timestamptz null; `<= starts_at` | Day-of card "Doors 7pm" (X1); countdown target |
| **status** | `event_status` (`scheduled`, `postponed`, `rescheduled`, `cancelled`), default `scheduled` | A "Cancelled" or "New date" badge on a Going show. Alerts skip cancelled and postponed shows |
| **series_id** | → `event_series`, `on delete set null` | Tours, festival brands, runs (§7) |
| **ticket_url** | https-only, ≤ 1000 chars | "Always link out to buy" (CAPABILITIES §2.3). Dropped at eviction |
| **image_url** | https-only, ≤ 1000 chars | Hot-linked TM/JamBase art for search rows. **Never rehosted**, dropped at eviction. Aftie's generative poster is the default |
| **source**, **fetched_at**, **row_version** | | Provenance, eviction, sync |

`external_ids` keys: `setlistfm`, `ticketmaster`, `jambase`, `seatgeek`, `wikidata`, and the legacy `tour` (Stage 1, kept for old clients; superseded by `series_id`).
Indexes: `events_setlistfm_key` (Stage 1), `events_ticketmaster_key`, `events_venue_day_idx` (cross-source matching), `events_series_idx`, `events_shared_source_day_idx` (eviction scan), `events_version_idx`.
RLS: Stage 1's `events_insert`/`events_update` are **recreated** with one more clause: a private event may only point at a `series_id` the user can see. This closes a cross-user reference. The tests prove it.

### 4.4 `event_artists` (Stage 1, unchanged)
The lineup with billing order. The Stage 1 client embeds it, so it stays. A trigger bumps the parent event's `row_version` on any lineup change, so incremental pull sees the change (§17).

### 4.5 `event_series` (new): tours, festival brands, residencies
Serves the Tour Chaser ("a tour object", SEGMENTS §2.4), the Jam Band Archivist ("a run modelled as one object", §2.3), the Festival Lifer ("Glastonbury ×5", §2.2), and S6.

| Column | Type / constraint | Why |
|---|---|---|
| id | uuid | |
| kind | `series_kind`: `tour` / `festival` / `residency` | One table for three grouping needs; the UI copy differs by kind |
| name | text 1–200 | "A Moon Shaped Pool", "Glastonbury", "Dick's 2026" |
| artist_id | → artists, null | Tours and runs belong to an artist. Festival brands do not |
| external_ids | registry CHECK | Wikidata festival or edition, setlist.fm |
| source, fetched_at, created_by, created_at, row_version | | Provenance, privacy and sync, as on every catalog table |

Indexes: `event_series_tour_key` (unique `(artist_id, lower(name))` for shared tours, which is how setlist.fm's `tour` string dedupes), `event_series_wikidata_key`, `event_series_artist_idx`, `event_series_created_by_idx`, `event_series_version_idx`.
RLS: the same as the other catalog tables. Shared rows are readable by signed-in users; private rows only by their creator. Users write only their own private rows, and only point them at artists they can see.

### 4.6 `performances` (new): per-day lineups and set times
Serves X1 and X2 (festival schedule, clash planner, set-time reminders), CAP #5 and #14, and openers at a regular show.

| Column | Type / constraint | Why |
|---|---|---|
| id | uuid | Reminder ids, clash planner |
| event_id | → events, cascade | The show or festival |
| artist_id | → artists, cascade | Who plays |
| day | date; **trigger:** within the event's `starts_on..ends_on` | Per-day lineup. A 01:30 set belongs to the previous festival day, as festivals print it |
| stage | text 1–80, null | Clash planner, "Pyramid 21:00". Stage names are open-world text, so not an enum |
| starts_at, ends_at | timestamptz null; `ends_at > starts_at` | Set times. Null means "on Saturday's lineup, time TBA" |
| source, fetched_at, created_by, created_at, row_version | | Shared from a licence or consensus; private from one user's timetable screenshot |

Indexes: `performances_shared_key` (unique `(event, artist, day, stage)` among shared rows), `performances_private_key` (the same per author), `performances_artist_idx`, `performances_created_by_idx`, `performances_event_version_idx`.
RLS: select a row if (it is shared or yours) **and** you can see its event. Write only your own private rows, on events and artists you can see. The day-check trigger is deliberately `SECURITY INVOKER`, so an error message can never reveal the dates of an event the caller cannot see (§20, security note).
Consensus: `promote_set_time_consensus(min_users ≥ 3)` publishes a shared `source='consensus'` row once ≥ 3 distinct **opted-in** users' private rows agree **exactly** on event, artist, day, stage, start and end, for a shared event and artist. The shared row carries no user linkage. Users' private rows are left untouched (their memory stays theirs). **Consent gate (lead decision):** only timetables from users with `user_settings.aggregate_opt_in = true` count. A non-opted-in user's private timetable never contributes to a promotion, at any count (tested). Trust beats reach.

### 4.7 `catalog_redirects` (new)
Serves the integrity of memory (rubric #2) across dedupe.

| Column | Why |
|---|---|
| kind (`catalog_entity`), from_id, to_id | Where a merged-away id now points. PK `(kind, from_id)`. CHECK `from_id <> to_id` |
| reason (`duplicate`, `source_merge`, `mbid_merge`, `manual_review`) | Audit of why a merge happened |
| merged_at | Audit; the client can pull redirects incrementally |

RLS: readable by any signed-in user, because it only describes shared rows. Written only by `merge_catalog()`. Chains collapse: a later merge re-points earlier redirects to the final survivor.

---

## 5. User tables

### 5.1 `profiles` (Stage 1)
Unchanged, plus `row_version`. Still holds only the optional display name (Decision 4: no email). Settings go in their own table (§5.2), so the Stage 1 `profiles.update` path stays untouched.

### 5.2 `user_settings` (new): consent, home city, notification preferences
One row per user, created by a trigger when the profile is created, and backfilled for existing Stage 1 users.

| Column | Type / default | Why (feature) |
|---|---|---|
| user_id | PK → auth.users, cascade | |
| aggregate_opt_in | bool, **false** | Consent to anonymous aggregate contribution (§16). NORTH_STAR never-list #3 and #10 |
| aggregate_opt_in_at | timestamptz, **server-stamped by trigger**, cleared on opt-out | Proof of when consent was given. A client cannot backdate it (tested) |
| home_city | text ≤ 120, null | Display label: "Alerts near Manchester" |
| home_lat, home_lng | **`numeric(3,1)` / `numeric(4,1)`**; both or neither | Tour-alert radius (CAP #7) and miles (computed on-device). **Coarse by type:** one decimal place is about 11 km, so a precise location *cannot* be stored. The test writes 40.7128 and reads 40.7 |
| notify_tour_alerts | bool, **false** | The only server push. Opt-in, because it needs follows and a token on the server |
| notify_recap_prompt | bool, true | Local "Still ringing?" notification the next morning (CAP #8) |
| notify_on_this_day | bool, true | Local "Five years ago tonight" (CAP #8, S3) |
| notify_set_times | bool, true | Local reminder 15 min before a planned set (CAP #14) |
| updated_at, row_version | | Sync |

Why the three local notification toggles are on the server: they follow the user to a new phone, and the archive is lifelong (principle 10). Local notifications themselves never touch the server.
Side effect, by trigger: turning **tour alerts off** deletes the user's push tokens and **derived** follows (`seen`, `apple_music`). Manual follows remain, because they are the user's explicit intent.
RLS: select, insert and update own row only; no delete (it goes with the account). Pin-owner trigger.

### 5.3 `entries` (Stage 1, extended)
| New column | Why |
|---|---|
| **sets_planned** `uuid[]` (artist ids), default `{}` | Festival clash planner: "the acts I mean to catch" (X2). It drives local set-time reminders |
| **recapped_at** timestamptz | The North-Star metric (Shows Remembered = recap within 7 days) and Recap rate. **Server-stamped:** set at the first rating or caption, frozen after, and cleared if both are removed. Clients cannot write it (tested). Backfilled from `updated_at` for Stage 1 recaps |
| **added_via** `entry_origin` (`search`, `manual`, `share`, `photos`, `calendar`, `setlistfm`, `csv`, `siri`), null | Provenance of the memory: "Added from your photos". It enables **undo-an-import** (delete every row from the last photo scan), and makes import funnels measurable without any extra analytics events. Null means Stage 1 or unknown |
| **row_version** | Sync |

`sets_seen` (Stage 1, `uuid[]`) is now formally defined as **artist ids**, the same as `sets_planned`. Both are capped at 500. A BEFORE trigger resolves any merged-away event or artist id through `catalog_redirects`.
Not added: a denormalised `starts_at` (ARCHITECTURE §11 says "if useful"). The client already denormalises `startsOn` locally, and sorting by instant isn't needed.

### 5.4 `entry_photos` (new): which photos belong to a show
Serves R3 ("best few attached to the show, on-device, never uploaded") and principle 10 (survives a device swap).

| Column | Why |
|---|---|
| id, user_id (default `auth.uid()`), entry_id (→ entries, cascade) | Ownership; it goes when the entry goes |
| **cloud_identifier** text ≤ 255 | Apple's `PHCloudIdentifier.stringValue`. It is opaque, and resolvable **only** inside the user's own iCloud Photo Library on their own devices. It is not a URL and not an image |
| position smallint 0–49 | The cover photo and order on the recap card |
| created_at, row_version | Sync |

**Never stored:** pixels, thumbnails, EXIF, GPS, capture time, `PHAsset.localIdentifier` (it is device-specific and stays in SwiftData). **Posting** a photo (an explicit share to a public page, a later stage) would be a separate Storage object with its own table and consent. Nothing here uploads media.
RLS: own rows only, and only on your own entries (tested: Bob cannot attach to Alice's entry).

### 5.5 `artist_follows` (new): per-artist tour alerts
Serves D1/S6, CAP #7.

| Column | Why |
|---|---|
| user_id, artist_id (PK pair) | Who wants alerts for whom. **Shared-catalog artists only**, because the refresh runs on catalog ids |
| source `follow_source` (`seen`, `apple_music`, `manual`) | Derived follows can be withdrawn wholesale when alerts go off; manual ones are kept. Copy: "Because you've seen them 4 times" |
| alerts bool, true | **Per-artist mute** without losing the follow |
| created_at, row_version | Sync |

RLS: own rows. Insert and update require the artist to be shared, **and** derived sources require `notify_tour_alerts = true`. So the server never learns which artists you've seen or love unless you turned alerts on (tested). A redirect trigger resolves merged artist ids.

### 5.6 `push_tokens` (new)
| Column | Why |
|---|---|
| id, user_id, token (lowercase hex, 64–200), environment (`sandbox`/`production`) | APNs delivery for tour alerts |
| created_at, last_seen_at | Expire tokens unseen for 90 days |

**A token can only exist while tour alerts are on.** The insert policy and `register_push_token()` both check this, and turning alerts off deletes tokens. `register_push_token()` also deletes the same token from any *other* account, so a phone that switches accounts stops getting the previous account's alerts (tested).
Deferred: a `kind` for Live Activity push tokens (CAP #5). Those are per-activity and short-lived, and get their own table when Live Activities ship.

### 5.7 `notifications_outbox` (new, written by the service role)
| Column | Why |
|---|---|
| user_id, kind (`tour_alert`), event_id, artist_id | What to tell whom. `unique(user_id, kind, event_id)`, so nothing is ever sent twice |
| status (`queued`/`sent`/`failed`), created_at, sent_at | Sender state machine (ARCHITECTURE §4.5 `push-send`) |

No payload text is stored; the sender renders copy from the catalog. RLS: the user can read their own rows (transparency and export) and cannot write. Retention: 7 days.

### 5.8 `sync_tombstones` (new): see §17
### 5.9 `aggregate_contributions` (new): see §16

---

## 6. Operational tables

| Table | Access | Columns, and why | Retention |
|---|---|---|---|
| `events_cache` (Stage 1) | service only | Search, setlist and resolve-miss cache | `prune_events_cache()` |
| `analytics_events` (Stage 1) | insert/read/delete own | Enum-only first-party events. **Name list extended** with CAPABILITIES §3 onboarding events: `onboarding_scan_started`, `onboarding_scan_found`, `onboarding_shows_added`, `permission_photos`, `permission_calendar` | **13 months** (new; allows year-over-year comparison) |
| `parse_quota` | service only | `(user_id, day, count)`: the 50/day cap on Claude fallback parses (CAPABILITIES LLM rule 5). `consume_parse_quota()` increments atomically | 2 days |
| `rate_buckets` | service only, **unlogged** | `(user_id, route, tokens, refilled_at)`, per-route token buckets (ARCHITECTURE §4.4). Losing them in a crash only resets limits | until account deletion |
| `upstream_budget` | service only | `(source, window_kind, window_start, used)`: the global TM, setlist.fm and MusicBrainz budget (ARCHITECTURE §4.6) | rolling rows |
| `client_diagnostics` | **insert-only** for signed-in users; nobody reads them back | MetricKit: app_version, os_version, device_class, kind, signature, payload ≤ 16KB. **No user id column exists** (tested) | 90 days |

The functions that use `rate_buckets` and `upstream_budget` (`edge_preflight`, `take_upstream`) belong to ARCHITECTURE's Edge Function work. The tables are ready for them.

---

## 7. Times, festivals and tours

**Start, doors and set times.** A show has up to three facts of increasing precision: the day (`starts_on`, always), doors (`doors_at`) and start (`starts_at`), and per-artist set times (`performances.starts_at/ends_at`). The countdown targets `doors_at` → `starts_at` → 8pm local on `starts_on` (Decision 5). The day-of card shows whichever exist, labelled by `source` ("Times from Ticketmaster" or "Times from festival timetable · check on site" for `consensus`). TM is authoritative for times and status, even on rows that another source originated.

**Festivals.** One `events` row (`type='festival'`, `starts_on..ends_on`, venue = the site). Per-day lineups are `performances` rows with `day` and, when known, `stage`/times. `event_artists` keeps the overall bill for the Stage 1 client and for search. A user's festival is one `entries` row. What they *plan* is `sets_planned`, and what they *caught* is `sets_seen`. "Which days did I go?" is derived from the days of the sets seen, so it needs no column. This matches "a festival counts as one show" (SEGMENTS §1). A festival brand across years is an `event_series(kind='festival')`.

**Tours and runs.** `event_series(kind='tour')` is created automatically from setlist.fm's `tour` string, unique per `(artist, lower(name))`. A residency or run (`kind='residency'`), such as Phish at Dick's, can be private ("my 3-night run") or shared.

---

## 8. Follows and tour alerts: the data flow

1. The user turns on "Tell me when artists I love tour near me", which sets `user_settings.notify_tour_alerts = true`, optionally with a home city (coarse lat/lng).
2. The device writes `artist_follows` for artists the user has seen (`source='seen'`, computed on-device from entries), for opted-in Apple Music library artists (`apple_music`), and for any manual taps. It registers the APNs token through `register_push_token()`.
3. Nightly `tour-refresh` (ARCHITECTURE §4.5) picks distinct followed, TM-linked artists by `tour_checked_at`, calls TM, and runs `ingest_ticketmaster()`, which returns the event ids.
4. `enqueue_tour_alerts(event_ids, radius_km = 250)` fans out **inside Postgres** to rows that match all of these:
   - the follow has `alerts = true`;
   - the user has `notify_tour_alerts` on and has a push token;
   - the show is shared, `scheduled` or `rescheduled`, and in the future;
   - the user has no entry for it yet;
   - the show is within the radius of the home city, if one is set. If the user has a home city but the venue has no coordinates, **we stay quiet** (never nag).

   The insert is unique per (user, kind, event).
5. `push-send` drains `queued` rows.

Tested: Alice (Manchester) is alerted to Co-op Live, but not to LA or to a field 260 km away. A second run queues nothing.

---

## 9. Ingest candidates and import sessions: device-only (decided)

**Decision: they never reach Postgres.** `ImportSession`, `IngestCandidate`, `PendingIngest` and `IngestDismissal` are SwiftData-only models (§18) and are never synced. The reasons:
- A candidate is derived from the raw personal source: a photo cluster's night and place, a calendar event, an email or OCR text. NORTH_STAR §10 says "Avoid storing raw imported sources. Keep only the resulting show references." D5 says ingestion is on-device first. A synced candidate table would be a server-side log of where the user was on which nights, including the nights they *rejected*.
- Only `(venue, date)` lookups cross the wire (CAPABILITIES #3, #9), and those are stateless.
- A **confirmed** candidate becomes an ordinary `entries` row, with `added_via` (`photos`, `calendar`, `share`, `csv` or `setlistfm`) as provenance. Nothing else survives.
- **setlist.fm bulk import** is driven by the device, page by page, through a stateless Edge Function. The username is never stored (CAPABILITIES #6), so there is no server job table.
- **The trade-off:** a dismissal ("not a show") does not follow the user to a new phone, so a full rescan there may re-suggest a dismissed night. We accept that. The alternative, syncing hashed night keys, would still be a server-side list of the user's nights out.

---

## 10. Photos

| Where | What | Leaves the device? |
|---|---|---|
| SwiftData `EntryPhoto.localIdentifier` | `PHAsset.localIdentifier` (fast local fetch) | **Never** |
| SwiftData + `entry_photos.cloud_identifier` | `PHCloudIdentifier` string | Yes, as an opaque id only. It lets a new iPhone on the same iCloud library re-attach the photos |
| Pixels, thumbnails, EXIF, GPS, capture time | | **Never**, by schema: no column can hold them |

**Privacy statement (lead-approved, 2026-12-08; ARCHITECTURE §11 should be updated to match).** The only photo-related value that ever leaves the device is `PHCloudIdentifier.stringValue`, an opaque Apple-issued identifier stored in `entry_photos.cloud_identifier`. It is synced so that a show's photos re-attach on a new iPhone that uses the same iCloud Photo Library. It is not a URL, not an image, and it resolves only inside the user's own library on their own devices. **No pixels, thumbnails, EXIF, GPS/location, capture time or `PHAsset.localIdentifier` are ever sent or stored**; the schema has no column that could hold them. The rows are private (own-rows RLS), deleted with the entry, and deleted with the account. NORTH_STAR never-list #4 ("photos never leave the device unless posted") holds, because an identifier is not the photo.

Posting a photo (Later: a read-only share page) is a separate explicit action. It will add a Storage bucket and a `posts` table, with RLS and its own consent. That is not part of this migration.

---

## 11. Notification preferences

Server push exists for exactly one thing, tour alerts. It is opt-in (`notify_tour_alerts`), with per-artist mute (`artist_follows.alerts`). Everything else is a **local** notification computed on-device by `NotificationPlanner` (ARCHITECTURE §4.7): the recap prompt, on-this-day and set-time reminders. Their toggles sync only so that they survive a new phone. There are no "don't forget!" or re-engagement pushes, and the schema has no `kind` for them (`notification_kind` has a single value). Adding one would need a migration and a review against NORTH_STAR §5.

---

## 12. External-ID strategy

| Key in `external_ids` | Entities | Role |
|---|---|---|
| `mbid` | artists (**canonical join**), venues (MB place), series (rare) | The cross-source identity spine. It is CC0 and stable, and MusicBrainz publishes merge redirects |
| `setlistfm` | events, venues | Past shows and setlists |
| `ticketmaster` | events, venues, artists (attraction id) | Upcoming shows, times, links |
| `wikidata` | artists, venues, series (festival editions) | Crosswalk (MBID ↔ Wikidata ↔ others), festival identity, venue capacity later |
| `jambase`, `seatgeek` | events, venues, artists | Reserved for D3's fallback; no rows yet |
| `apple_music` | artists | Apple Music library seeding (CAP #10) |
| `tour` | events (legacy) | Stage 1 string; superseded by `series_id` |

The rules:
- **Values are strings or null, and keys come from the list above.** The `external_ids_valid()` CHECK is on every catalog table. It exists because Stage 1 clients decode `[String: String?]`: a number would break their decoder, and an unknown key is provenance we can't explain. Both cases are tested.
- **One partial unique index per (table, key)** on shared rows. That makes every ingest idempotent through `ON CONFLICT`.
- **Ingest never overwrites another source's ids.** `external_ids` is merged (`||`). Stage 1's `ingest_setlistfm` overwrote it; that is fixed and tested ("setlist.fm refresh no longer wipes the Ticketmaster id").
- **The origin owns the core facts.** A source updates name, day and venue only on rows it originated (`source` = itself). TM is the exception for times, status, ticket link and image, which it updates on any row it is linked to.

---

## 13. Dedupe and merge

**At ingest (deterministic, conservative).** A match must be **unambiguous**, otherwise a new row is created. A wrong prefill costs more trust than a duplicate we can merge later (NORTH_STAR §10, Capability guidance).
- **Artist:** source id → MBID (attach the new source id to the MBID row) → otherwise a new row. If that MBID is already bound to a *different* TM attraction, the new row is created without the MBID rather than claiming it twice.
- **Venue:** source id → exactly one shared venue with the same `lower(name)` and `lower(city)` that lacks this source's id → otherwise a new row.
- **Event:** source id → exactly one shared event at the same venue, on the same day, with the same headliner, that lacks this source's id → otherwise a new row.

Tested: a TM payload for the Heaton Park night joins the existing setlist.fm event, venue and artist, with no duplicates.

**After ingest: `merge_catalog(kind, loser, winner, reason)` (service role).** It is used by a review job (trigram candidates from `*_name_trgm_idx`, or MusicBrainz merge redirects).
- Both rows must be **shared**. Private rows are never merged into the catalog by the server. A user re-links their own manual event to a catalog event (`ShowStore.relink`, ARCHITECTURE §5.3), which their RLS already allows.
- **Artist merge:** lineups, performances, follows, tours (same-name tours are merged first) and the outbox are re-pointed. `sets_seen`/`sets_planned` are rewritten through the redirect. External ids are unioned, and the winner's ids win on a clash.
- **Event merge:** a user's entries on both rows are **combined**:
  - `attended` beats `going`;
  - the rating is kept;
  - both captions are kept, joined by a blank line;
  - the earliest `recapped_at` is kept;
  - photos move to the combined entry;
  - `is_private` is OR-ed (more private wins).

  The loser entry's deletion writes a tombstone, so the user's other devices drop it. Lineups, performances and the outbox move. Times and links fill gaps in the winner.
- **Venue and series merge:** references are re-pointed, and gaps are filled.
- Every merge writes `catalog_redirects`. **Write-path triggers** on `entries`, `performances` and `artist_follows` resolve redirects *before* RLS and the unique checks run. So a Stage 1 phone's offline upsert with a merged-away event id lands on the survivor and merges into the existing entry (tested).
- Known limit: if both rows carry *different* ids from the **same** source (the source itself has a duplicate), the winner's id is kept, and a later ingest of the loser's id may recreate the row. The review job should then re-merge it, or file the duplicate upstream with the source.

---

## 14. Retention and eviction (licensing-aware)

| Data | Rule | Enforced by |
|---|---|---|
| TM-origin shared event, ended > 30 days ago, **no entry**, no non-TM source id | **Deleted**, with its lineup, performances and outbox rows | `evict_licensed_catalog('30 days')`, daily |
| Any TM-linked event ended > 30 days ago that a user logged, or that another source also knows | **Minimised:** `ticket_url` and `image_url` nulled. The fact tuple (artist, venue, day, times) and the IDs stay, because the user's own record needs them | same |
| TM-origin unreferenced event not refreshed in 90 days (even if upcoming) | Deleted ("reasonable periods" caching) | same, `p_stale` |
| TM-origin artists/venues referenced by nothing (no lineup, performance, follow, series or entry array) | Deleted | same |
| Provenance | `source` and `fetched_at` are kept on every surviving row | schema |
| Search/setlist cache | existing TTLs | `prune_events_cache()` |
| Outbox | 7 days | `prune_stage2()` |
| Push tokens | 90 days unseen; immediately when alerts go off | `prune_stage2()`, trigger |
| Tombstones | 90 days | `prune_stage2()` |
| Parse quota | 2 days | `prune_stage2()` |
| Diagnostics | 90 days | `prune_stage2()` |
| Analytics | 13 months | `prune_stage2()` |
| Aggregate cells | only the latest cycle is kept | `run_aggregate_cycle()` |
| **Account deletion** | Every user table cascades from `auth.users`. Tombstones (deliberately no FK) are purged by an `auth.users` delete trigger. Aggregate contributions cascade, and the next cycle drops the user from every cell | FKs + trigger; tested |

Tested: the unreferenced 2020 TM event, its artist and its venue are deleted. Carol's logged 2020 TM show survives with its link and image removed. Upcoming shows are kept. Eviction writes no user tombstones.
setlist.fm rows are **not** evicted. Their retention depends on the commercial agreement (D6, NEEDS FOUNDER). If that agreement imposes a window, the same function gets a setlist.fm branch.

---

## 15. How stats are computed

**Personal stats are computed on-device only** (`StatsEngine` over SwiftData; CAPABILITIES #4, #12). That covers total shows, artists, venues, cities and countries, most-seen, first and last time, streaks, miles (venue coordinates plus the coarse home point), and Your Year Live. The server has **no** per-user stats table or view, so nothing needs protecting and nothing can leak. The joins they depend on are what the server provides: MBID-normalised artists, merged venues, and `sets_seen` for festival "artists seen".

**Materialised on the server**, in two kinds only:
1. **Aggregate cells** (§16): k ≥ 50, opt-in.
2. **Catalog-level song stats** (`song_stats(artist_id, song, play_count, last_played_on, gap_shows)`, CAP #13). Not created yet. It is derived from setlist.fm history, so it is **blocked on D6** (the commercial licence must allow derived statistics). It holds no user data, and will be a shared, service-written table when it ships.

**Staff metrics** (the North Star, recap rate, countdown coverage) are aggregate SQL run by the service role over `entries` (`status`, `recapped_at`, `starts_on`) and `analytics_events`. They produce counts only. No view is exposed to clients. Supabase's default grants would expose a view, so none were created.

---

## 16. Aggregate opt-in: k-anonymity of 50+, never individual-level

| Piece | Design |
|---|---|
| Consent | `user_settings.aggregate_opt_in`. **Default false**, never pre-ticked, and its timestamp is stamped by the server. Opting out clears the timestamp |
| Input | Only `entries` with `status='attended'` on **shared** catalog rows, from users who are opted in **at the moment the cycle runs**. Private manual events are never read |
| Computation | `run_aggregate_cycle(k)` rebuilds **every** cell from scratch, so nothing is incremental. `k = max(k, 50)`: passing 5 still means 50 (tested) |
| Metrics (`aggregate_metric`) | `event_attendance`, `event_avg_rating` (needs 50 *raters*, not 50 attendees; tested), `artist_attendance_year`, `venue_avg_rating_year` |
| Output | `aggregate_cells(cycle, metric, event or artist or venue, year, value, contributors)`. **There is no user column** (tested via `information_schema`). Counts and contributor numbers are **bucketed down to 10**. Averages are rounded to 0.1 |
| Hard floor | `CHECK (contributors >= 50 AND contributors % 10 = 0)`. Even the service role cannot store a smaller cell (tested) |
| Publication | Only the latest cycle's cells exist. Older cells are deleted when a cycle completes, so opt-out and account deletion take effect at the **next cycle** (tested: Alice opting out drops the 50-person cell to 49, so it is withdrawn) |
| Contribution log | `aggregate_contributions(cycle, user)`. It records *that* a user fed a cycle, never *what*. The user can read their own ("Your nights helped shape December's State of Live"). It cascades on account deletion |
| Access | Cells are readable by signed-in users (they will power in-app Your Year Live context). Partners only ever get cells (NORTH_STAR never-list #3) |
| Differencing | Cycles run at most monthly, and the bucketing blurs single-user changes between cycles. Editorial must not publish two cuts that differ by one dimension value below 50 [policy, not schema] |

---

## 17. Sync support (for ARCHITECTURE §5.2)

- **`row_version bigint`**, from one global sequence (`row_version_seq`), is on `profiles`, `venues`, `artists`, `events`, `event_series`, `performances`, `entries`, `user_settings`, `artist_follows` and `entry_photos`. A BEFORE INSERT/UPDATE trigger stamps it, and clients cannot set it (tested). Clients also have no grant on the sequence. Existing rows were given distinct versions at migration time. A lineup change (`event_artists`) bumps its event.
- **`sync_tombstones(user_id, entity, row_id, row_version, deleted_at)`** is written by AFTER DELETE triggers on every user-owned table, and on private catalog rows. Shared catalog deletes write none, because redirects cover merges and eviction never deletes a row the user referenced. Users can read their own tombstones and cannot write them. Retention is 90 days.
- `pull_changes(since)` and `apply_mutations(batch)` are ARCHITECTURE's RPCs (security invoker). The indexes they need are in place: `(user_id, row_version)` on user tables and `row_version` on catalog tables.

---

## 18. The SwiftData mirror (changes only; Swift is not modified by this work)

Introduce `AftieSchemaV1` (today's models) and `AftieSchemaV2` (below), with a lightweight `MigrationStage` (ARCHITECTURE §5.5). Every new attribute is optional or has a default, so the stage stays lightweight.

| Model | Change | Synced? |
|---|---|---|
| `Venue` | + `timezone: String?`, `source: String`, `fetchedAt: Date?`, `rowVersion: Int64` | yes |
| `Artist` | + `source: String`, `rowVersion: Int64` | yes |
| `LiveEvent` | + `startsAt: Date?`, `doorsAt: Date?`, `statusRaw: String` ("scheduled"), `ticketURL: URL?`, `imageURL: URL?`, `source: String`, `series: EventSeries?`, `performances: [Performance]` (cascade), `rowVersion: Int64`, `catalogSeenAt: Date?` (local-only LRU stamp, ARCHITECTURE §2.3) | yes, except `catalogSeenAt` |
| **`EventSeries`** (new) | `id`, `kindRaw`, `name`, `artist: Artist?`, `externalIDs`, `isPrivate` | yes |
| **`Performance`** (new) | `id`, `event`, `artist`, `day: String` (yyyy-MM-dd), `stage: String?`, `startsAt: Date?`, `endsAt: Date?`, `source: String`, `isPrivate` | yes |
| `Entry` | + `setsPlanned: [UUID]`, `recappedAt: Date?` (read-only mirror; the server stamps it), `addedViaRaw: String?`, `photos: [EntryPhoto]` (cascade), `rowVersion: Int64`, `eventID: UUID` (denormalised and indexed, ARCHITECTURE §2.2) | yes |
| **`EntryPhoto`** (new) | `id`, `entry`, `localIdentifier: String` (**local only**), `cloudIdentifier: String?`, `position: Int` | yes, except `localIdentifier` |
| **`UserSettings`** (new, singleton) | mirrors `user_settings` | yes |
| **`ArtistFollow`** (new) | `artistID`, `sourceRaw`, `alerts` | yes |
| `LocalProfile` | unchanged | yes |
| `PendingMutation` | + `fieldsMask` (ARCHITECTURE §5.3) | local only |
| `CachedSetlist` | unchanged | local only |
| **`SyncCursor`** (new, singleton) | `since: Int64` | local only |
| **`ImportSession`** (new) | `id`, `kindRaw` (photos/calendar/setlistfm/csv/share), `startedAt`, `finishedAt?`, `foundCount`, `addedCount`, `cursor: String?` (e.g. a setlist.fm page) | **local only, never synced (§9)** |
| **`IngestCandidate` / `PendingIngest`** (new) | `id`, `session`, `day`, `artistName?`, `venueName?`, `venueRef?`, `confidence`, `evidenceKinds: [String]` (e.g. `photos`, `calendar`; counts only, no asset ids), `stateRaw` (pending/confirmed/dismissed), `resolvedEventID?` | **local only** |
| **`IngestDismissal`** (new) | `key: String` (SHA-256 of the night key) | **local only** |

Local caches of catalog rows are evicted on the device with the same rule as the server (the `catalogSeenAt` LRU), and a row an entry references is never evicted.

---

## 19. Stage 1 compatibility (verified)

The migration was applied to a database that already held Stage 1 data. Then the Stage 1 client's exact writes were replayed:
- the manual venue upsert on `id`;
- the manual event upsert on `id`;
- the entry upsert on `(user_id, event_id)` with the Stage 1 column set;
- the profile update;
- the analytics insert.

All succeeded. The `EntryDTO.selectQuery` embed resolves, and every `external_ids` value is still a string or null. Backfills worked: one settings row per profile, `source='setlistfm'` on the shared rows, and `recapped_at` on rows that were already recapped.

How each Stage 1 path is protected:
- `source` defaults to `'user'`, which is exactly what a Stage 1 manual row needs.
- Stage 1 never sends `row_version`, `recapped_at` or `added_via`. Triggers own the first two, and the third is nullable.
- `ingest_setlistfm` has the same signature and output.
- `events_insert`/`events_update` were recreated as a strict superset (one extra clause, which only bites on the new `series_id`).
- The `analytics_events` name CHECK was only widened.

---

## 20. For the lead: decisions, deviations and open items

| # | Item | Status |
|---|---|---|
| 1 | **`entry_photos.cloud_identifier` is synced** (opaque `PHCloudIdentifier` only; see §10's privacy statement). **ARCHITECTURE §11 should be updated:** photo references are synced as the cloud identifier; `localIdentifier` stays local-only | **Approved by the lead, 2026-12-08** |
| 2 | Opt-ins and `home_*` live in **`user_settings`**, not `profiles` (ARCHITECTURE says `profiles.home_region` / `patchProfile`). The reasons: a consent row with a server-stamped timestamp, the Stage 1 profile path untouched, and coarse lat/lng instead of a free-text region. ARCHITECTURE's `patchProfile` becomes `patchSettings` | Decided (DATA_MODEL) |
| 3 | `entries.added_via`, not `entries.source`, to avoid confusion with the catalog `source` | Decided |
| 4 | `enqueue_tour_alerts(event_ids uuid[])`, not `(since)`, and a source-specific `ingest_ticketmaster()` beside `ingest_setlistfm()`, not one `ingest_catalog()`. The ids come straight from the ingest result, which is more exact than a timestamp window | Decided; ARCHITECTURE may wrap them |
| 5 | Not built here (ARCHITECTURE-owned logic): `apply_mutations`, `pull_changes`, `edge_preflight`, `take_upstream`, pg_cron schedules. The tables and indexes they need exist | For implementation |
| 6 | Set-time consensus is **gated on `user_settings.aggregate_opt_in`**: only opted-in users' private timetables count toward the 3-user threshold | **Lead decided, 2026-12-08; implemented and tested** |
| 7 | `song_stats` (CAP #13) and `venues.capacity` (CAP #15) are deferred until their features ship. `song_stats` is also blocked on D6 | Deferred |
| 8 | setlist.fm retention depends on the commercial agreement (D6) | **NEEDS FOUNDER** (existing) |
| 9 | Security note: the security-definer write-path helpers (redirect resolution) read only public redirect rows. The performance day check runs as the caller, so it cannot be used to probe private events | Done; tested |

---

## 21. Function reference

| Function | Who | Purpose |
|---|---|---|
| `ingest_setlistfm(jsonb)` | service | Stage 1 signature. Now also handles provenance, tour series, cross-source matching and id merging |
| `ingest_ticketmaster(jsonb)` | service | Upcoming catalog upsert with dedupe; returns `(ticketmaster_id, event_id)` |
| `merge_catalog(kind, loser, winner, reason)` | service | §13 |
| `evict_licensed_catalog(grace, stale)` | service | §14 |
| `enqueue_tour_alerts(event_ids, radius_km)` | service | §8 |
| `promote_set_time_consensus(min_users ≥ 3)` | service | §4.6; opted-in users only |
| `run_aggregate_cycle(k ≥ 50)` | service | §16 |
| `consume_parse_quota(user, limit)` | service | Atomic daily cap |
| `prune_stage2()` | service | Housekeeping (§14) |
| `catalog_match_venue/event(...)` | service | Unambiguous matching helpers |
| `register_push_token(token, env)` | authenticated | Upsert own token; claims it from any other account; refused while alerts are off |
| `resolve_catalog_id(kind, id)`, `resolve_artist_ids(ids)` | authenticated | Map stale ids to survivors (also used by triggers) |

---

## 22. Test coverage (`supabase/tests/rls_test.sql`)

Stage 1's 32 assertions are unchanged. Stage 2 adds 153. Run: `scripts/test-rls.sh` → `ALL RLS TESTS PASSED`.
- **Cross-user reads** of Alice's settings, follows, tokens, photo refs, outbox, private timetable, private series, tombstones and contribution log: Bob gets nothing. **Cross-user writes** (update/delete) are silent no-ops, and the rows are verified intact afterwards.
- **Forgery rejected:** settings, follows, tokens and photos as Alice; following a private artist; derived follows or tokens while alerts are off; shared performances or series; pointing at a private series; private rows claiming a licensed source; writing redirects, aggregates, contributions, the outbox or tombstones; drawing from the sequence; backdating `recapped_at` or the opt-in time.
- **Service-role-only:** `parse_quota`, `aggregate_cycles`, `rate_buckets`, `upstream_budget`, `client_diagnostics` (reads), and every privileged function, are all rejected for Bob.
- **anon:** denied on all 16 new tables and on `register_push_token`.
- **Behaviour:**
  - TM↔setlist.fm dedupe, idempotent ingest, and ids no longer wiped;
  - festival multi-day rows, per-day set validation, and consensus at 3 but not 2, and **never from a non-opted-in user** (3 agreeing timetables, one not opted in: nothing promoted; it is promoted only after that user opts in);
  - eviction (delete, minimise, keep upcoming);
  - event and artist merges that keep memories, plus Stage 1 stale-id upserts;
  - tour-alert radius and idempotency; alerts-off cleanup; account-switch token claim;
  - k = 50 threshold, rater threshold, k floor, opt-out withdrawal, no user column;
  - parse quota;
  - a full account deletion leaves no Stage 2 rows and no tombstones.
- **Mutation checks** (each run, then reverted byte-for-byte), and the test that caught each:

  | Mutation | Failing test |
  |---|---|
  | `user_settings_select` loosened to `using (true)` | `FAIL: Bob sees only his own settings` |
  | `performances_select` stops checking `created_by` | `FAIL: Bob cannot see Alice's private timetable` |
  | `parse_quota` revoke removed | `FAIL: parse_quota is service-role only (statement was allowed)` |
  | `artist_follows_select` loosened to `using (true)`, on the final migration | `FAIL: Bob cannot read Alice's follows` |
  | Opt-in join removed from `promote_set_time_consensus()` | `FAIL: a non-opted-in user's private timetable never counts toward consensus` |
