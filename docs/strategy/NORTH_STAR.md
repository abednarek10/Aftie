# Aftie North Star

Owner: Mission & Vision lead. Status: v1, steers all teams. Every other doc (DESIGN, ARCHITECTURE, DATA_MODEL, CAPABILITIES, customer research) should trace its big choices back to a section here. If a proposal conflicts with this doc, the proposal changes, or this doc changes on purpose, with a line in `docs/team/DECISIONS.md`.

Speculation is marked **[bet]**. Sourced claims link to the list at the end.

---

## 1. Mission, vision, promise

**Mission.** Give every concert head a lifelong home for the nights that made them, and get them to the next one sooner.

**Vision (5 to 10 years).** Aftie is the system of record for live music, the place a fan's whole life of shows lives, the way Letterboxd became that for film diaries ([1]). On top of that private record we build a media brand. **[bet]** By year 10:

- **The record.** Tens of millions of concert heads have their full history in Aftie, from their first gig at 14 to last night. It is the first thing they open after the encore and the last thing they check before doors.
- **The moment.** *Your Year Live*, our December recap, is a cultural event for live music in the way Spotify Wrapped is for listening. Wrapped reached 200M engaged users in its first 24 hours in 2025 ([4]). We want our equivalent for the people who actually show up.
- **The magazine.** Aftie Editorial is a music publication in the line of The Face, Pitchfork and Rolling Stone, with one difference: it is built on a signal no one else has. That signal is anonymised, opt-in, aggregate truth about what live music does to people: the most-loved sets of the year, the encore that broke a city, the venue fans rate above everything else, the tour that grew from rooms to arenas. Strava has shown that a yearly report built from aggregate first-party data becomes press in its own right ([2]).
- **The engine.** Editorial drives discovery, discovery drives tickets, tickets drive logging. Live is the most resilient money in music: US live spend has grown in 31 of the past 35 years ([3]), and superfans spend about twice what an average fan does ([3]). Aftie owns the relationship with the most valuable fans in the business without ever selling them out.

**One-line promise to the user.**
> **Every show you've been to and every show you're counting down to, in one tap, and only yours.**

---

## 2. The flywheel

```
  ┌──────────────► 1. PRIVATE LOGGING ─────────────────┐
  │   A show is added in one tap, the app fills the     │
  │   rest, recaps come while the night is still loud    │
  │                                                     ▼
5. MORE SHOWS                                   2. AGGREGATE INSIGHT
  Countdown and day-of make                       Opt-in, anonymised, thresholded
  going easier and more fun.                      (k ≥ 50 people for any published cut).
  Feeds back into logging.                        "Most-loved encores of 2027."
  ▲                                                     │
  │                                                     ▼
4. DISCOVERY ◄────────────────────────────────── 3. EDITORIAL / MEDIA
  "You'd love this," based on your                Your Year Live, Aftie Editorial,
  own on-device history, plus the                 the annual State of Live report.
  shows the scene is losing it over.              Brand, reach, new members.
```

Why it compounds: each logged show makes the user's own archive more valuable, so they log more. It also adds, only with opt-in, to the aggregate signal that makes the editorial unique. Better editorial brings in new concert heads, whose first five minutes are magical because the app already knows the catalog. Discovery sends everyone to more shows, and more shows means more logging.

The personal loop must work alone. A user who never opts in to anything still gets 100% of the personal value: archive, countdown, recap, and Your Year Live. The aggregate loop is a bonus. It never costs the user anything.

