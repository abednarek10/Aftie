# Aftie — Capabilities: data ingestion and value generation

Owner: Capability lead. Status: v1 recommendation for the lead (Decision 7, "upcoming-events source", is answered in §2).
Date: 2026-12-08.

> **The founder's mandate:** "Focus heavily on simplicity in UI/UX, hiding complexity in data ingestion and value generation underneath."
> **The rule this doc applies:** the user does one obvious thing, such as tapping a button, sharing a screenshot or granting one permission, and the machinery handles the rest. Anything that needs explaining gets hidden or cut.

**How to read the citations.** Sources are cited inline. **[unverified]** marks a claim I could not confirm from a primary source. **[memory]** marks platform knowledge I am confident of but did not re-check this session. Method note: this session's network blocked direct page fetches (developer.ticketmaster.com, bandsintown.com, songkick.com and others did not resolve). Terms and limits therefore come from search-engine excerpts of the primary pages. Every row marked "verify" in §2.4 must be re-read on the live page before a contract or launch.

---

## 0. What already exists (Stage 1) and what it implies

- **Catalog.** `venues` / `artists` / `events` / `event_artists` each have `external_ids jsonb` and a `created_by` column (NULL means the shared catalog). The `events` Edge Function proxies setlist.fm search and setlist calls, caches responses in `events_cache`, and upserts results through `ingest_setlistfm()` (`supabase/functions/events/index.ts`, `supabase/migrations/20261112000000_stage1_core.sql`). **Implication:** a new source can be added as another `ingest_<source>()` plus mapping in `_shared/`, keyed on `external_ids->>'<source>'`. No schema rewrite is needed.
- **Entries.** `entries` hold a user's private relationship to an event (status, rating, caption, sets_seen), with `is_private=true` by default. **Implication:** everything ingested automatically (photos, calendar, email) should end as an ordinary `entries` row after the user confirms it, never as a new kind of record.
- **Data shape.** Dates are stored as `date`, and the countdown assumes ~8pm doors until a real time exists. **Implication:** sources that provide `doors`/`start` times (Ticketmaster, JamBase, Wallet passes) should fill a new nullable `events.starts_at timestamptz` plus `doors_at`. Set times belong in a separate `performances` table (event_id, artist_id, stage, starts_at, ends_at); see DATA_MODEL.
- **The setlist.fm licence is non-commercial.** The setlist.fm terms grant a licence "for non-commercial purposes only" ([setlist.fm API terms](https://www.setlist.fm/help/api-terms)). Aftie is a commercial product, so **a commercial agreement with setlist.fm is a launch blocker for what Stage 1 already ships.** Contact them now (see Risks, §5).

---

## 1. Ranked capability list

The rank is impact × (1/effort), adjusted for privacy and terms risk. Effort: S = under a week, M = 1–3 weeks, L = more than 3 weeks for one engineer. Impact runs from 1 to 5.

### Summary table

| # | Capability | Magic in one line | Effort | Impact |
|---|---|---|---|---|
| 1 | Universal upcoming catalog (Ticketmaster + setlist.fm) | "Type three letters, tap, done." | M | 5 |
| 2 | Share-anything into Aftie | "Share a ticket screenshot, link, email or Wallet pass, and the show appears." | M | 5 |
| 3 | Photo-history scan | "We found 37 nights out in your photos." | L | 5 |
| 4 | Lifetime stats ("Your Live Life") | "412 shows, 9,800 miles, Phish ×31, all computed for you." | M | 5 |
| 5 | Day-of card + Live Activity | "Doors in 2h 14m · Lot B · 18° and dry · Leave by 6:40." | M | 5 |
| 6 | Bulk import (setlist.fm attended, CSV, Concert Archives) | "Type your setlist.fm username and your whole history arrives." | S | 4 |
| 7 | Tour alerts for artists you've seen or love | "Big Thief just announced Brixton. You've seen them 4 times." | M | 5 |
| 8 | Post-show recap prompt + "On this day" memories | "How was it?" arrives the next morning, then "3 years ago tonight…" | S | 4 |
| 9 | Calendar scan | "We spotted 6 concerts in your calendar. Add them?" | S | 3 |
| 10 | Apple Music seeding + setlist-to-playlist | "Turn last night's setlist into a playlist in one tap." | M | 4 |
| 11 | Siri / App Intents / Spotlight / widgets / StandBy | "Hey Siri, I'm going to see Fontaines on Friday." | M | 3 |
| 12 | Yearly "Wrapped" recap | "Your 2026 in live music", a shareable editorial story. | M | 4 |
| 13 | Rare-song / bustout detection | "You heard 'Harpua', last played 412 shows ago." | M | 4 |
| 14 | Festival lineup + clash planner + set-time reminders | "Tap the acts you want. We'll build your day and buzz you 15 min before." | L | 4 |
| 15 | "Saw them before they were big" | "You saw Chappell Roan in a 250-cap room. She now plays 20,000-cap arenas." | M | 3 |
| 16 | Private forwarding address | "Forward any ticket email to your private Aftie address." | M | 3 |
| 17 | Apple Watch complication + day-of glance | "Your wrist knows set times." | M | 2 |

---

### 1. Universal upcoming catalog (search → tap → added)
- **Magic:** any upcoming show or festival on earth is three letters and one tap away, already filled in with times, venue and poster.
- **Hidden machinery:** the `events` Edge Function fans out to the Ticketmaster Discovery API (upcoming) and setlist.fm (past) in parallel, merges results, de-duplicates on (artist MBID or normalised name, venue, date), ranks them by proximity to the user's coarse city and by artists they've seen, and upserts into the shared catalog through `ingest_ticketmaster()`. Results are cached per query in `events_cache` (TTL 6h upcoming, 30d past).
- **Data sources:** Ticketmaster Discovery v2 (primary), SeatGeek (US gap-fill), setlist.fm (past and confirmation), MusicBrainz (artist MBIDs for joining, CC0 core data). See §2.
- **Privacy posture:** the query text and an optional coarse location (a city the user chose, not GPS) go to our Edge Function. Third parties see our server, never the user. The query is not stored against the user.
- **Implementation sketch:** add `_shared/ticketmaster.ts` (pure mapping + tests, mirroring `setlistfm.ts`) and an `ingest_ticketmaster(items jsonb)` SQL function for the service role. Extend `events.external_ids` with `ticketmaster`, `seatgeek` and `mbid`. The iOS client needs no change beyond richer result rows (time, image).
- **Effort / impact:** M / 5.
- **Risks / terms:** Ticketmaster allows caching only "for reasonable periods in order to provide the service" and may block apps whose calls are "not primarily in response to direct user actions" ([TM terms, via search excerpt](https://developer.ticketmaster.com/support/terms-of-use/)). That clause shapes alert design (capability #7). TM also prohibits apps that replicate "the unique essential user experience of Ticketmaster.com" ([same](https://developer.ticketmaster.com/support/terms-of-use/)). Aftie is not a ticketing app, so we should always deep-link out to buy and never show inventory or prices as a store.

### 2. Share-anything into Aftie (Share Extension + on-device parsing)
- **Magic:** from Photos, Mail, Safari, the Ticketmaster/DICE/AXS apps or Wallet, tap Share → Aftie, and a confirmation card shows "Wet Leg · O2 Academy Brixton · Fri 14 Mar · Doors 7pm". One tap adds it.
- **Hidden machinery (parse cascade, cheapest and most private first):**
  1. **URL** (ticketmaster.com/…/event/ID, seatgeek, axs, dice.fm, ra.co, eventbrite): regex the vendor ID. For Ticketmaster, resolve through Discovery `events/{id}.json`. For everything else, send only the URL to the Edge Function, which fetches public `og:`/JSON-LD `Event` metadata (schema.org Event is common on ticketing pages [unverified per vendor]) and matches it to the catalog.
  2. **`.pkpass` file** (a Wallet pass shared via "Share Pass", or a `.pkpass` attachment in an email): unzip on-device and read `pass.json`. Live-event passes increasingly carry **semantic tags** (`eventName`, `venueName`, `eventStartDate`, `performerNames`, `venueLocation`), which are required for iOS's poster event tickets ([Apple: event pass semantic tags](https://developer.apple.com/documentation/walletpasses/creating-an-event-pass-using-semantic-tags.md); [WWDC25 "What's new in Wallet"](https://developer.apple.com/videos/play/wwdc2025/202/)). That gives near-perfect structured data without OCR.
  3. **Image / screenshot / PDF:** on-device Vision OCR. `RecognizeDocumentsRequest` (iOS 26+) returns structured text plus detected dates/times ([Apple docs](https://developer.apple.com/documentation/vision/recognizedocumentsrequest.md); [WWDC25-272](https://developer.apple.com/videos/play/wwdc2025/272/)), with `VNRecognizeTextRequest` as the iOS 17–25 fallback ([memory]). The barcode/QR region is detected and **discarded**, and is never stored.
  4. **Text → structure:** on devices with Apple Intelligence, the **Foundation Models** framework's `@Generable` guided generation extracts `{artists[], venue, city, date, doors, festival?}` entirely on-device with constrained decoding ([Apple Foundation Models](https://developer.apple.com/documentation/foundationmodels.md); [WWDC25-286](https://developer.apple.com/videos/play/wwdc2025/286/)). It is available only on Apple-Intelligence-capable devices, roughly iPhone 15 Pro and later [unverified list]. Handle `GenerationError.refusal` ([forum report](https://developer.apple.com/forums/topics/machine-learning-and-ai/machine-learning-and-ai-foundation-models)).
  5. **Fallback for older devices or when parsing fails:** a **redacted** text snippet (see the LLM privacy rules below) goes to a stateless `parse` Edge Function that calls Claude with a JSON schema, then the result is matched to the catalog.
- **Data sources:** whatever the user shares, plus the catalog match from #1.
- **Privacy posture:** user-initiated per item. The raw image never leaves the device. Barcodes, order numbers, seat numbers, names and emails are stripped before any server call. Only the extracted event facts are kept, and the entry is private.
- **Implementation sketch:** an `AftieShare` extension target accepting `public.url`, `public.image`, `com.adobe.pdf`, `com.apple.pkpass`, `public.plain-text`, and `.eml` [verify UTI]. It shares the App Group and a lightweight `ShareParser` package with the app. Writes go into the existing outbox (`PendingMutation`), so the existing sync engine handles them offline. The confirm card is the same component as search results.
- **Effort / impact:** M / 5.
- **Risks / terms:** extension memory limits (~120MB [memory]) make on-device LLM use inside the extension uncertain, so hand off to the main app through a deep link if needed. Fetching a vendor page server-side is a single user-initiated fetch, not scraping, but it must respect robots.txt and back off on 403. Some vendors block bots; in that case fall back to the user's screenshot.

### 3. Photo-history scan ("We found 37 nights out")
- **Magic:** on first run, one permission tap produces a reveal: "We found 37 nights out in your photos," with a poster wall of likely shows. Tap to keep each one, or swipe one away.
- **Hidden machinery (all on-device):**
  1. Enumerate `PHAsset` metadata only (`creationDate`, `location`), with no pixels, under full library access.
  2. Cluster by night (photos between 17:00 and 04:00 local within ~300m), and keep clusters with at least 3 photos, or at least 1 video plus 1 photo.
  3. Match clusters against an **on-device venue gazetteer**: a bundled compact index of ~50–100k music venues with coordinates (built from MusicBrainz `place` entities of type Venue/Stadium/Indoor arena, core data CC0 ([MusicBrainz API](https://musicbrainz.org/doc/MusicBrainz_API)), enriched by venues already in our catalog). Coverage of MusicBrainz places is [unverified] and must be measured.
  4. For each `(venue_id, date)` hit, query `events/search` exactly as a manual search would, but send **only the venue and the date**, never photo coordinates or counts. The response gives the canonical event and setlist.
  5. Optional: Vision's on-device scene classification ("concert", "stage") boosts confidence for clusters with no venue match ([memory]). Run it only on the 1–3 representative thumbnails per cluster.
- **Data sources:** PhotoKit (local), the bundled gazetteer, catalog lookups.
- **Privacy posture:** the strongest in the app, and it belongs in marketing copy: "Your photos never leave your phone. We only look at when and where, and only on your phone." Nothing is uploaded unless the user later posts a photo. Matches are kept locally until confirmed.
- **Implementation sketch:** `PhotoScanner` actor running a background `Task` with progress streamed to the reveal UI, chunked through `PHFetchResult` (fast: metadata only). Request authorization with `PHPhotoLibrary.requestAuthorization(for: .readWrite)` [memory]. With **limited** access, scan only the selected assets and offer "Pick photos from a night out" through `PhotosPicker`. The picker needs no permission, but location may be stripped by the user's "include location" option on iOS 17+ or missing after transcoding ([Apple: selecting photos](https://developer.apple.com/documentation/photokit/selecting-photos-and-videos-in-ios.md); [WebKit bug noting iOS 17 location option](https://bugs.webkit.org/show_bug.cgi?id=257534)). Gazetteer: a ~3–6 MB SQLite/R-tree file delivered as an on-demand resource, refreshed quarterly.
- **Effort / impact:** L / 5 (the jaw-drop moment).
- **Risks:** false positives (dinners near venues), so require the night-time window and a minimum cluster size, and always present matches as suggestions. Festivals (large areas, multi-day) need polygon or radius handling. Gazetteer coverage outside the US and UK is unknown. Full-library access is a big ask, so ask *after* showing what it unlocks, and fall back gracefully.

### 4. Lifetime stats ("Your Live Life")
- **Magic:** the archive turns into a living profile: total shows, artists, venues, cities and countries; most-seen artist; miles travelled; first and last time with each artist; streaks ("7 months in a row with a show"); and "shows this year vs last".
- **Hidden machinery:** a pure-Swift `StatsEngine` over SwiftData, computed on-device. Miles come from great-circle distance between the user's home city (chosen once, coarse) and venue coordinates, or chained venue-to-venue on tour runs. Festival "artists seen" uses `entries.sets_seen`. Artist identity is normalised through MBID, so the most-seen count survives "The National" vs "National".
- **Privacy posture:** computed locally. Nothing new is collected. Home city is optional and coarse.
- **Implementation:** S for the engine and M for the editorial UI. Cache results in a `StatsSnapshot` value written to the App Group so widgets can show "Show #213 is Friday".
- **Effort / impact:** M / 5.
- **Risks:** stats are only as good as the joins, so invest in artist and venue de-duplication (MBIDs and TM IDs in `external_ids`).

### 5. Day-of card + Live Activity + set-time reminders
- **Magic:** on show day the Home hero becomes a logistics card: doors and set times, weather at doors, "leave by" time, the venue's bag policy link, and the ticket (opens Wallet). A Live Activity counts down on the Lock Screen and Dynamic Island, then shows "On stage now: …" during the show.
- **Hidden machinery:** event times from Ticketmaster/JamBase (`dates.start.localTime`, doors when present). Weather from **WeatherKit** (500k calls/month included with the Apple Developer Program [memory]; requires Apple Weather attribution [memory]). "Leave by" from on-device `MKDirections` transit or driving ETA from current location; location stays on-device and is used only while the card is visible. Set times come from §1.14 sources. The Live Activity is started locally the morning of the show, and updated via ActivityKit push from a Supabase cron (pg_cron → Edge Function → APNs) only when set times change.
- **Privacy posture:** location is used on-device only, with "While Using". Push tokens for Live Activities are stored per activity and deleted at the end.
- **Implementation:** the ActivityKit extension point already exists (`AftieWidgetBundle`). Reuse `WidgetSnapshot.NextShow` and `CountdownDisplay`. Live Activities run up to 8h, and stay on the Lock Screen up to 12h more [memory], which fits a show night.
- **Effort / impact:** M / 5.
- **Risks:** set-time coverage is thin (see #14), so the card degrades gracefully to "Doors ~7pm".

### 6. Bulk import: setlist.fm attended list, Concert Archives CSV, spreadsheets
- **Magic:** "Have a setlist.fm account? Type your username." Seconds later, 212 shows land with setlists.
- **Hidden machinery:** `GET https://api.setlist.fm/rest/1.0/user/{userId}/attended?p={page}`, paginated ([setlist.fm API resources](https://api.setlist.fm/docs/1.0/resources.html)). The list is **public on setlist.fm**, so no OAuth is needed. Results are ingested through the existing `ingest_setlistfm()`, then a batch of `entries` (status `attended`) is created. For **Concert Archives**, the user exports a spreadsheet from their account, which is emailed to them ([Concert Archives FAQ](https://support.concertarchives.org/knowledgebase/articles/2005273-faq-how-do-i-export-my-concerts-to-a-spreadsheet)) and shared into Aftie (Share Extension #2). Columns are auto-mapped (date/artist/venue/city headers detected heuristically, with an LLM fallback for odd sheets) and each row is matched against setlist.fm/catalog. Note that the Concert Archives CSV may include every festival act, not only those seen (same FAQ thread), so import festival rows as "festival attended" and ask "which sets did you catch?" later. Generic CSV/Numbers/Excel files take the same path.
- **Privacy posture:** user-initiated. The username is used once and not stored, unless the user opts into "keep in sync".
- **Implementation:** a new Edge Function route `POST /events/import/setlistfm {username}` that streams progress, with server-side rate limiting at ≤2 req/s (community-reported limit [unverified]) ([setlist.fm terms](https://www.setlist.fm/help/api-terms) reserve the right to limit). Spreadsheet parsing happens on-device, and only matched (artist, venue, date) tuples go to search.
- **Effort / impact:** S / 4. Small audience, but these are exactly the concert heads (the core segment) whose switching cost is their archive.
- **Risks:** the setlist.fm commercial licence (§0). Large archives (1,000+ shows) mean many pages, so queue the import and notify on completion.

### 7. Tour alerts ("They're coming back")
- **Magic:** "Big Thief just announced Brixton, 14 Mar. You've seen them 4 times." One tap marks Going or sets a reminder for the presale.
- **Hidden machinery:** a server-side **artist-centric** (not user-centric) refresh. The set of artists followed or seen by any user, de-duplicated, is refreshed nightly from Ticketmaster `events.json?attractionId=…&classificationName=music` ([Discovery v2](https://developer.ticketmaster.com/products-and-docs/apis/discovery-api/v2)). A diff against the catalog yields new events. Fan-out to users then happens **inside Postgres** by joining against each user's artists and coarse home region, and APNs sends the push. One artist call serves every fan, so cost scales with distinct artists, not users.
- **Data sources:** Ticketmaster (primary); JamBase as the upgrade for breadth (§2); Apple Music library artists (#10) for "artists you love" before you've seen them.
- **Privacy posture:** the server must know which artists a user cares about and a coarse region. That is the minimum for the feature, so it is opt-in ("Tell me when artists I love tour near me"). Store `artist_follows(user_id, artist_id, source)` and `profiles.home_region` (city-level) under RLS.
- **Implementation:** pg_cron → `tour-refresh` Edge Function (batched, ≤2 req/s, ≤4k calls/day, which is inside TM's 5,000/day default ([TM getting started](https://developer.ticketmaster.com/products-and-docs/apis/getting-started/))) → `ingest_ticketmaster()` → a `notify_new_events()` SQL function writes to a `notifications_outbox` → a sender function delivers.
- **Effort / impact:** M / 5.
- **Risks:** TM's clause on calls "not primarily in response to direct user actions" ([terms](https://developer.ticketmaster.com/support/terms-of-use/)). Mitigations: refresh on demand when a user opens an artist page, keep the nightly batch modest, and ask TM for a quota and use-case approval early (TM grants increases case by case and checks branding compliance ([search excerpt of FAQ](https://developer.ticketmaster.com/support/faq/))). Beyond ~4k artists, JamBase (paid) or TM's Discovery Feed (partner bulk feed [unverified terms]) becomes necessary.

### 8. Post-show recap prompt + "On this day"
- **Magic:** the morning after (post-concert depression hours), a gentle push says "How was Wet Leg? 🎸 Rate it in one tap." The setlist is already attached. A year later: "One year ago tonight: Wet Leg at Brixton."
- **Hidden machinery:** a local notification scheduled at add time for `ends_on + 1 day, 10:00 local`, and rescheduled if times change. The setlist arrives by a background fetch from setlist.fm (new setlists appear after shows; current TTL 6h). Memories are local notifications plus a Home rail, computed on-device.
- **Privacy:** local notifications only, with no server push needed.
- **Effort / impact:** S / 4. This drives the RECAP stage of the lifecycle, which is the retention loop.
- **Risks:** notification fatigue, so allow at most one recap prompt per day and roll up festival weekends.

### 9. Calendar scan
- **Magic:** "We spotted 6 concerts in your calendar. Add them?"
- **Hidden machinery:** with full calendar access (`requestFullAccessToEvents`, iOS 17+, needs `NSCalendarsFullAccessUsageDescription` ([Apple: accessing the event store](https://developer.apple.com/documentation/eventkit/accessing-the-event-store.md); [TN3152](https://developer.apple.com/documentation/technotes/tn3152-migrating-to-the-latest-calendar-access-levels.md))), scan ±5 years of events on-device. A classifier flags events whose title or location matches the gazetteer venues, known artists (local catalog and Apple Music library), or ticketing keywords ("Ticketmaster", "doors", "tour", "festival"). Ticket apps often add calendar entries, so hits tend to be clean. Matching then uses the same `(venue, date)` lookup as #3.
- **Writing the other way:** "Add to Calendar" for a Going show uses `EKEventEditViewController`, **which needs no permission** ([Apple](https://developer.apple.com/documentation/eventkit/accessing-the-event-store.md)). Use that rather than asking for write access.
- **Privacy:** on-device scan, and calendar text never leaves the device. Only matched (venue, date) queries do.
- **Effort / impact:** S / 3.
- **Risks:** full calendar access is a heavy permission, so offer it only inside the "Find my shows" onboarding step, not on launch.

### 10. Apple Music seeding + setlist-to-playlist
- **Magic:** (a) Aftie already knows the artists you love, so search ranks them first and tour alerts work before your first show. (b) "Make a playlist" on any setlist creates "Wet Leg · Brixton · 14.03.26" in Apple Music.
- **Hidden machinery:** MusicKit library requests (library artists, on-device) and `MusicRecentlyPlayedRequest` (capped at ~50 items in practice ([forum](https://developer.apple.com/forums/thread/735988))). Apple exposes no full top-artists history, so derive "loved artists" on-device from library and play counts [unverified depth], and send only the resulting artist names for catalog match if the user opts into tour alerts. For playlists, `MusicCatalogSearchRequest` per song → `MusicLibrary.shared.createPlaylist` (iOS 16+) [memory].
- **Spotify:** limited. Since Feb 2026, new Development Mode apps need a Premium owner, allow **5 users** and a smaller endpoint set ([Spotify blog, 2026-02-06](https://developer.spotify.com/blog/2026-02-06-update-on-developer-access-and-platform-security); [migration guide](https://developer.spotify.com/documentation/web-api/tutorials/february-2026-migration-guide)). Extended quota is reserved for "established, scalable, and impactful use cases" ([Spotify, 2025-04-15](https://developer.spotify.com/blog/2025-04-15-updating-the-criteria-for-web-api-extended-access)), reportedly ≥250k MAU and organisations only ([dev.to summary](https://dev.to/leemartin/the-state-of-spotify-web-api-report-2025-4gh3)) [unverified threshold]. Artist `popularity`/`followers` were removed for dev-mode apps ([changelog Feb 2026](https://developer.spotify.com/documentation/web-api/references/changes/february-2026)). **So Spotify OAuth is not viable at launch.** Interim: "Open in Spotify" deep links per song, and apply for extended quota once Aftie has scale.
- **Privacy:** MusicKit authorisation is per-user and on-device. Only opted-in artist names leave the device.
- **Effort / impact:** M / 4.

### 11. Siri, App Intents, Shortcuts, Spotlight, widgets, StandBy
- **Magic:** "Hey Siri, I'm going to see Fontaines D.C. on Friday" adds the show. "When's my next show?" answers aloud. Shows appear in Spotlight. Lock Screen widget: "4 days · Fontaines". StandBy shows a big countdown on the nightstand.
- **Hidden machinery:** an `AddShowIntent(artist: String, date: Date?)` App Intent that runs the #1 search and auto-picks when there is exactly one match within ±1 day, otherwise opens the confirm card. `NextShowIntent` and `ShowEntity` + `EntityQuery` expose shows to Spotlight and Shortcuts [memory: App Intents iOS 16+, `IndexedEntity` iOS 18+]. Lock Screen `accessoryRectangular`/`accessoryCircular` widget families reuse `WidgetSnapshot`. StandBy uses the systemSmall widget automatically [memory].
- **Privacy:** on-device. Search goes through our Edge Function like any other query.
- **Effort / impact:** M / 3. Cheap given the existing widget; Siri phrasing is the hard part.

### 12. Yearly "Wrapped" recap
- **Magic:** in early December, "Your 2026 in live music" plays as a full-screen editorial story (top artist, most-loved show by rating, miles, new venues, the rarest song you heard) and exports as share cards.
- **Hidden machinery:** the `StatsEngine` from #4 scoped to the year, plus rarity from #13. Rendering uses `ImageRenderer` on-device for 9:16 share cards.
- **Privacy:** generated on-device, and nothing is posted unless the user shares an image.
- **Effort / impact:** M / 4. Seasonal, but a growth loop.

### 13. Rare-song / bustout detection
- **Magic:** on the setlist: "🔥 Bustout: 'Harpua', first time in 412 shows" and "Tour debut".
- **Hidden machinery:** for each artist a user has seen, the server builds `song_stats(artist_id, song, play_count, last_played_on, gap_shows)` from that artist's setlist history (setlist.fm `/artist/{mbid}/setlists`, paginated). Updates are incremental, triggered by a user viewing or adding that artist's show (user-driven, cached for 30 days). Rarity = gap since last play plus overall frequency.
- **Data sources:** setlist.fm (requires the commercial agreement; also check that derived statistics are allowed under it).
- **Privacy:** catalog-level data only, with no user data involved.
- **Effort / impact:** M / 4. Huge for jam-band and touring-heads segments.
- **Risks:** heavy API use for prolific artists (Grateful Dead–scale histories). Cap pages and compute lazily.

### 14. Festival lineup, clash planner, set-time reminders
- **Magic:** add a festival, see the lineup as posters, tap the acts you want, and Aftie builds your day, flags clashes ("Choose: Idles vs Wet Leg, 20:15") and buzzes you 15 minutes before each set.
- **Hidden machinery:**
  - **Lineups:** Ticketmaster events list multiple `attractions` for festivals [verify completeness]. JamBase covers festivals and lineups ([JamBase data](https://data.jambase.com/agents.md)). Wikidata provides festival identity (`instance of` music festival) and editions, as CC0 structured data via SPARQL ([Wikidata data access](https://www.wikidata.org/wiki/Wikidata:Data_access)).
  - **Set times** are the scarce data. No reliable licensed API exists. Clashfinder has no published API or terms (my search found none; third-party apps read it, with unclear permission ([FESTPilot listing](https://apps.apple.com/us/app/festpilot/id1134021834))). **Recommendation:** set times are **crowd-imported from the official timetable image.** A user shares the festival's timetable screenshot, on-device OCR plus Foundation Models parse it into (artist, stage, day, start, end), and the result is saved privately for that user. The first time parsed timetables from ≥3 independent users agree, the times are promoted to the shared catalog `performances` table by a service-role job. Hidden machinery, zero user effort beyond a screenshot most festival-goers already take.
  - Reminders are local notifications, and the clash detector is a pure function.
- **Privacy:** private by default. The shared promotion contains only public facts (stage and times) with no user attribution.
- **Effort / impact:** L / 4. High value for the "several festivals a year" segment.
- **Risks:** timetable layouts vary wildly (grids), so `RecognizeDocumentsRequest` table detection helps ([Apple: recognize tables](https://developer.apple.com/documentation/vision/recognize-tables-within-a-document.md)). Wrong times would cause missed sets, so always show "times from festival timetable · check on site".

### 15. "Saw them before they were big"
- **Magic:** a badge on the show and in the profile: "You saw Chappell Roan in a 250-cap room. She now plays 20,000-cap arenas."
- **Hidden machinery:** Spotify popularity is no longer available to us (#10), and Last.fm listener counts are licensed non-commercially only ([Last.fm API ToS](https://www.last.fm/api/tos)). So use a signal **we own: venue capacity growth.** Capacity comes from Wikidata (`maximum capacity`, P1083 [memory]; CC0) and is user-correctable, with JamBase venue capacity on paid tiers ([JamBase compare](https://data.jambase.com/pricing/compare) [unverified field per tier]). Badge rule: the capacity of the venue where you saw them ≤ 15% of the capacity of their largest upcoming or recent venue. Secondary signal: you saw them before their debut album date (MusicBrainz release-group first release date, CC0).
- **Privacy:** catalog-only computation.
- **Effort / impact:** M / 3. Great brag-worthy share content.
- **Risks:** capacity coverage is patchy for small rooms. Show the badge only when both capacities are known.

### 16. Private forwarding address
- **Magic:** "Forward any ticket email to your Aftie address." The show appears a few seconds later.
- **Hidden machinery:** each user gets an unguessable alias (`t-8f3k2…@in.aftie.app`, rotatable). An inbound mail service (e.g., Postmark inbound or Cloudflare Email Routing → Worker [memory; choose in ARCHITECTURE]) POSTs to an `inbound-email` Edge Function, which:
  1. maps the alias to `user_id`;
  2. checks DKIM/SPF alignment of the *original* sender domain against a ticketing allowlist (ticketmaster, axs, dice, seetickets, eventbrite, seatgeek, livenation…);
  3. runs vendor-specific deterministic parsers first (structured `schema.org/EventReservation` JSON-LD markup is common in ticket emails [unverified per vendor]);
  4. falls back to redacted text → Claude (see LLM rules);
  5. writes a pending entry and pushes "Added: … tap to confirm";
  6. **deletes the raw message immediately** (never stored, never logged).
- **Privacy posture:** email content transits our server, so this is opt-in, explained in one line, with a delete-after-parse guarantee and no mailbox access. It is strictly better than Gmail OAuth (see §5).
- **Effort / impact:** M / 3. The Share Extension from Mail (#2) covers most of the same need with *no* server transit, so ship #2 first and this second.
- **Risks:** spoofed mail (mitigated by the DKIM checks and by every entry requiring a confirm tap), and alias leakage (rotation).

### 17. Apple Watch
- **Magic:** a complication with the countdown; on show night, set times and "next on stage" on your wrist.
- **Implementation:** a WidgetKit watch complication reuses the snapshot. The Live Activity appears on Watch automatically on watchOS 11+ [memory]. A full watch app is not needed at first.
- **Effort / impact:** M / 2. Later.

---

### LLM usage: where it helps, and the privacy rules

**Where LLMs help:**
1. Messy-text → structured show (OCR'd screenshots, emails, CSV rows with odd headers, festival timetables).
2. Summaries such as "your year in one paragraph" for Wrapped, or a recap caption suggestion. Suggestions only, and the user writes their own.
3. Entity disambiguation ("The Nationals" vs "The National") when deterministic matching fails.

**Rules (non-negotiable):**
1. **On-device first.** Apple Foundation Models with `@Generable` schemas handles extraction on capable devices ([Apple](https://developer.apple.com/documentation/foundationmodels.md)), so the data never leaves the phone.
2. **Server fallback only on an explicit user action.** The user tapped Share, forwarded, or imported, and a single stateless Edge Function (`parse`) calls the Claude API with a strict JSON schema and a small, fast model.
3. **Redact before sending.** On-device regexes strip barcodes and QR payloads, order and confirmation numbers, seat/row/section, emails, phone numbers, names after "Dear"/"Hi", addresses other than the venue's, and card digits. Send at most ~2k characters around the detected date and venue.
4. **No retention on our side.** Prompts and responses are never written to tables or logs; the function logs only latency and a success flag. Under Anthropic's Commercial Terms, API data is not used for training, the standard retention is 30 days, and **zero data retention is available for appropriately configured API keys** ([Anthropic data usage](https://docs.claude.com/en/docs/claude-code/data-usage); [Commercial Terms](https://www.anthropic.com/legal/commercial-terms)). **Request ZDR for the production key** [verify the process with Anthropic].
5. **Budget and abuse controls:** per-user daily cap (e.g., 50 parses/day) enforced in Postgres, and the key lives only in Edge Function secrets (consistent with Decision 1).
6. **Human in the loop:** LLM output always lands on a confirm card. It never writes a confirmed entry silently.

---

## 2. Upcoming-events source decision (answers Decision 7)

### 2.1 Landscape

| Source | Access today | Cost | Fit for Aftie | Key terms / limits |
|---|---|---|---|---|
| **Ticketmaster Discovery API v2** | Self-serve key | Free | **Best free breadth** (NA, UK/IE, much of EU/AU via TM and Live Nation), times, images, attractions, venues with coords | Default 5,000 calls/day and 5 req/s ([getting started](https://developer.ticketmaster.com/products-and-docs/apis/getting-started/)); FAQ says 2 req/s ([FAQ](https://developer.ticketmaster.com/support/faq/)), so plan for 2. Deep paging is capped at the 1,000th item ([Discovery v2](https://developer.ticketmaster.com/products-and-docs/apis/discovery-api/v2)). Cache only "for reasonable periods"; may block high volumes not tied to user actions; no apps that replicate TM's core UX ([terms](https://developer.ticketmaster.com/support/terms-of-use/)). Logo use needs written permission. |
| **JamBase Data API** | Self-serve | Developer $0 (≈1,000 calls/month); Startup ~$500–600/mo; Pro ~$1,500–1,800/mo ([pricing](https://apidocs.jambase.com/pricing); [calculator](https://data.jambase.com/pricing/calculator)) | **Best paid upgrade.** Concerts and festivals with lineups from "60+ ingest partners" and ~25 years of history ([agents.md](https://data.jambase.com/agents.md)); covers non-TM venues (AXS, DICE, independents) | Attribution: sources conflict ("attribution requested" vs "no required outbound attribution") ([compare](https://data.jambase.com/compare)) [verify]. Caching and redistribution terms not retrieved [verify]. |
| **SeatGeek Platform API** | `client_id` self-serve ([platform docs](https://platform.seatgeek.com)) | Free | US gap-fill (SeatGeek-ticketed venues/teams) | Must display SeatGeek logo attribution; terms updated 2025-03-17 and revocable ([API terms](https://seatgeek.com/api-terms)). ~1,000 req/hour reported [unverified]. Caching clause not retrieved [verify]. |
| **Bandsintown** | `GET https://rest.bandsintown.com/artists/{name}/events?app_id=…&date=upcoming` ([public API](https://artists.bandsintown.com/support/public-api)) | n/a | **Not available to us.** API use is limited to "artists and anyone working on their behalf" ([help center](https://help.artists.bandsintown.com/en/articles/3372745-can-i-have-access-to-the-api-and-an-app-id-if-i-m-not-an-artist)); app IDs are personal and need written consent ([Data App Terms](https://corp.bandsintown.com/data-applications-terms)). A "Partner Search API" exists ([page](https://artists.bandsintown.com/support/partner-search-api)), so pursue it as a BD conversation only. |
| **Songkick** | Closed / licensed | Reported from $500/mo, and not processing new keys ([Wikipedia](https://en.wikipedia.org/wiki/Songkick); [petition](https://www.change.org/p/grant-the-songkick-export2excel-app-access-to-the-songkick-database-again)) [unverified]; sold to Suno, Nov 2025 ([Paste](https://www.pastemagazine.com/music/songkick/suno-acquires-songkick-data)) | Do not depend on it. | |
| **PredictHQ** | 14-day trial, then a free web-app plan without API; paid API is custom-priced ([support](https://www.predicthq.com/support/learn-about-our-trial-and-free-plan)) | Custom (third parties cite from ~$500/yr [unverified]) | Built for demand forecasting (attendance ranks), not fan UX. No setlists or artist joins. | Separate storing vs caching definitions ([PredictHQ](https://www.predicthq.com/support/what-are-the-definitions-for-storing-and-caching)). Skip. |
| **Eventbrite** | Public event search shut down 2019–2020; API is limited to your own organisation's events ([forum notice](https://groups.google.com/g/eventbrite-api/c/FT2MsDswdrA)) | — | Not usable for discovery. Distribution partner program only. | |
| **DICE** | Partner-only (MIO tokens for promoters) ([apis.io profile](https://apis.io/providers/dice-fm/)) [unverified] | — | Not usable. Ingest DICE shows via Share (#2) and JamBase. | |
| **Resident Advisor** | **No public API.** Scrapers use RA's undocumented website GraphQL ([Apify listing](https://apify.com/parseforge/residentadvisor-events-scraper/api)); private partner integrations exist (e.g., SoundCloud ([press](https://press.soundcloud.com/239353-resident-advisor-and-soundcloud-announce-strategic-partnership-to-expand-artist-and-fan-connection-digitally-and-physically))) | — | Do not scrape. Ingest RA via Share link (#2: user-initiated fetch of one public page) and seek a partnership later. | |
| **AXS** | No public developer program found [unverified, search returned nothing] | — | Covered indirectly via JamBase and Share. | |
| **Spotify** | No events/concerts API in the public Web API [memory; consistent with all docs reviewed]; the dev-mode lockdown applies anyway (#10) | — | Not a source. | |
| **setlist.fm** | Key self-serve; **non-commercial licence** ([terms](https://www.setlist.fm/help/api-terms)) | Free / commercial by agreement | Past shows and setlists (already integrated); occasional upcoming entries | Rate limits unpublished (~2 req/s community-reported [unverified]); followable attribution link reportedly required [unverified]. |
| **MusicBrainz** | Open | Free | Artist MBIDs (the join key across all sources), venue `place` coordinates for the gazetteer, `event` entities (sparse for upcoming) | ~1 req/s per IP guidance and a meaningful User-Agent required ([rate limiting](https://musicbrainz.org/doc/MusicBrainz_API/Rate_Limiting)); core data CC0, supplementary CC BY-NC-SA. Mirror via data dumps for bulk use. |
| **Wikidata** | Open (SPARQL at query.wikidata.org) | Free | Festival identity and editions, venue capacity, external-ID crosswalk (MBID ↔ Spotify ↔ Wikipedia) | CC0 [memory]; 60s query budget per client per minute ([WDQS manual notes](https://search.r-project.org/CRAN/packages/WikidataQueryServiceR/WikidataQueryServiceR.pdf)). Batch offline, never in the request path. |

### 2.2 Recommendation

**Primary: Ticketmaster Discovery API v2. Fallback/complement: JamBase (paid Startup tier once we cross ~1k WAU or need festival lineups/non-TM venues). Identity spine: MusicBrainz MBIDs + Wikidata. Long tail: user-initiated Share parsing. Past: setlist.fm (commercial agreement required).**

The reasons:
- TM is free, self-serve and has the broadest major-venue coverage, with times and images, and its rate limit fits a user-driven, cached design.
- JamBase closes TM's gaps (independent venues, DICE/AXS/Eventbrite-ticketed shows, festival lineups) with a normal commercial licence, which is cheaper and safer than stitching together scrapers.
- Everything not in either source arrives through the user's own Share action, which also builds the catalog.

**Exact endpoints (server-side only, key in Edge Function secrets):**

```
# Ticketmaster (root https://app.ticketmaster.com/discovery/v2/, auth ?apikey=)
GET /events.json?keyword={q}&classificationName=music&size=20&sort=date,asc&countryCode={cc}
GET /events.json?attractionId={tmAttractionId}&classificationName=music&size=50     # tour refresh (#7)
GET /events.json?venueId={tmVenueId}&localStartDateTime={yyyy-MM-ddT00:00:00},{…T23:59:59}  # photo/calendar match (#3, #9)
GET /events/{id}.json                                                               # share-link resolve (#2)
GET /attractions.json?keyword={artist}&classificationName=music                     # artist → TM id, store in artists.external_ids
GET /venues.json?keyword={name}&countryCode={cc}
# geoPoint/radius/unit and sort=date,asc are documented for Suggest; confirm on events.json [verify]

# JamBase (when enabled) — v1 REST; exact paths per https://data.jambase.com/api/docs/getting-started [verify]
GET /jb-api/v1/events?artistName=…&eventDateFrom=…&geoCityName=…
GET /jb-api/v1/events?eventType=festivals&…                                         # lineups

# setlist.fm (existing; root https://api.setlist.fm/rest/1.0, header x-api-key)
GET /search/setlists?artistName=…&date=dd-MM-yyyy
GET /user/{userId}/attended?p={n}                                                   # bulk import (#6)
GET /artist/{mbid}/setlists?p={n}                                                   # rarity stats (#13)
```

### 2.3 Legal posture for caching into our shared catalog
1. **Store facts, not content.** The shared catalog keeps the minimum factual tuple: artist, venue, date/time, external IDs, and a deep link. Event names, dates and venue names are claimed as owned by organisers and/or TM in TM's terms ([terms excerpt](https://developer.ticketmaster.com/support/terms-of-use/)). So **treat TM-sourced rows as a cache, not our property:**
   - record `source='ticketmaster'` and `fetched_at`;
   - refresh on access;
   - evict TM-only rows ~30 days after the event date unless a user has an entry pointing at them (then keep only the tuple and IDs, which the user's own record needs);
   - never re-publish them as an open dataset.
2. **No images rehosted.** Hot-link or proxy TM/JamBase images with their URLs and drop them after the event. Aftie's own generative poster art (already in `Design/`) is the default visual, which also avoids licensing problems.
3. **Always link out to buy** with the source's URL. Never display price or inventory as if we sell tickets.
4. **Attribution:** "Event data: Ticketmaster" (text, no logo without permission), "SeatGeek" logo if SeatGeek is used ([terms](https://seatgeek.com/api-terms)), JamBase per contract, "Setlists from setlist.fm" with a followable link, MusicBrainz/Wikidata credited in the About screen (CC0 needs none, but credit is good practice).
5. **User-contributed facts** (from Share parsing or set-time consensus) are ours to keep in the shared catalog only as public facts with no user linkage. They stay private (`created_by` set) until promoted by consensus.
6. **Do not scrape** RA, DICE, Songkick, Bandsintown or Clashfinder. One user-initiated fetch of a URL the user shared is a different posture (it is a browser on the user's behalf), but honour robots.txt and stop on refusal.

### 2.4 Verify before launch (checklist for the lead)
- [ ] TM: full current Terms of Use (caching duration, attribution, commercial use, competitor clause). Request a quota increase and use-case approval.
- [ ] setlist.fm: **commercial licence**, plus rate limits and attribution format, and whether derived stats (#13) are allowed.
- [ ] JamBase: caching/redistribution clause, attribution at Startup tier, festival lineup and set-time fields.
- [ ] SeatGeek: caching clause and rate limit.
- [ ] Anthropic: ZDR enablement for the production key.
- [ ] Bandsintown: Partner Search API eligibility (BD email).

---

## 3. Zero-effort onboarding: the whole history in the first minute

**Goal:** a new user sees a poster wall of *their* live-music life within 60 seconds, with nothing uploaded that they didn't choose.

**Flow (four screens, each one tap):**

1. **Sign in with Apple** (exists). ~5s.
2. **"Let's find your shows."** One screen, one primary button, **"Find my shows"**, with the promise underneath: *"We look at when and where your photos and calendar events happened, on your phone. Nothing is uploaded."* That single button chains:
   - **Photos permission** → #3 photo scan. Metadata-only enumeration of a 20k-photo library takes seconds [unverified timing, benchmark on device]. Clusters match the bundled gazetteer on-device, then `(venue, date)` lookups run in parallel batches through `events/search`.
   - **Calendar permission** (asked right after, while the scan runs) → #9 calendar scan feeds the same matcher.
   - **Apple Music** (optional, asked last): "Also find artists I love" → MusicKit library artists seed ranking and later tour alerts.
3. **The reveal (~20–40s in):** suggestions stream in as posters while the scan runs ("We found 37 nights out…"), grouped by year, each pre-checked when confidence is high. One button: **"Add 34 shows"**. Low-confidence items show as "Was this a show?" cards that can be dismissed in a swipe.
4. **"Got more?"** A quiet secondary row: *setlist.fm username* · *Share a ticket or spreadsheet* · *Search*. Concert heads with a setlist.fm archive import it in one field (#6).

**Why this is the right order:**
- Photos are the richest truthful record most people have of the shows they went to. Calendar catches upcoming shows and ticket-app entries. Both are processed on-device, and only `(venue, date)` lookups (identical to a manual search) touch our server.
- **No email, Gmail or third-party OAuth in onboarding.** Each is slower, scarier, and leaks more.
- **If the user declines everything:** the existing auto-focused search (Stage 1) is the fallback, plus a "Share a ticket screenshot" hint. Never a blank state; show "Popular near you this month" from the TM catalog using the city they type, not GPS.

**Instrumentation** (first-party, existing `analytics_events`; add names): `onboarding_scan_started`, `onboarding_scan_found` (bucketed count), `onboarding_shows_added` (bucketed), and `permission_photos` / `permission_calendar` (granted, limited, denied). Never send venue, artist or date in analytics.

---

## 4. Phased roadmap (small team: ~2 engineers + lead)

### Now (next ~6 weeks): make adding instant and the archive feel alive
1. **Ticketmaster integration** in `events` + `ingest_ticketmaster()` + `starts_at`/`doors_at` columns (#1). **M**
2. **Share Extension v1**: URLs (TM/SeatGeek/generic JSON-LD), `.pkpass`, screenshots with Vision OCR, and the on-device Foundation Models parse; Claude fallback with redaction and ZDR (#2). **M**
3. **setlist.fm attended import + CSV import** (#6). **S**
4. **Lifetime stats v1** on Home/Profile (#4). **S–M**
5. **Recap prompt + "On this day"** local notifications (#8). **S**
6. **Business:** setlist.fm commercial agreement; TM terms review and quota request.

### Next (~6–12 weeks): the first-minute wow and the day-of experience
1. **Photo-history scan + gazetteer + onboarding reveal** (#3, §3). **L**
2. **Calendar scan** folded into "Find my shows" (#9). **S**
3. **Day-of card + Live Activity + WeatherKit + MapKit ETA** (#5). **M**
4. **Tour alerts** (artist follows, nightly artist-centric refresh, APNs) (#7). **M**
5. **Apple Music seeding + setlist→playlist** (#10). **M**
6. **App Intents / Spotlight / Lock Screen widgets** (#11). **M**

### Later (quarter 2+): depth for concert heads and growth loops
1. **Wrapped** (#12). Ship by the first December after launch.
2. **Rarity/bustout stats** (#13), after the setlist.fm licence confirms derived stats are allowed.
3. **Festival lineups + crowd-sourced set times + clash planner** (#14), with JamBase if it is in place.
4. **"Before they were big"** (#15).
5. **Forwarding address** (#16), only if Share-from-Mail adoption shows unmet demand.
6. **JamBase Startup tier**, triggered when TM-miss rate (searches with zero upcoming results that users then add manually) exceeds ~15% or festival use grows.
7. **Watch complication** (#17); Spotify extended-quota application once eligible.

---

## 5. Do not build (and why)

| Don't build | Why |
|---|---|
| **Gmail/Outlook mailbox OAuth scanning** | `gmail.readonly` is a restricted scope. Any server-side access requires an **annual** CASA security assessment ([Google: restricted scope verification](https://developers.google.com/identity/protocols/oauth2/production-readiness/restricted-scope-verification); [Security Assessment](https://support.google.com/cloud/answer/13465431?hl=en)). Costs range from ~$540/yr (reported discounted tier-2 rate ([Google Groups](https://groups.google.com/g/google-apps-script-community/c/-A00Ngimg1A)) [unverified]) to historically $15k–75k ([The Register, 2019](https://www.theregister.co.uk/2019/02/11/google_gmail_developer)), plus verification delays. Worse, "Aftie reads your whole inbox" breaks the privacy promise and the simplicity test. Share-from-Mail (#2) and the forwarding alias (#16) get the same data with explicit per-item intent. |
| **Reading Apple Wallet passes directly** | Not possible. `PKPassLibrary.passes()` returns only passes from pass type IDs your app is entitled to, signed by your own team ([Apple docs](https://developer.apple.com/documentation/passkit/pkpasslibrary/passes().md); [TN2302](https://developer.apple.com/library/content/technotes/tn2302/_index.html)). Use Share of `.pkpass` instead (#2). |
| **Scraping RA, DICE, Songkick, Bandsintown, Clashfinder or Eventbrite** | ToS and legal exposure, brittle pipelines, and it poisons future partnerships. Use Share-link fetches on user intent, JamBase, and BD conversations. |
| **Spotify OAuth at launch** | Dev mode is capped at 5 users with a Premium owner, and extended quota needs large scale ([Spotify 2026-02-06](https://developer.spotify.com/blog/2026-02-06-update-on-developer-access-and-platform-security)). Popularity fields are gone ([changelog](https://developer.spotify.com/documentation/web-api/references/changes/february-2026)). Use Apple Music plus deep links, and apply later. |
| **Last.fm scrobble import as a core feature** | The licence is non-commercial only ([Last.fm API ToS](https://www.last.fm/api/tos)). Revisit only with a commercial agreement. |
| **Background GPS / geofence "auto-check-in" at venues** | Always-on location is the opposite of minimum collection, drains battery, and needs the "Always" permission. Photos and calendar after the fact, plus the day-of card while in use, cover the value. |
| **Uploading photos for server-side recognition** (faces, stage detection, setlist-from-audio) | Violates "photos never uploaded unless explicitly posted." Vision on-device is enough for the signals we need. |
| **Shazam/ShazamKit "identify the song live" logging** | A tempting gimmick, but it means microphone use at shows, adds little over setlists, and is a weird privacy optic. Setlists already answer "what was that song?". |
| **Ticket resale/marketplace or price tracking** | Conflicts with TM's terms (no replicating TM's core UX) and drags the brand into ticketing politics. Deep-link out to buy. |
| **Social feed / public profiles by default** | Not an ingestion feature, but every capability here assumes private by default. Sharing is per-artefact (Wrapped card, show card) via the share sheet. |
| **PredictHQ** | Enterprise demand-forecasting data at custom pricing, with no fan-level value beyond TM + JamBase. |
| **Server-side LLM on every add** | Unnecessary cost and data exposure. Deterministic parsers → on-device model → server LLM only as a user-initiated fallback. |

---

## 6. Data model deltas this plan implies (for the Data Structure lead)
- `events`: `starts_at timestamptz null`, `doors_at timestamptz null`, `source text`, `fetched_at timestamptz`, `ticket_url text`. `external_ids` gains `ticketmaster`, `seatgeek`, `jambase`, `mbid`, `wikidata`.
- `artists.external_ids`: `mbid`, `ticketmaster`, `apple_music`, `wikidata`. `venues`: `capacity int null`, `external_ids.mbid_place`, `external_ids.wikidata`.
- New tables: `performances` (set times, festival stages); `artist_follows(user_id, artist_id, source enum('seen','apple_music','manual'))`; `song_stats` (catalog-level); `notifications_outbox`; `inbound_aliases(user_id, alias, rotated_at)` (Later); `parse_quota(user_id, day, count)`.
- `profiles.home_region text null` (city-level, opt-in, used for alerts and miles).
- **Nothing** stores raw emails, OCR text, photo metadata or LLM prompts.