### What is NEVER done with user data (non-negotiable, architecture-enforced)
1. **Never sold, rented, or traded**, to anyone, in any form, including "anonymised" row-level data.
2. **Never used to target ads.** There are no ad SDKs, no tracking pixels, and no third-party analytics. First-party enum events only.
3. **Never shared at the individual level** with artists, promoters, labels, venues, or ticketing companies. Partners only ever see aggregates above the k-threshold, and only from users who opted in.
4. **Photos never leave the device** unless the user posts that specific photo. No background upload, no "backup to improve your experience".
5. **No background location tracking.** "Am I at the show?" is answered from the date, the venue and on-device signals, never from a location trail on our servers.
6. **No inferring sensitive traits** (health, sexuality, religion, politics, finances) from listening or attendance patterns, even internally.
7. **No training of third-party or external models** on user captions, ratings or photos.
8. **Nothing goes public by default.** `entries.is_private = true` is forever the default. Every public surface is opt-in per item, or per explicit setting the user turned on.
9. **Delete means delete.** Deleting the account removes the rows, the storage objects and the aggregate contributions on the next aggregation cycle. Export is always one tap away, in an open format.
10. **No dark patterns to push opt-in.** No nagging, no feature-gating to force sharing, no pre-ticked boxes.

---

## 3. Product principles

Each principle has a test a designer or engineer can apply in under a minute. A principle without a passing test is not satisfied.

| # | Principle | The test |
|---|---|---|
| 1 | **Zero typing by default.** Typing is the fallback, never the path. | Can the user finish the core action of this flow without the keyboard appearing? If not, why not, and is that written down? |
| 2 | **The app knows before you tell it.** Infer, prefill, suggest; then ask. | For every field we ask for: could we have derived it from the catalog, the date, or something the user already gave us? If yes, prefill it or delete it. |
| 3 | **Private until you say otherwise.** | Does any byte become visible to another person, or leave the device beyond our own sync, without a deliberate tap on *that specific item*? If so, it fails. |
| 4 | **Every screen earns its place.** | Delete the screen in a prototype. Would a concert head notice within a week? If not, it stays deleted. |
| 5 | **No blank states, ever.** | Fresh install, zero data, airplane mode: does every screen still look beautiful and offer exactly one obvious next action? |
| 6 | **One thumb, one tap.** | Is the primary action in the bottom 40% of the screen and one tap away, usable with one hand while holding a drink? |
| 7 | **Instant or invisible.** Work is either immediate or happens in the background and arrives finished. | Does a primary path ever show a spinner or a "loading" state? If so, it fails. Every tap gives visual or haptic feedback in under 100ms. |
| 8 | **The show is the hero.** No feeds, no infinite scroll, no engagement bait. | Does this surface lead to a specific show (yours, or the next one you'd love)? If it leads to more scrolling, cut it. |
| 9 | **Magazine, not dashboard.** Numbers come with a sentence; data is typeset, not charted by default. | Screenshot it and put it next to a spread in a print magazine. Does it hold up? Does every number come with words that say why it matters? |
| 10 | **Lifelong means lifelong.** The archive outlives trends, devices, and us. | Can the user export their full history in an open format in one tap? Does every write survive offline use, a device swap, and a crash? |

---

## 4. Decision rubric: when principles collide

Apply these in order. The first tiebreaker that separates the options wins.

1. **Trust.** Privacy, safety, and honesty with the user. *Example: an auto-import that needs a server-side copy of the user's calendar loses to a slower one that runs on the device.*
2. **Integrity of the memory.** Never lose, corrupt, or silently change a user's show. *Example: an offline edit always wins over a "smarter" server merge.*
3. **Simplicity.** Fewer screens, fewer choices, fewer words. *Example: one recap screen with three optional inputs beats a five-step guided recap, even if the guided one collects more data.*
4. **Speed.** Perceived first, then measured. *Example: optimistic UI with background reconciliation beats a correct-but-blocking round trip.*
5. **Emotion.** It should feel like the night itself. *Example: a slower, deliberate, haptic reveal at the end of the countdown is fine because it is a ceremony, not a chore. It must never block a utility path.*
6. **Reach.** Shareability and growth, only through things users choose to post.
7. **Features and revenue.** Last, always. A feature that loses on any tiebreaker above it does not ship.

When the rubric leaves a genuine tie, pick the option that is easier to undo, and ship it behind a flag.

---

## 5. Emotional design target by lifecycle phase

| Phase | The user should FEEL | The one thing the app MUST do | The one thing it must NEVER do |
|---|---|---|---|
| **GOING** (ticket bought, more than 30 days out) | *Claimed.* "That one's mine." The small thrill of a commitment. | Capture the show in one tap with everything filled in (lineup, venue, date, poster art), and quietly confirm that it is saved. | Ask for anything we could look up, or treat a sold-out, months-away show like a to-do item. |
| **COUNTDOWN** (30 days or less) | *Rising.* Anticipation you can check on like a pulse. | Make the number unmissable, in the widget, on the home screen and in the show itself, and make it grow more vivid as the day nears. Offer, never push, prep: recent setlists, set times when they're known. | Nag. No "don't forget!" notifications, no daily pings. Anticipation is the user's, not a re-engagement lever. |
| **DAY-OF** | *Electric, unburdened.* The app is a good friend in your pocket who stays quiet. | Put the essentials one glance away (doors, set times if known, venue), work perfectly with no signal, and then get out of the way. | Demand attention inside the venue. No prompts, no "log it now", no screens that compete with the stage. |
| **RECAP** (the morning after, up to a week) | *Still ringing.* Warm, a little wrecked, wanting to hold on to it. | Catch the memory while it's hot: one tap to rate, an optional caption, the setlist already loaded so they can relive it song by song. | Feel like homework. No required fields, no star-rating guilt, no "you haven't recapped 3 shows" badges. |
| **ARCHIVE** (forever) | *Proud and nostalgic.* "This is who I am." A record collection of nights. | Make the history feel curated and beautiful: numbered, dated and typeset like a back catalogue, with resurfacing ("Five years ago tonight") that makes them smile. | Turn the archive into a scoreboard against other people, or let it look like a spreadsheet. |

---

## 6. Brand voice

**Six adjectives:** **Knowing.** **Warm.** **Brief.** **Wry.** **Reverent** (about the music, never about ourselves). **Unshowy.**

We sound like the friend who has been to more shows than you and never makes you feel small about it. The current app copy ("THE LIGHTS ARE DOWN.", "THE SILENCE AFTER THE ENCORE.", "For people who live for live") is on voice. Keep it.

| Do | Don't |
|---|---|
| Speak like a fan: "The one you still talk about." | Speak like software: "Create your first event entry." |
| Short declaratives. Full stops. Big type earns silence. | Exclamation marks, emoji in UI copy, "Awesome!" |
| Name the feeling: "Still ringing?" | Name the feature: "Open Recap Module." |
| Be specific: "Night 2 at Red Rocks. 23 songs. You rated it 5." | Be generic: "You attended an event." |
| Own privacy plainly: "Only you can see this." | Bury it in legalese, or brag: "We take your privacy very seriously." |
| Let numbers tell a story: "Your 100th show. Same band as your first." | Gamify: "Achievement unlocked! +50 XP" |
| Admit hiccups lightly: "Search hiccuped. Try again in a moment." | Blame the user, or give error codes. |

### Ten sample lines

1. **Empty Home (new user):** "Every show belongs here. Start with the one you still talk about."
2. **Empty Up next:** "Nothing on the calendar. That's a fixable problem."
3. **Empty Archive:** "Your archive starts here. Tap the last great night you remember."
4. **Countdown, 12 days:** "12 days. Start pacing yourself."
5. **Countdown, final morning:** "TONIGHT. Charge your phone, not your expectations."
6. **Day-of, at doors:** "Doors are open. We'll be here after."
7. **Post-show prompt (next morning):** "Still ringing? Rate it before it fades."
8. **Recap saved:** "Kept. No. 47 is in the archive."
9. **Archive resurfacing:** "Five years ago tonight: the encore nobody saw coming."
10. **Yearly recap headline:** "YOUR YEAR LIVE: 38 nights, 11 cities, one voice left."

---

## 7. Metrics

All metrics come from **first-party data only**: the user's own `entries` rows and the enum-only `analytics_events` table. No device IDs, IPs, fingerprinting or third-party SDKs. Reporting is aggregate. No dashboard ever shows an individual user's behaviour to staff.

### North-star metric: **Shows Remembered per month**
> The number of shows that reach ARCHIVE **with a recap** (a rating, caption or photo) **within 7 days** of the show.

Why this one: it only goes up when everything works. People must log shows (GOING), go to them (more shows), stay engaged through the countdown, and care enough to keep the memory (RECAP). It cannot be gamed with notifications or empty sign-ups, and it measures the exact value we promise: a lifelong record of nights that mattered. It is computed server-side from `entries` (`status`, `rating`, `caption`, recap timestamp, and event date), with no new collection needed beyond a recap timestamp.

### Supporting metrics

| # | Metric | Definition | Target (first 12 months) |
|---|---|---|---|
| 1 | **Time to first show** | Median seconds from first app open to first saved entry (`analytics_events`: `app_first_open` → `entry_created`). | Median < 10s, p90 < 20s |
| 2 | **Archive depth at day 7** | Median shows per user 7 days after sign-up. This measures how well import and backfill work. | ≥ 15 (concert heads have deep histories; a thin archive means import failed) |
| 3 | **Countdown coverage** | % of weekly active users with at least one upcoming show (GOING or COUNTDOWN). | ≥ 70% |
| 4 | **Recap rate** | % of attended shows recapped within 48h. | ≥ 60% |
| 5 | **12-week retention of concert heads** | % of users with ≥ 3 shows logged who are still active in week 12. | ≥ 55% |

**Guardrail (must not regress):** *Unexpected egress = 0.* Every network call in the app maps to a documented, user-visible purpose, and CI fails on any new domain. Also track the opt-in rate for aggregate contribution, as a trust signal. **We never optimise it with prompts.** A falling rate is a trust alarm, not a growth task.

---

## 8. The "100x" bar

These are concrete targets. Each one gets an automated check or a timed device run before a stage is called done. Reference device: iPhone 12, real network conditions, release build.

| Area | Target | How it's checked |
|---|---|---|
| Cold start | **< 400ms** to an interactive Home with cached shows (p90) | XCTest launch metric in CI, on device before release |
| First show | **< 10s** from first open to the first show saved (median); sign-in is one tap | Timed run with 5 new users per release; `analytics_events` funnel |
| Log a past show | **1 tap** from a suggestion; **≤ 3 taps and ≤ 6 characters** from search | Scripted UI test counts taps and keystrokes |
| Full history import | **< 60s** from "bring in my history" to a populated archive, from sources the user grants on device (e.g. Calendar via EventKit, Photos date and place clusters, a setlist.fm attended list). **[bet]** on coverage; Capability owns which sources | Timed run with a seeded test account and fixtures |
| Search | **< 300ms** p50, **< 800ms** p95 to results on 4G (cached catalog hits are < 50ms) | Edge Function timing logs (enum-only), client trace |
| Feedback | **< 100ms** visual or haptic response to every tap; **zero spinners** on primary paths | UI test plus design review checklist |
| Recap | **≤ 3 taps, < 15s** for rate, optional caption, save | Scripted UI test |
| Offline | **100%** of add, edit, recap, countdown and archive works in airplane mode | `OfflineSyncTests` extended per feature |
| Widget | Countdown correct to the minute; rolls over to the next show with no app open | Timeline tests on `ShowLifecycle` |
| One-handed | **100%** of primary actions in the bottom thumb zone; every flow completable with one hand | Design review overlay on every screen |
| Stability | **≥ 99.9%** crash-free sessions | First-party crash reporting (Apple's MetricKit, no third-party SDK) |
| Size | App download **< 40MB** | CI size check |
| Accessibility | Every screen works at Dynamic Type AX5 and with full VoiceOver | Accessibility audit in UI tests |
| Data minimum | **0** collected fields that don't feed a visible feature | Data Model review for every migration |

---

## 9. Non-goals for the next 12 months

We are saying no to these on purpose, so that the core gets to 100x.

1. **No social feed, followers, likes or comments.** Sharing is outbound and intentional (a beautiful card to Instagram or iMessage). It is not a network inside the app.
2. **No ticket selling, resale or affiliate checkout** inside the app. Links out are fine, clearly labelled.
3. **No ads, and no ad-supported tier.** Ever, for the personal product. This one is permanent.
4. **No Android or full web app.** The only exception is a read-only share page for a post the user explicitly made.
5. **No artist, promoter or venue dashboards**, and no B2B data products. The aggregate pipeline may be built, but nothing is sold.
6. **No AI chat assistant, and no generated captions by default.** Intelligence shows up as good defaults and prefills, not as a chatbot.
7. **No streaks, XP, badges or leaderboards.** Milestones (your 100th show) are celebrated, not gamified.
8. **No livestreams, video hosting or long-form editorial in the app.** Editorial launches on its own channels first. In the app it is limited to Your Year Live.
9. **No scraping of sources whose terms forbid it**, and no grey-market data. Every source is licensed or user-granted.
10. **No paywall on logging, countdown, recap, archive or export.** Pricing is a founder decision for later and must never lock up someone's memories.

---

## 10. Guidance for each team

### Design (docs/product/DESIGN.md)
- **Optimise for** the first 10 seconds. The sign-in to first-show sequence is the most important flow we have. Prototype it, time it, and redo it until a stranger finishes it without reading.
- **Optimise for** ceremony at the edges and invisibility in the middle. Countdown zero, the first recap and Your Year Live deserve motion and haptics; adding and editing deserve speed.
- Design every screen **empty first, then full, then with 500 shows.** The archive has to look as good at show 500 as at show 1.
- **Avoid** settings screens, tabs beyond two, modals stacked on modals, and any form with more than four fields.
- **Avoid** generic iOS chrome where an editorial treatment fits. Use the type system and Palette, and keep it dark-first.

### Architecture (docs/architecture/ARCHITECTURE.md)
- **Optimise for** local-first. SwiftData is the source of truth for the UI, sync is a background concern, and the cold-start budget (400ms) is a hard constraint.
- **Optimise for** privacy that can be checked: RLS on every table, no privileged keys in the binary, and a CI egress allowlist so that adding a new network domain fails the build.
- Put heavy inference (import, matching, history clustering) **on the device wherever it can run there**. When a server must help, send the minimum query, never the raw personal source (the calendar, a photo).
- **Avoid** third-party SDKs (analytics, crash, attribution, ads) and anything that phones home.
- **Avoid** building aggregate or editorial infrastructure into the personal write path. Aggregation reads only from opted-in, de-identified snapshots, as a separate pipeline.

### Data Structure (docs/architecture/DATA_MODEL.md)
- **Optimise for** the lifetime of a record. Stable IDs, `ShowDay` dates (never `Date`), and a schema that can hold 40 years of shows per user without migration pain.
- Model **provenance on every fact** (from a catalog source, user-entered, or inferred), so the app can prefill confidently and the user can always correct it.
- Design consent as data: `is_private` per entry, aggregate opt-in per user, and a contribution log so that delete propagates to aggregates.
- **Avoid** columns without a visible feature attached, and free-text fields where an enum or reference will do.
- **Avoid** storing raw imported sources. Keep only the resulting show references.

### Capability: data ingestion and value generation (docs/product/CAPABILITIES.md)
- **Optimise for** the "already knows" moment: rank candidate sources (setlist.fm, licensed upcoming-event feeds, on-device Calendar and Photos clustering, user-granted exports) by coverage of concert-head history per minute of user effort.
- Choose the **upcoming-events source** (open decision 7) by coverage of club and festival shows, licensing terms, and whether it can be queried without sending user identity.
- **Optimise for** match quality. A wrong prefill costs more trust than a blank field, so set confidence thresholds and leave a graceful hand-entry path.
- **Avoid** sources that require user credentials stored on our servers, or scraping against terms.
- **Avoid** "value generation" that the user can't see. Every derived insight must show up on a screen within a week of being computed, or it isn't built.

### CCO team: Voice of Customer, Competitive, Segments and JTBD (docs/customer/)
- **Optimise for** the real concert head: 20 or more shows and 2 or more festivals a year. Recruit, quote and segment around them, not the occasional gig-goer.
- Bring back **their words** for the LEXICON ("rail", "barricade", "opener", "night two", "post-show depression"), so our copy sounds like them, not like us.
- In competitive work, find **where people log today** (notes apps, spreadsheets, ticket stubs, setlist.fm, Instagram highlights) and what makes them give up. Our first-impression import must beat their current habit on day one.
- Test every principle in this doc against evidence. If customers contradict it, say so plainly and cite them.
- **Avoid** surveys that lead the answer, collecting any personal data beyond what the research needs, and claims without a URL and a short quote.

---

## Sources

1. Letterboxd scale and Year in Review mechanics: [TheWrap, "Why Letterboxd Is a Hot Takeover Target"](https://www.thewrap.com/industry-news/deals-ma/why-buy-letterboxd-netflix-sony/?.tsrc=rss) ("surpassed 30.7 million members as of the end of the second quarter, an increase of 43% year-over-year"); [Yahoo/IndieWire, 17M members in 2024](https://au.lifestyle.yahoo.com/letterboxd-indie-cinema-secret-weapon-171115178.html); [Letterboxd about](https://letterboxd.com/about/); [Wikiwand: Letterboxd](https://www.wikiwand.com/en/articles/Letterboxd) (diary logging; ten-entry minimum for Year in Review).
2. Strava Year in Sport as a press-driven aggregate report: [GearJunkie, 2024 Trend Report](https://gearjunkie.com/endurance/strava-year-in-sport-trend-report-2024); [BikeRadar, 2025](https://www.bikeradar.com/news/strava-year-in-sport-2025); [PR Newswire, Year in Sport Trend Report](https://prnewswire.com/news-releases/strava-releases-year-in-sport-trend-report-showing-what-makes-and-breaks-motivation-across-generations-302019644.html); [bike-magazin.de, annual report](https://www.bike-magazin.de/en/training/fitness/strava-annual-report-athletes-are-training-together-more-often/) (posts with images got "on average, 3.5 times as many reactions").
3. Superfan economics and live resilience: [Music Business Worldwide, Goldman Sachs Music in the Air takeaways](https://www.musicbusinessworldwide.com/emerging-markets-superfans-and-price-rises-7-takeaways-from-goldman-sachs-new-music-in-the-air-report) ("20% of paid streaming subscribers can be defined as superfans who spend double"); [Music Week, Music in the Air 2024](https://musicweek.com/labels/read/music-in-the-air-2024-live-publishing-and-superfans-boost-goldman-sachs-global-growth-forecast/089723); [Hypebot, Goldman 2026 report](https://www.hypebot.com/goldman-sachs-2026-music-report-the-monetization-era/) ("spending on live music in the US has grown in 31 of the past 35 years"). These figures are reported secondhand and rest on modelling assumptions; check the primary Goldman PDF before using them externally.
4. Spotify Wrapped as an annual cultural moment: [TechCrunch, Wrapped 2025](https://techcrunch.com/2025/12/04/spotify-says-wrapped-2025-is-its-biggest-yet-with-200m-users-in-its-first-day) ("200M users in its first day"); [Music Business Worldwide, +19% YoY](https://www.musicbusinessworldwide.com/spotify-wrapped-campaign-hit-200m-engaged-users-in-24-hours-a-19-yoy-increase); [Spotify Newsroom, 2024 Wrapped](https://newsroom.spotify.com/tag/2024-wrapped/).
5. Current Aftie tone and constraints: `docs/team/CHARTER.md`, `README.md`, `ios/Aftie/Features/**` (existing copy: "EVERY SHOW BELONGS HERE.", "THE LIGHTS ARE DOWN.", "Private by default. Nothing leaves your phone unless you post it.").
