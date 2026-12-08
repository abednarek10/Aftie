# Aftie: Design Spec

Owner: Product Design lead. Status: v1, the spec engineers build from. Date: 2026-12-08.
Reads with: `docs/strategy/NORTH_STAR.md` (principles P1–P10, the rubric, the 100x bar), `docs/customer/VOICE.md` + `LEXICON.md` (words), `docs/customer/SEGMENTS_JTBD.md` (jobs, moments of truth), `docs/customer/COMPETITIVE.md` (what to steal and avoid), `docs/product/CAPABILITIES.md` (the machinery under each surface).

**How to read this.** Every big choice names the principle (P#), job (JTBD ID) or rubric step it serves. **[bet]** marks a design bet to test with a stopwatch and five new users. **[verify]** marks a platform behaviour to confirm on device before building on it. Component names in `CodeStyle` are the names engineers should use. Where a component already exists in `ios/Aftie/Design/Components.swift` or `ios/Shared/`, the spec says so and describes only what changes.

**The design in one paragraph.** Aftie is **one surface and one object**. The surface is Home, a single scrolling magazine issue about you: the next show at the top, the nights still ringing, who you are as a fan, and a wall of ticket stubs that goes back to your first show. The object is the Show, one screen that changes shape as the night moves from ticket to countdown to doors to memory. Everything else is a layer that slides over these two and goes away: Add, Recap, Share, Your Year Live, Settings. There are no tabs, no profile page, no feed and no dashboard. The machinery (photo and calendar scans, ticket parsing, setlists, stats) runs underneath and shows up as finished things for you to keep with one tap.

---

## 0. What changes from Stage 1 (summary for engineers)

| Stage 1 today | This spec | Why |
|---|---|---|
| `FirstShowEmptyState` auto-presents Add for a brand-new user | Replaced by **Find my shows** → **Reveal** (§2). Add is the fallback, not the start | A2 "arrive full" (Opp 9); P5 no blank states |
| `StatusToggle` ("Going / Already went") in Add | **Removed.** One field searches upcoming and past together; the date decides the status (already true in `ManualEntryView.resolvedStatus`) | P2: we can derive it, so don't ask; one fewer control |
| `ShowRow` list rows in the archive | **`StubRow`**: a perforated ticket stub carrying Show #N | VOICE §1f; COMPETITIVE steal #2 |
| Masthead "No. N" counts going + attended | "No. N" = **attended shows under the user's counting rules** | Show #N is identity; upcoming shows aren't in the count yet (VOICE insight 4) |
| `RecapEditor`: 1–10 grid + caption, Save in a corner | **`RecapSheet`**: a five-bar **`RatingMeter`** (half steps, still stored as 1–10), one line, one "Keep it" button in the thumb zone | R1 five-second recap (Opp 9); P6 one thumb |
| `confirmationDialog` before removing a show | **Remove now, `UndoToast` for 6s** | VOICE copy rule 10: always offer undo; fewer modals |
| `ProgressView` in the sign-in button and search field | **`FaderLine`** (a hairline that fills) and skeleton rows; no spinners anywhere | P7; 100x bar "zero spinners" |
| No settings, no export, no delete | **Colophon** (one screen at the foot of Home): privacy, counting rules, notifications, export, delete | P10; NORTH_STAR never-do #9 |
| Widget empty state "THE LIGHTS ARE DOWN." | Shows the archive when nothing is upcoming ("No. 212. Last: Wet Leg.") | P5 |

---

## 1. Information architecture

### 1.1 The argument for the fewest screens

NORTH_STAR §10 says avoid "tabs beyond two" and P4 says every screen must be missed within a week if deleted. We go further: **zero tabs**.

- A tab bar is chrome that says "this app has sections". Aftie has one subject, your shows, ordered by time. Time already gives us the structure: future at the top, present in the middle, past below. One scroll expresses the whole lifecycle in the order the user lives it.
- The beachhead user (The Regular, D2) opens the app for three reasons: when's the next one, rate last night, and look back. All three sit on Home within one thumb-length of scroll from the top.
- Every candidate tab (Stats, Profile, Search, Discover, Settings) fails P4 on its own. Stats is a section of Home (sentences, not charts, P9). Search is the Add field. Discover is cut for now (§7). Settings is the colophon at the foot of the issue, where a magazine keeps it.

### 1.2 The map

```
                         ┌──────────────────────────────────────────┐
  Sign in ─► Find my ─►  │ HOME (the issue)                          │
  (once)     shows       │  Masthead · No. 212                       │
             ─► Reveal   │  [Seasonal cover: Your Year Live / #100]  │
                         │  Up next hero  (going/countdown/day-of)   │──tap──► SHOW (one object,
                         │  More upcoming (stubs with D-count)       │          five phases)
                         │  Still ringing  (rate inline)             │            ├─ Recap sheet
                         │  Were you there? (suggestions)            │            ├─ Share sheet
                         │  On this day                              │            └─ Festival: lineup,
                         │  You, live  (count, Four Shows, sentences)│──tap a sentence─► Home archive
                         │  Archive  (stub wall by year, year rail)  │                   filtered in place
                         │  Colophon ─► Settings & privacy           │
                         │  [Add a show]  floating, thumb zone       │──► Add sheet (one field)
                         └──────────────────────────────────────────┘
  Outside the app: Share Extension card · Countdown widget · Live Activity · notification recap · Lock Screen widgets (Next)
```

**Two screens** (Home, Show). **Five layers** (sheets or full-screen covers that slide over and dismiss back to where you were): Add, Recap, Share, Your Year Live, Settings & privacy. **Five surfaces outside the app** (Share Extension, widget, Live Activity, notification content extension, Lock Screen widgets).

Navigation rules:
- One `NavigationStack` on Home (exists). The only pushed destination is `ShowDetailView`. Nothing pushes from Show except another Show (e.g. tapping "Last was Brooklyn Steel, 2023" in the facts block).
- Layers use `.sheet` (Add, Recap, Share, Settings) or `.fullScreenCover` (Your Year Live, Find my shows, Reveal). **Never a sheet on top of a sheet**, except the system share sheet from Share. If a layer needs another layer, it dismisses first.
- Deep links (exist: `aftie://add`, `aftie://show/<id>`; add `aftie://recap/<id>`, `aftie://year/<yyyy>`, `aftie://settings`).

### 1.3 Where every capability lives (Now and Next), without new chrome

| Capability (CAPABILITIES #) | Lives in | New chrome? |
|---|---|---|
| #1 Universal upcoming catalog | Add sheet results (upcoming group first, then past) | None |
| #2 Share-anything | Share Extension confirm card; Add sheet "Paste ticket link" `PasteButton`; Add sheet screenshot suggestion | A card outside the app; one conditional row |
| #3 Photo-history scan | Find my shows → Reveal (first run); afterwards, "Were you there?" suggestions on Home | None after onboarding |
| #4 Lifetime stats | "You, live" section on Home; facts block on Show | A section, not a screen |
| #5 Day-of card + Live Activity | Up next hero changes shape on show day; Live Activity on Lock Screen and Dynamic Island | None in app |
| #6 Bulk import (setlist.fm, CSV) | "Got more?" row: on Reveal, on Home while the archive has fewer than 10 shows, and in Settings ("Bring in more shows") | One row |
| #7 Tour alerts | Opt-in toggle in Settings; alerts arrive as notifications that open the Add confirm card | A toggle |
| #8 Recap prompt + On this day | Walk-out notification and morning-after notification; "Still ringing" and "On this day" on Home | Sections that appear only when they have something |
| #9 Calendar scan | Inside Find my shows; afterwards, "Were you there?" | None |
| #10 Apple Music seeding + setlist→playlist | Search ranking (invisible); "Make it a playlist" row at the foot of a setlist | One row |
| #11 Siri, App Intents, Spotlight, Lock Screen widgets | System surfaces | None |
| #12 Year recap | **Your Year Live**: a seasonal cover on Home from 1 Dec to 31 Jan | A cover that comes and goes |
| #13 Rarity / bustouts | Inline tags on setlist songs; one Your Year Live card | Inline only |
| #14 Festivals + clashes | Inside a festival's Show screen: "Your lineup" and "Your weekend" sections | Sections, not screens |
| #15 Before they were big | A fact line on Show; one Your Year Live card | Inline only |

---

## 2. The first 60 seconds, frame by frame

This is the most important flow we have (NORTH_STAR §10). Target: **a stranger reaches a living archive with Show #N in under 60s, with 5 taps and zero typing.** The time-to-first-show metric (< 10s median) is measured from the first poster kept, which can happen at ~10s because every poster is tappable the moment it lands.

| t (s) | Frame | What the user sees | Their action | What's happening underneath |
|---|---|---|---|---|
| 0.0 | **F0 Launch** | Black, then the existing `StageLights` drift up behind "AFTIE" at 150pt. Kicker: "For people who live for live". | — | Cold start < 400ms. `SignInView` exists; keep it. |
| 0.6 | **F1 Sign in** | Serif line: "Every show you've been to. Every show you're counting down to." White Apple button. Footnote: "Private by default. Nothing leaves your phone unless you post it." | Tap **Continue with Apple** (tap 1), Face ID | Apple sheet. Then `signInWithApple`. A `FaderLine` fills under the button; no spinner. |
| ~5 | **F2 Find my shows** (the primer) | Full-screen cover. A slow `PosterWall` of 12 blurred, generic `PosterArt` tiles drifts behind (no real data). Headline "YOU'VE BEEN TO MORE SHOWS THAN YOU REMEMBER." Body: "Aftie can find them in your photos and calendar. We look at when and where, on your phone. Nothing is uploaded." Ember button **Find my shows**. Ghost text button "I'll add them myself". | Tap **Find my shows** (tap 2) | This screen **is** the permission priming. It names both permissions and the promise before any system prompt appears. |
| ~6 | **F3 Photos prompt** | System prompt with our purpose string (§6.2). | Tap **Allow Full Access** (tap 3) | `PHPhotoLibrary.requestAuthorization(for: .readWrite)`. `PhotoScanner` actor starts on grant (metadata only). |
| ~7 | **F4 Calendar prompt** | System prompt, shown immediately after (the Reveal is already building behind it). | Tap **Allow Full Access** (tap 4) | `EKEventStore.requestFullAccessToEvents()`. Calendar scan feeds the same matcher. |
| ~7.5 | **F5 Reveal opens** | The cover cross-fades to the Reveal. Kicker with a live `FaderLine`: "Reading your photos and calendar. On your phone." Headline counter: "WE FOUND 0 NIGHTS OUT." Year headers appear as empty skeleton stubs. | Watch | Clusters → on-device gazetteer → `(venue, date)` lookups in parallel batches. |
| ~9–10 | **F6 First poster lands** | The first `RevealCard` "deals" in (§5.8 *Deal*), poster gradient plus artist, venue, date. Soft haptic tick. Counter rolls to 1. Each card already shows a filled ember check (high confidence = pre-kept). | Can tap any card to un-keep | Target: first card < 3s after Photos grant. Upcoming shows from the calendar land in a separate "Coming up" row at the top. |
| 10–35 | **F7 Streaming** | Cards keep dealing in by year (newest year first), the counter keeps rolling, ticks are throttled to at most one per 80ms. Low-confidence matches drop into a separate row at the bottom: "Was this a show?" | Scroll, glance | Scan completes in the background. If the user leaves the app, it keeps going (`BGContinuedProcessingTask` on iOS 26 [verify]; otherwise resumes on next foreground). |
| ~35 | **F8 Done** | `FaderLine` completes and fades. Headline settles: "WE FOUND 37 NIGHTS OUT." Subhead: "The earliest: Wilco, 2014." Pinned at the bottom (thumb zone): ember **Keep all 34** and, under it, the quiet "Got more?" row. | Tap **Keep all 34** (tap 5) | One batched SwiftData save + one outbox mutation per entry. |
| ~36 | **F9 The stack** | Ceremony (§5.8 *Stack*, 1.2s): the cards shrink into stubs and file down into year piles; the masthead count rolls 0 → 34; `.success` haptic at the end. Line: "34 shows. Your archive is open." | — | Home renders under the animation. |
| ~38 | **F10 Home, alive** | Masthead "No. 34". If the calendar found an upcoming show, the Up next hero is already counting down. "You, live" reads "34 shows since Wilco at the Riviera, 2014. Most seen: The National, 4 times." The stub wall runs back to 2014. | Free | Setlists back-fill silently over the next minutes; stubs gain song counts as they arrive. |
| ~40–60 | **F11 First touch** | Nothing nags. If the archive has fewer than 10 shows, a single "Got more?" row sits under the stubs: "setlist.fm username · Share a spreadsheet · Search". | Optional | — |

**Taps: 5. Typing: 0. Time: ~38s median [bet].** The 100x bar for history import is < 60s.

### 2.1 Permission outcomes

| Outcome | What we do |
|---|---|
| Photos **Full**, Calendar **Full** | The flow above. |
| Photos **Limited** | Scan only the selected assets. Under the counter: "You shared some photos, not all. Pick photos from a night out and we'll find the show." A ghost button opens `PhotosPicker` (it needs no permission). |
| Photos **denied**, Calendar granted | The Reveal runs on calendar matches only. Copy adapts: "WE FOUND 3 SHOWS IN YOUR CALENDAR." |
| Scan finds **zero** | No sad screen. Headline: "NOTHING OBVIOUS IN YOUR PHOTOS." Body: "Your shows are still out there. Start with the one you still talk about." The universal search field appears inline, focused, with the "Got more?" row under it. |
| **Everything declined**, or "I'll add them myself" | See §2.2. |

We never ask for a denied permission again with a system prompt. Each later feature that would benefit (morning-after photo picks, for example) shows one quiet inline row with a link to iOS Settings, and the feature still works without it (the user picks photos with `PhotosPicker`).

### 2.2 The fallback when the user declines every permission (still no blank state)

The user lands on **Home in "first night" state** (replaces `FirstShowEmptyState`):

1. Masthead "No. 0" (the zero is set in the serif italic, so it reads as a beginning, not a failure).
2. A full-width **sample stub** at 60% opacity with a dashed ember border, labelled "Show #1 goes here." It shows what the archive will become, so the screen is already beautiful (P5).
3. Headline "THE LIGHTS ARE DOWN." Body: "No problem. Every show belongs here. Start with the one you still talk about."
4. The universal search field **inline on Home** (not a sheet), placeholder "Who did you last see live?". Tapping it focuses it; results stream under it exactly as in Add.
5. Two quiet rows under it:
   - "Got a ticket screenshot? Share it to Aftie from Photos." (with a 3-frame looping illustration of the share sheet, `TimelineView`, static under Reduce Motion)
   - "Have a setlist.fm account? Type your username and your list comes with you."
6. The floating **Add a show** button is hidden in this state (the field is already on screen).

After the first show is added, Home becomes the normal issue and the sample stub is replaced by the real Show #1 with the *Stamp* animation.

### 2.3 Notifications permission is not part of the first minute

We ask for notifications **once, in context**: the first time a user adds an upcoming show *or* keeps their first Reveal. An inline card (not a modal) slides up from the Add-confirm overlay or the Home bottom: "Want a nudge the morning after? One message per show. Nothing else." Buttons: **Yes, the morning after** (calls `UNUserNotificationCenter.requestAuthorization([.alert, .sound])`) and **No thanks**. If declined, the "Still ringing" strip on Home does the job silently.

---

## 3. Core flows, with tap counts against the 100x bar

Counting rule: a tap is any touch that changes state, including system prompts; opening the app from the Home Screen counts as one tap; typing is counted separately in characters.

### 3.0 Scorecard

| Flow | Taps | Typing | Time [bet] | NORTH_STAR target | Status |
|---|---|---|---|---|---|
| First 60 seconds (to a living archive) | 5 | 0 | ~38s | First show < 10s; history < 60s | Meets |
| Add upcoming via search | 2 (open Add, tap result) | 3–6 chars | ~5s | < 10s | Beats |
| Add upcoming via Share sheet (from ticket app/Photos/Mail) | 3 (Share, Aftie, Add) | 0 | ~4s | < 10s | Beats |
| Add via pasted link | 3 (open Add, Paste, Add) | 0 | ~4s | < 10s | Beats |
| Add via latest screenshot suggestion | 2 (open Add, tap suggestion) | 0 | ~3s | < 10s | Beats |
| Log past from a suggestion | **1** (Keep) | 0 | ~1s | 1 tap | Meets |
| Log past via search | 2–3 | ≤ 6 chars ("phish 97") | ~6s | ≤ 3 taps, ≤ 6 chars | Meets |
| Walk-out recap (rating only) | 2 (long-press notification, tap a bar) or **1** on the Live Activity (Next) | 0 | ~3s | ≤ 3 taps, < 15s | Beats |
| Walk-out recap with one line | 4 (long-press, bar, field, Keep) | one line, or dictation | ~12s | ≤ 3 taps + caption, < 15s | Meets on time |
| Morning-after recap (setlist + photos stitched) | 2 (open notification, Keep it) | 0 | ~4s | ≤ 3 taps | Beats |
| Rate from Home ("Still ringing") | 1 | 0 | ~1s | ≤ 3 taps | Beats |
| Day-of essentials | 0 (Lock Screen glance) | 0 | 0s | One glance | Meets |
| Festival: pick 8 acts + reminders | 2 + 8 + 1 | 0 | ~20s | No target; must be zero typing | Meets P1 |
| Share a card | 3 (Share, Share as image, destination) | 0 | ~5s | Deliberate | Meets P3 |
| Export everything | 2 (Settings, Export) + destination | 0 | < 3s for 1,000 shows | 1 tap away (P10) | Meets in spirit (Settings is one tap from the colophon) |
| Delete account | 3 (Settings, Delete, hold 1.5s) | 0 | ~6s | Delete means delete | Meets |

### 3.1 Add an upcoming show

**Search (the common path).** Tap **Add a show** (floating, bottom centre). The Add sheet rises with the field focused and the keyboard up. Type "fonta". Within 50ms, local matches (your own archive and cached catalog) appear; within 300ms (p50), Ticketmaster and setlist.fm results stream into two groups: **Coming up** (soonest first, near your city first) and **Already been** (newest first). Tap the row. The *Stamp* overlay floods ember: "FONTAINES D.C." / "12 days to go." with `.success`. The sheet dismisses at 0.85s and the show slides into Up next with a spring. **2 taps, 5 characters.**

**Share sheet.** In DICE, AXS, Mail, Photos or Safari: Share → **Aftie** (the extension icon). The `ShareConfirmCard` (§4.6) appears over the host app in under 1.5s: poster, "Wet Leg · O2 Academy Brixton · Fri 14 Mar · Doors 7pm". Tap **Add to Aftie**. Card shows "Added. 23 days to go." and closes itself after 1s. The user never left the ticket app. **3 taps, 0 typing.**

**Pasted link.** If `UIPasteboard.general.hasURLs` is true when Add opens (this check does not trigger the paste prompt [verify on iOS 17/18]), a `PasteButton` row sits above the results: "Paste ticket link". Tapping a `PasteButton` grants access without the system alert. The link resolves through the share parser, and the confirm card appears inline as the top result. **3 taps.**

**Screenshot.** If Photos is Full access and a screenshot from the last 48 hours OCRs as a ticket (on-device Vision; barcode region discarded), Add opens with a suggestion row at the top: "From your latest screenshot: Wet Leg, Fri 14 Mar." Tap it. **2 taps.**

**By hand (fallback).** The last row of results is always "Add "{query}" by hand". It pushes the existing `ManualEntryView` (four fields; keep). The date decides Going or Archive (exists).

### 3.2 Log a past show

- **From a suggestion (1 tap).** "Were you there?" cards on Home come from the photo and calendar scans, from post-trip photo clusters, and from shared screenshots that matched past dates. Each card: poster, artist, venue, date, and the evidence in one line ("14 photos that night"). Tap **Keep** → the card becomes a stub and files into the archive with *Stack* in miniature; the masthead count rolls. Swipe left or tap **Not me** → it fades and never returns (stored locally as dismissed).
- **From search.** Same Add sheet. Results group "Already been". Typing a year narrows to that year ("phish 97"). Tap the result. If setlist.fm has the setlist, the stub already shows "23 songs".

### 3.3 The walk-out recap: 5 seconds, offline, 11:40pm, 8% battery (R1, Opp 9)

The moment of truth (SEGMENTS §5.3): if the app asks them to open, log in or wait, the habit is gone.

**Now (notification content extension):**
1. At the estimated end of the show (last known set end + 15 min; otherwise doors + 4h, clamped between 22:30 and 00:30 local) a local notification is delivered with `interruptionLevel = .passive`: no sound, no screen wake, nothing during the set (NORTH_STAR §5 day-of "never").
   - Title: "How was Wet Leg?" Body: "Rate it before you're home."
2. When they pull the phone out on the walk to the train, it's on the Lock Screen. **Long-press** it (tap 1). The `RecapNotificationExtension` (`UNNotificationContentExtension` with `UNNotificationExtensionUserInteractionEnabled = YES`) shows the poster band, the five-bar `RatingMeter` at full width (each bar ≥ 56pt tall) and a single-line field.
3. **Tap a bar** (tap 2). `.selection` haptic, the bar fills ember, the label reads "4 of 5". The rating is written to the App Group outbox (`PendingMutation` JSON in the shared container) immediately. **No network, no app launch, no Face ID.** Done.
4. Optional: tap the line field, type or dictate "Chaise Longue twice", tap **Keep it**. Header changes to "Kept. Show #48." with `.success`.
5. The main app drains the App Group outbox on next launch or background refresh (extends `SyncEngine`).

**Low-battery rules:** the extension renders a static poster band (no `Grain`, no gradients that animate), loads no images, makes no network calls, and its whole UI is ≤ 1 view hierarchy with no `TimelineView`. The notification is local, so it fires with no signal.

**Next (Live Activity):** the same meter appears inside the Live Activity once the show is estimated over (§4.8). Tapping a bar is a `Button(intent: RateShowIntent(entryID:, rating:))` that writes to the App Group. **1 tap from the Lock Screen.** When the Live Activity exists, the passive notification is not scheduled (one prompt per show, never two).

### 3.4 The morning-after recap: setlist and photos stitched automatically (R2, R3, R4)

1. At 10:00 local the next morning, one notification (normal interruption level, only if notifications are on):
   - If not rated: "Still ringing? Wet Leg, last night. Rate it before it fades."
   - If rated at walk-out: "Last night is ready. 21 songs, 3 photos, your 4 of 5."
   - Never both. At most one recap notification per day; a festival weekend gets one, on the Monday.
2. Tap it (tap 1) → `aftie://recap/<id>` opens the Show in **recap phase** with the `RecapSheet` already risen to the medium detent over it:
   - The setlist is already there (fetched in the background overnight; the setlist TTL is 6h).
   - **"Your photos from last night"**: up to 3 on-device picks pre-selected from the photo cluster for that venue and night (chosen by on-device Vision aesthetics score [verify `VNCalculateImageAestheticsScoresRequest`, iOS 18]; fallback: evenly spaced through the cluster). Tap a photo to leave it out. "On your phone. Tap to leave one out." Without Photos access, this row is a single `PhotosPicker` button: "Add photos from last night".
   - The meter (pre-filled if rated at walk-out) and the line.
3. Tap **Keep it** (tap 2). The sheet drops; the hero stub does the *Tear* ceremony; "Kept. Show #48 is in the archive." The Show screen now ends with: "Next up: Fontaines D.C., 12 days." or, if nothing is booked, "Who are you seeing next?" with a button that opens Add (VOICE insight 2: the next show is the cure).

Photos: we store the `PHAsset.localIdentifier` plus a 600px JPEG thumbnail in the app container (not synced, not uploaded). If the original is deleted from Photos, the thumbnail survives on this device (COMPETITIVE: Gigography's photos "unlink"). On another device, the Show shows the poster instead. Settings states this plainly.

### 3.5 Day-of card and Live Activity (X1, Opp 8)

**In app.** At 00:00 on show day, the Up next hero (`UpNextHero`) becomes the **`DayOfCard`**, same 440pt frame, same poster:
- Kicker "TONIGHT"; title; venue · city.
- The big number becomes the doors time when known: "DOORS 7:00". Under it, `CountdownDigits` counts to doors (exists).
- An essentials list (only rows we have data for, never placeholders):
  - "Tickets are in AXS. Open" (deep link to the ticketing app or site that the share parser recorded; otherwise the row is absent; we never show a ticket or QR ourselves, COMPETITIVE avoid #17)
  - Set times if known: "Wet Leg 9:15 · Opener 8:00"
  - "18° and dry at doors" (WeatherKit, with the required Apple Weather attribution in the fine print) (Next)
  - "Leave by 6:40" (on-device `MKDirections`, location While Using, only while the card is visible) (Next)
- "Spoiler-free until you're there." with a text button "See what they've been playing", which reveals the most recent setlist inline (VOICE insight 9).

**Doors ceremony.** If the app is in the foreground when the countdown crosses doors: digits collapse into "DOORS ARE OPEN." with the *House lights* transition and the custom "drop" haptic (§5.9). If it isn't, nothing happens. We never notify at doors.

**Live Activity (Next).** Started at 12:00 local on show day: locally if the app was opened that day, otherwise by ActivityKit push-to-start (iOS 17.2+) from the server's daily job. Opt out in Settings ("Show night on the Lock Screen"). Layouts in §4.8.

### 3.6 Festivals: multi-day, lineup and clashes (X2, CAPABILITIES #14, Later)

A festival is **one Show with child sets** (COMPETITIVE §2.13). It counts as one show unless the user changes the counting rule.

1. **Add** like any show (2 taps). Festival results carry the kicker "Festival · 3 days".
2. On the Show screen (going or countdown phase), the section **Your lineup** shows the whole lineup typeset like a poster (`LineupFlow`, a custom `Layout` that wraps names; size by billing tier: headliners `display.m`, then `headline.l`, then `headline.s`). Kicker "Tap who you're seeing." Tapping a name fills it ember with `.selection`. **No search, no checkboxes, no list.**
3. When set times exist (licensed source or crowd-imported timetable), the section **Your weekend** appears under it: a day switcher ("FRI SAT SUN", the `StatusToggle` pill component, re-used) and a vertical timeline of **only your picks**. Overlaps render as a `ClashBlock`: two acts side by side under the kicker "Clash · 21:30". Tap one to choose it; the other drops to 40% opacity and moves into "Also on". Nothing is hidden for good.
4. One toggle under the timeline: "Buzz me 15 minutes before each set." It schedules local notifications with `interruptionLevel = .timeSensitive` only for picked, unclashed sets.
5. If set times aren't known: "Set times aren't out yet. Share the timetable screenshot when it drops and we'll build your weekend." (The Share Extension recognises timetables; CAPABILITIES #14.)
6. During the festival the Live Activity shows "Next: Idles · 20:15 · Other Stage" (Next+).
7. After: the walk-out notification is suppressed per day; the Monday recap asks "Which sets did you catch?" with your picks pre-ticked (tap to untick). Saved to `Entry.setsSeen`. The festival stub reads "14 sets · 3 days".

Taps: add 2, pick N acts N taps, reminders 1, clash choices 1 each. Zero typing (P1).

### 3.7 Stats and identity: "You, live" (A3, S1)

A section on Home, between the recent stuff and the archive. Never a dashboard (P9): every number is a sentence, and every sentence is true or absent (COMPETITIVE §2.21: a concert head will notice a wrong count).

Layout (§4.3.8): the big count sentence, **Four Shows That Made Me**, then 3–5 sentences chosen by the `StatsEngine` in this priority order, showing only those that pass their threshold:

| Sentence | Shown when | Example |
|---|---|---|
| Count + origin | ≥ 1 show | "212 shows since Wilco at the Riviera, 2009." |
| Most seen | an artist seen ≥ 3 times | "Most seen: Phish, 31 times. Last was Dick's, night 3." |
| Firsts | ≥ 3 firsts this year | "14 firsts this year. Latest: Fontaines D.C." |
| Your room | a venue with ≥ 5 shows | "Your room: Brooklyn Steel. 23 shows." |
| Songs heard live | ≥ 50 songs from setlists | "2,140 songs heard live." |
| Before they were big (Later) | capacity rule passes (CAPABILITIES #15) | "You saw Chappell Roan in a 250-cap room." |
| Pace | ≥ 2 years of data | "38 shows this year. 41 last year." |

- **Tap a sentence** → the archive below filters in place to those shows (a "lens"): Home scrolls to the archive, a pill pinned under the masthead reads "Phish · 31" with an ✕, and non-matching stubs collapse with `.smooth(duration: 0.35)`. No new screen.
- **Show #N** appears on every stub, on the Show hero kicker, on the share card and in the confirm overlay. Milestones (1, 10, 25, 50, then every 100; times seen 5, 10, 25) get the *Stamp* ceremony on the Show when kept: "That's show #100. Welcome to triple digits." Never a badge, never a streak (NORTH_STAR non-goal 7).
- **Firsts** appear as a fact line on Show ("First time seeing Wet Leg.") and as a small ember "FIRST" kicker on the stub.
- **Four Shows That Made Me.** Four poster tiles in a row. Empty: "Your four. The shows that made you." + **Choose four** → a sheet listing the archive as compact stubs with multi-select (max 4, counter "2 of 4"). We pre-sort the user's highest-rated shows to the top but **pre-select nothing** (VOICE copy rule 10: never decide for them). Also reachable from a Show's menu: "Make it one of my four".
- **Counting rules** are the user's (VOICE insight 4): festivals count as one show or every day; couch tours exist as a log type (Later) that never counts unless the user says so. The count never "corrects" them.

### 3.8 Your Year Live (S1, Opp 8)

**Name: "Your Year Live."** It is the North Star's name and it is ours. The cover headline uses the year: "2026, LIVE." Never "Wrapped" (LEXICON row 61). Flag for the lead: COMPETITIVE §2.9 reports, unverified, that the Live Nation app uses "Year in Live", which is close. Check the mark before launch; the fallback name is "Your Year in Shows" (LEXICON row 61).

- **When.** A seasonal cover on Home from 1 December to 31 January (the year closes on 31 December; December shows join as they're logged, with the line "Counting through New Year's Eve."). Free, always (NORTH_STAR non-goal 10; COMPETITIVE avoid #8). Every past year stays reachable from the year header in the archive ("2025 · Your Year Live").
- **Format.** `.fullScreenCover`, a vertical story of 8–10 cards. Tap the right two-thirds to advance, the left third to go back, swipe down to close. The progress is a row of hairline segments at the top (no autoplay timer; it's the user's pace, and P7 says nothing should rush them).
- **Cards (each one stat, one sentence, typeset as a magazine spread, P9):**
  1. Cover: "2026, LIVE." / "Your year in shows. Only yours."
  2. "38 nights out." (with the stubs of the year fanned behind)
  3. "11 cities. 3 countries."
  4. "Most seen: Big Thief, 4 times."
  5. "14 firsts. The first was Wet Leg in January."
  6. "Your highest-rated night: Fontaines D.C., Brixton. 5 of 5." (with the user's own line if they wrote one; their words are the headline)
  7. "Busiest month: October. 7 shows."
  8. Data-earned card, only if true: rarest song ("You heard 'Harpua', first time in 412 shows.") or before-they-were-big.
  9. Four Shows of the year (auto: top 4 by rating, editable from this card).
  10. Close: "38 nights. One voice left." then "Next up: Fontaines D.C., 12 days." or "Who are you seeing next?"
- **Thin years.** Fewer than 3 shows: three cards only, ending with "A quiet year. 2 shows, every one counted." Zero: no cover at all.
- **Share.** Each card has a "Share this card" text button at the bottom that renders it 1080×1920 through the Share composer (§3.9). No account, no link, no username on the image.
- **Accuracy.** Every number is computed on-device from the user's own rows by `StatsEngine` with the user's counting rules. No generated copy, no invented genres or labels (VOICE §6; COMPETITIVE §2.21).

### 3.9 Share card: deliberate, designed, private by default (S2, P3)

- **Entry points:** Show screen "Share" text button; a Your Year Live card; a milestone stamp. Never automatic, never a prompt.
- **The composer** (`ShareComposer`, a sheet at `.large`): a live preview at the top and two format chips: **Stub** (1080×1350, 4:5, for feeds and messages) and **Poster** (1080×1920, 9:16, for Stories). Under the preview, three toggles that default to the most private sensible set:
  - Rating: **on**
  - Your line: **off** (it was written for you)
  - A photo: **off** (photos include friends and strangers, VOICE §7)
- Privacy line under the toggles: "Made on your phone. Only what you see here is shared."
- **Share as image** → `ImageRenderer` at scale 3 → `ShareLink(item: Image, preview:)`. The PNG goes to the system share sheet. Nothing is uploaded, no link back to Aftie, no profile URL. A small "aftie" wordmark sits at the foot of the card (reach through artefacts, NORTH_STAR rubric step 6).
- **Design of the card:** the paper stub (§5.4) on the show's poster gradient; Show #N large in the stub's tear-off; artist in `display`; venue and date in serif italic; rating as the five-bar meter printed in ember ink.

### 3.10 Settings and privacy: one screen, plain language

The colophon at the foot of Home ("Aftie. Private by default." · **Settings & privacy** · **Export my shows**) opens `SettingsView` as a sheet. One scrolling page, no sub-screens, no toggles that need reading twice. Sections in order:

1. **Your privacy, plainly.** Four statements set in serif, each a fact, no toggles: "Your shows are private. Only you can see them." / "Your photos never leave your phone unless you share a card." / "We never sell your data. Not to anyone, not ever." / "No ads. No trackers."
2. **What counts as a show.** Festivals: *One show* / *Every day counts* (segmented pill). "Your count, your rules."
3. **Nudges.** Toggles: "The morning after" (on if the user allowed notifications), "On this day" (**off** by default: resurfacing lives quietly on Home until the user asks for more), "Show night on the Lock Screen" (Live Activity, Next), "Tour announcements" (Next, off, opt-in; the explainer says the server will know which artists you follow and your city, CAPABILITIES #7).
4. **Permissions.** One row each for Photos, Calendar, Notifications, Apple Music, showing the current state in words ("Full access", "Some photos", "Off") and opening iOS Settings (`UIApplication.openSettingsURLString`). We never re-prompt.
5. **Bring in more shows.** setlist.fm username · Share a spreadsheet · Scan photos and calendar again.
6. **Your data.** **Export my shows**; **Sign out**; **Delete my account** (§3.11).
7. **Credits.** "Listings from Ticketmaster. Setlists from setlist.fm. Artist data from MusicBrainz." with links. App version.

(Later, behind its own launch decision: "Help the scene: add my ratings to Aftie's anonymous year-end charts. Never with your name. Groups of 50 or more only." Off by default, never prompted, NORTH_STAR never-do #10.)

### 3.11 Deletion and export

- **Remove one show.** Show menu → "Remove show". The Show pops, the stub collapses out of the archive, `.warning` haptic, and an `UndoToast` sits above the Add button for 6s: "Removed. Undo". The delete mutation is queued only when the toast expires (or the app backgrounds). Removing a sourced show never deletes the catalog row (RLS already ensures this).
- **Export.** Tap **Export my shows**. A `FaderLine` fills across the row (< 3s for 1,000 shows, built on-device from SwiftData). Then the system share sheet with `aftie-shows-2026-12-08.zip` containing `shows.csv` (one row per show: date, artist, lineup, venue, city, country, status, rating out of 5, line, sets seen, Show #) and `shows.json` (the same, plus ids and provenance). Photos are not exported (they are already in the user's library); the export notes their local identifiers. Row confirmation: "Ready. 212 shows."
- **Delete account.** Tap **Delete my account** → sheet at `.medium`:
  - Headline "DELETE EVERYTHING?" Body: "This removes every show, rating and line from our servers and this phone. It can't be undone."
  - Ghost button **Export first** (runs export, then returns here).
  - **`HoldToConfirmButton`**: "Hold to delete everything". A 1.5s press fills the capsule ember from left to right with a rising `.impact` ramp; release early cancels. No typing (P1), no accidental deletes.
  - On completion: Sign in with Apple token revocation (Apple requires it), server delete, local wipe (`wipeLocalData` exists), widget snapshot cleared, return to `SignInView` with the footnote replaced for this one time: "Deleted. Thanks for the nights."
- **Sign out.** Confirmation line under the row: "Your shows stay safe in your account. This phone forgets them."

---

## 4. Screen-by-screen spec

Shared rules for every screen:
- **Background** `Ink.night`, with `.preferredColorScheme(.dark)` at the app root. The app is dark-only (§5.2).
- **Primary action** in the bottom 40% of the screen (P6). Every screen passes the one-handed overlay review.
- **No spinners.** Loading is a `FaderLine`, a skeleton (`.redacted(reason: .placeholder)` over real layout) or optimistic content. Anything under 150ms shows nothing at all.
- **Offline** is a state, never an error: the masthead's "Offline · saved" (exists) and per-section quiet lines.
- **Errors** say what happened lightly and offer the next action, in one line (NORTH_STAR §6: "Search hiccuped").

### 4.1 Sign in (`SignInView`, exists)

- **Purpose:** one tap to an account. Nothing else.
- **Layout, top to bottom:** `StageLights` + `Grain(0.09)` full bleed → spacer → kicker → "AFTIE" `display.xxl` → serif tagline → 48pt gap → `SignInWithAppleButton(.continue)` 56pt capsule → footnote.
- **Copy:** S1–S6 (§6).
- **States:** default; working (replace the `ProgressView` overlay with a `FaderLine` under the button and dim the button to 0.6); offline error; generic error (footnote turns ember).
- **Motion:** existing staggered rise, `.spring(response: 0.9, dampingFraction: 0.8).delay(0.1)`. On success: *Curtain up* (§5.8) into Find my shows.
- **Haptics:** none on the Apple button (the system handles it); `.success` when the session is established.

### 4.2 Find my shows and Reveal (`FindMyShowsView`, `RevealView`; new, `.fullScreenCover`)

**Find my shows**
- **Purpose:** earn two permissions with one honest promise.
- **Layout:** `PosterWall` (3 columns of generic `PosterArt` tiles, `.blur(radius: 18)`, drifting upward at 6pt/s; static under Reduce Motion) → gradient to `Ink.night` from 40% height → kicker "Before we start" → headline `display.l` → serif body → (bottom) `EmberButton("Find my shows", fullWidth: true)` → text button "I'll add them myself" → fine print.
- **Copy:** F1–F6.
- **Haptics:** `.impact(weight: .medium)` on the primary (exists in `EmberButton`).

**Reveal**
- **Purpose:** the jaw-drop. Their own history arriving on its own.
- **Layout:** sticky header (kicker + `FaderLine` while scanning; headline counter `display.l` with `.contentTransition(.numericText())`; subhead) → "Coming up" horizontal row (only if calendar found upcoming shows) → year sections: year in `display.l` at 16% opacity (the existing archive year style), a 2-column `LazyVGrid` of `RevealCard`s (poster 3:4, ember check top-trailing, artist `headline.s`, venue · date `caption` in `Ink.dim`) → "Was this a show?" row of low-confidence cards (dashed border, buttons "Yes, keep it" / "Not a show") → bottom safe-area inset (`.safeAreaInset(edge: .bottom)`) with `EmberButton("Keep all \(n)")` and the "Got more?" row.
- **States:** scanning (skeleton stubs in each year section, `FaderLine` running); streaming; done; zero found (§2.1); limited; error ("The scan stopped. Your phone may be busy. Try again" + button). Offline: the scan still clusters on-device; catalog lookups queue, and cards show the venue and date with "Details when you're back online" until they resolve.
- **Motion:** *Deal* per card (staggered 40ms); counter rolls; on Keep all, *Stack*.
- **Haptics:** `.impact(flexibility: .soft, intensity: 0.4)` per arrival, throttled (≤ 1 per 80ms, ≤ 30 total, then silent); `.selection` on un-keep / re-keep; `.success` at the end of *Stack*.

### 4.3 Home (`HomeView`, exists; restructured)

**Purpose:** the whole live-music life in one scroll, ordered by time.

**Layout, top to bottom** (a `ScrollView` with a `LazyVStack(pinnedViews: [.sectionHeaders])` for the archive part):

1. **Masthead** (exists). Date kicker + sync state; "AFTIE" `display.l`; trailing "No. 212" (serif italic 20, `.contentTransition(.numericText())`); `Rule`. Change: the count is attended shows under the counting rules.
2. **Seasonal cover** (only when relevant), a 220pt `CoverCard`: Your Year Live (1 Dec–31 Jan), or "Show #100 is Friday." when a milestone is upcoming. Dismissible with a swipe; returns next season.
3. **Up next hero** (`UpNextHero`, exists; 440pt). Phase-aware: going (date-forward, "Ticket's in."), countdown (`CountdownDigits`, exists), day-of (`DayOfCard`, §3.5). Under the countdown, one serif line by distance (copy H6–H10).
   - Empty: `EmptyCard` (exists) "THE SILENCE AFTER THE ENCORE." / "That's a fixable problem." / "Add your next show".
4. **More upcoming.** `StubRow(style: .upcoming)` for the rest, trailing D-count (ember at ≤ 7 days; exists in `ShowRow`).
5. **Still ringing** (only when ≥ 1 attended show in the last 7 days has no rating): header `headline.l` "Still ringing"; a horizontal `ScrollView` of 280×200 `RingingCard`s (poster band, title, "How was it?", inline `RatingMeter` at compact size). **Tapping a bar saves the rating right there** (1 tap); the card flips to "Kept. Show #48." and slides out after 1.2s. Cards leave on their own after 7 days with no trace and no guilt (NORTH_STAR §5 recap "never").
6. **Were you there?** (only when there are pending suggestions): up to 3 `SuggestionCard`s stacked; "See all 12" expands inline (no new screen).
7. **On this day** (only when an attended show shares today's month and day in a past year): one `CoverCard` at 160pt: "Five years ago tonight: Big Thief at the Fillmore." Tap opens the Show.
8. **You, live** (§3.7): `headline.l` header; the count sentence in `display.m`; `FourShowsRow`; 3–5 `SentenceStat` rows (serif 19 with the key number set in `numerals` inline; each row a `Button` with `PressableStyle`).
9. **Archive.** Header "Your archive" + count. Year sections with pinned headers (year in `display.l` at 16% + "{n} shows" kicker; tap the header to open that year's Your Year Live once it exists). `StubRow(style: .archive)` per show.
   - **`YearRail`** on the trailing edge when the archive spans ≥ 4 years: a vertical column of two-digit years ("26 25 24 …") in `kicker(9)`; drag to scrub with `.selection` per year and `ScrollViewReader.scrollTo(year)`; hidden from VoiceOver (headings rotor does the job).
10. **"Got more?"** row (only while archive < 10).
11. **Colophon.** `Rule`, "Aftie. Private by default." serif italic, then two text buttons: "Settings & privacy" · "Export my shows". Padding to clear the Add button.

**Floating:** `EmberButton("Add a show", systemImage: "plus")` (exists), bottom centre, 12pt above the safe area. On iOS 18, `onScrollGeometryChange` hides it on fast downward scroll and returns it on any upward scroll or at rest for 0.6s; on iOS 17, it's always visible.

**Pull down** past the masthead opens the Add sheet (threshold 90pt, `.impact(weight: .light)` at the threshold) and replaces the existing `.refreshable` (sync already runs on foreground and on every write; a manual pull-to-sync is a developer affordance, not a user one).

**States**
- **First night** (no shows; §2.2).
- **Normal.**
- **500 shows.** Must hold 60fps: `LazyVStack`, `StubRow` with no `Grain` (the grain lives only on heroes and cards), poster gradients cached as `Poster` values (pure, already deterministic). The year rail appears. The masthead and Up next stay identical. Cold start < 400ms renders from SwiftData with `StatsSnapshot` read from the App Group (no recompute on launch).
- **Offline:** masthead "Offline · saved"; everything else works (100x bar: 100% offline).
- **Syncing:** masthead "Syncing" with ember dot (exists).
- **Lens active:** pill under the masthead "Phish · 31 ✕"; sections other than the archive collapse; the Add button stays.

**Motion:** new shows spring into place (exists: `.spring(response: 0.5, dampingFraction: 0.85)`); stubs expand to Show with *Spotlight*.
**Haptics:** `.selection` on year-rail ticks; `.impact(weight: .light)` on the pull threshold; `.success` on inline rating saves.

### 4.4 Add sheet (`AddShowView`, exists; simplified)

- **Purpose:** one field that finds any show, upcoming or past.
- **Presentation:** `.sheet`, `.presentationBackground(Ink.night)`, `.presentationCornerRadius(28)` (exists), `.presentationDetents([.large])`.
- **Layout, top to bottom:** kicker "Add a show" + close ✕ (exists) → **the field** (`display.m` 40pt, placeholder "Who?") with a `FaderLine` as its underline while a request is in flight (replaces the `ProgressView`) → `PasteButton` row (only when the pasteboard has a URL) → screenshot suggestion row (only when found) → results:
  - **In your archive** (local, instant; only when the query matches shows you already have; tapping opens that Show, it doesn't add it),
  - **Coming up** (soonest first),
  - **Already been** (newest first; "Add a year to go further back" hint when > 20 results),
  - "Add "{query}" by hand" (always last).
- **Rows:** `ResultRow` (exists) with `DateBlock(showYear: true)`, title, venue · city, "23 songs" kicker for past shows, and a trailing ember ⊕ or "Already yours" check.
- **Empty field state:** the hint (exists) plus, if the user has upcoming shows from the same artists' tours or Apple Music library artists on tour (Next), a short "Near you soon" list. Otherwise just the hint.
- **States:** idle; typing < 2 chars (local results only); loading > 150ms (three skeleton rows under any local results); loaded; no results (A9); offline (A10); failed (A11).
- **Motion:** results `.animation(.smooth(duration: 0.25))` (exists). On add: *Stamp* (`AddedOverlay`, exists; add the Show #N or "{n} days to go." line). The sheet dismisses at 0.85s (exists).
- **Haptics:** `.success` on add (exists); `.impact(weight: .light)` on Paste.

### 4.5 Manual entry (`ManualEntryView`, exists; keep)

Four fields, offline, date decides status. Changes: the Add button label becomes "Add to my shows" (exists) and the status line uses copy A14/A15. No other change. It stays the only form in the app (NORTH_STAR: no form over four fields).

### 4.6 Share Extension confirm card (`AftieShare` target, new)

- **Purpose:** a ticket anywhere becomes a show without leaving that app.
- **Layout:** a custom `UIViewController` hosting SwiftUI at a fixed 420pt height, corner radius 28, over the host app's dimmed context: kicker "Found a show" → poster band (120pt `PosterArt`) with title `display.s` → venue · city, date, "Doors 7pm" if known → privacy line "Read on your phone. The image stays here." → `EmberButton("Add to Aftie", fullWidth: true)` → text button "Not this one".
- **Multiple shows** in one share (a festival email, a spreadsheet): the card lists up to 5 compact rows with checks, and the button becomes "Add 3 shows". Spreadsheets with more rows hand off to the app: "Open Aftie to bring in 212 shows."
- **States:** parsing (poster band shows a skeleton, `FaderLine` under the kicker; target < 1.5s for links and passes, < 3s for screenshots); found; ambiguous ("Which one?" with up to 3 candidates); not found ("Couldn't read a show from this. Open Aftie to add it by hand." + "Open Aftie"); offline (parsed on-device; saved to the outbox with "Saved. Details fill in when you're back online.").
- **Motion:** card rises with `.spring(response: 0.45, dampingFraction: 0.9)`; on add, the poster band floods ember (*Stamp* at card scale) and the card closes itself after 1s.
- **Haptics:** `.success` on add.

### 4.7 Show (`ShowDetailView`, exists; one screen, five phases)

- **Purpose:** everything about one night, shaped by where it is in its life.
- **Layout, top to bottom:**
  1. **Hero** (exists, 480pt stretchy). Kicker line: "Show #48" (archive/recap), or "Festival · 3 days", then phase label (exists; copy D1). Title `display.xl`; venue `headline.m`; place; date serif. The hero's lower edge is a **perforation** (`StubShape` edge) when the show is attended: the Show *is* the stub.
  2. **Phase panel:**
     - going/countdown: `CountdownDigits(size: 64)` (exists) + footnote D2 ("Counting to ~8pm doors until real times are out.") which disappears once a real doors time exists.
     - day-of: the `DayOfCard` essentials list (§3.5).
     - recap (unrated): the `RecapPanel` (exists) with an inline full-width `RatingMeter` (1 tap saves) and "Add a line" text button.
     - archive: the rating as a meter + "4.5" in `numerals(72)`, and the user's line in serif italic 21 within quotes (exists).
  3. **Facts** (`FactLines`, new): 1–3 serif lines from `StatsEngine`: "Your 3rd time seeing Wet Leg. First was The Garage, 2022." / "First time seeing Fontaines D.C." / "Your first show at Brooklyn Steel." Each fact that mentions another show is tappable and pushes that Show.
  4. **Photos** (recap/archive, only when the user has picks): a 3-up row of thumbnails, 4:5, 12pt radius; tap opens the system Photos asset where available, else a full-bleed viewer.
  5. **Setlist** (exists): spoiler-gated before the show (D6), numbered across sets (exists), "Encore" kicker in ember (exists), data-earned tags inline after the song name in `kicker(9)` ember: "BUSTOUT · 412 SHOWS", "TOUR DEBUT", "FIRST TIME YOU'VE HEARD IT" (Later, CAPABILITIES #13). Foot: "Setlist via setlist.fm ↗" (exists) and, Next, "Make it a playlist" (Apple Music).
  6. **Festival sections** (festivals only): Your lineup, Your weekend (§3.6).
  7. **Next up** (recap/archive, only for the most recent show): "Next up: Fontaines D.C., 12 days." or "Who are you seeing next?" + Add.
  8. **Actions row:** text buttons "Share" and "Edit" (manual shows only) on the left. "Remove" moves into the menu.
- **Toolbar menu** (`ellipsis`, exists): Edit details (manual only), Rate and add a line, Counts toward your total (toggle with check), Make it one of my four, Share, Remove show (destructive).
- **States:** setlist loading (skeleton bars, exists); no setlist (D9); offline setlist (D10); show deleted elsewhere (exists: pops silently).
- **Motion:** opened with *Spotlight* (zoom from the stub or hero; iOS 18 `.navigationTransition(.zoom(sourceID:in:))` with `.matchedTransitionSource` on the stub; iOS 17 default push). Recap save: *Tear*.
- **Haptics:** `.selection` on meter steps; `.success` on keep; `.warning` on remove (exists).

### 4.8 Recap sheet (`RecapSheet`, replaces `RecapEditor`)

- **Purpose:** rate and keep one line in under 15 seconds.
- **Presentation:** `.sheet`, `.presentationDetents([.medium, .large])`, `.presentationDragIndicator(.visible)`, `.presentationBackground(Ink.night)`.
- **Layout, top to bottom:** kicker "Your night" (ember) → title `display.m` (2 lines max) → "How was it?" serif 22 → `RatingMeter` (full width, 72pt tall) → the line field (serif italic 20, `axis: .vertical`, `lineLimit(1...4)`, 280-character cap with no visible counter until 240) + `Rule` → "Only you can see this." footnote → **Morning-after only:** "Your photos from last night" row → **bottom:** `EmberButton("Keep it", fullWidth: true)`.
- The keyboard never appears on open (P1). The field is focused only if the user taps it.
- **States:** fresh; editing an existing recap (button reads "Save"); offline (saves to outbox; no difference visible).
- **Motion:** meter bars fill with `.spring(response: 0.25, dampingFraction: 0.7)` (exists in `RecapEditor`). On Keep: sheet drops, *Tear* on the Show hero.
- **Haptics:** `.selection` per half-step; `.success` on Keep; milestone stamp adds the "drop" pattern.

### 4.9 Walk-out notification extension (`RecapNotificationExtension`, new)

- **Layout:** poster band 64pt with title `display.s` → "How was it?" `headline.m` → `RatingMeter` (full width, 56pt) → one-line field → "Keep it" (appears only after a rating or text). Background `Ink.night`; no grain.
- **States:** default; rated ("Kept. Show #48." replaces the question); offline (identical, writes to the App Group).
- **Haptics:** `.selection` on bar; `.success` on Keep.

### 4.10 Live Activity (`ShowActivityAttributes`, Next; reuses `WidgetSnapshot.NextShow` shape and `CountdownDisplay`)

`ContentState.phase`: `.beforeDoors`, `.doorsOpen`, `.onStage(artist:, until:)`, `.over`, `.kept(showNumber:)`.

| Surface | beforeDoors | doorsOpen | onStage | over | kept |
|---|---|---|---|---|---|
| **Lock Screen** (poster gradient band, 160pt) | "TONIGHT" kicker; `Text(timerInterval: now...doors, countsDown: true)` in `numerals(44)`; title; "Doors 7:00 · Brixton" | "Doors are open. We'll be here after." | "On stage: Wet Leg" + `Text(timerInterval:)` to set end (only with set times) | "How was it?" + five-bar meter (`Button(intent:)`) | "Kept. Show #48." then ends (`dismissalPolicy: .after(+30min)`) |
| **Dynamic Island compact** | leading: poster dot; trailing: `timerInterval` | trailing "OPEN" | trailing "LIVE" | trailing "RATE" | trailing "#48" |
| **Minimal** | ember dot | ember dot | pulsing ember dot (static under Reduce Motion) | ember ring | check |
| **Expanded** | title, venue, doors, set times list | same | current + next act | the meter | the stub |

Updates come only when set times change (server push) or on phase boundaries computed locally (`staleDate`). No updates during the set unless set times exist: the Live Activity stays quiet in the venue (NORTH_STAR §5).

### 4.11 Widgets (`CountdownWidget`, exists)

- **systemSmall/systemMedium:** keep as built. Change the empty state: if `attendedCount > 0`, show "No. 212" in `numerals(58)` with "Last: Wet Leg, 3 weeks ago." (needs `lastAttended` added to `WidgetSnapshot`); only a brand-new user sees "THE LIGHTS ARE DOWN. / Tap to add your next show." (exists).
- **Lock Screen (Next):** `accessoryRectangular` "12 DAYS · Fontaines D.C."; `accessoryCircular` the number of days over "DAYS"; `accessoryInline` "Fontaines D.C. in 12 days". All reuse `CountdownDisplay.headline`.
- **StandBy:** the systemSmall view at full bleed works as is.

### 4.12 Share composer (`ShareComposer`, new) — §3.9

- **Layout:** preview (aspect-fit, 70% of the sheet height, 20pt radius, subtle shadow) → format chips ("Stub" / "Poster", the `StatusToggle` pill re-used) → three toggles (`Toggle` with `.tint(Ink.ember)`, labels "Rating", "Your line", "A photo") → privacy line → `EmberButton("Share as image", fullWidth: true)`.
- **States:** rendering (< 100ms; preview updates live on toggle with `.smooth(duration: 0.2)`); photo toggle on with no picks (opens `PhotosPicker` inline).
- **Haptics:** `.selection` on chips and toggles; `.impact(weight: .medium)` on Share.

### 4.13 Your Year Live (`YearLiveView`, new) — §3.8

- **Layout per card:** full bleed; background is the poster gradient of the card's subject (most-seen artist, top show) or `Ink.night` with `StageLights`; kicker top-leading "2026 · 4 of 10"; the stat as a `display.xl` number; the sentence in serif italic 24; the supporting object (stubs fanned with `rotationEffect` −6°…+6°, or four posters); bottom: "Share this card" text button.
- **States:** building (cover shows "Setting the type." with a `FaderLine`, < 1s on-device); thin year (3 cards); offline (works fully; it's on-device).
- **Motion:** *Page* between cards; the number rolls up from 0 on each card (`.contentTransition(.numericText())`, 0.6s), skipped under Reduce Motion.
- **Haptics:** `.impact(flexibility: .soft, intensity: 0.5)` on each advance; the custom "drop" on the closing card.

### 4.14 Settings & privacy (`SettingsView`, new) — §3.10, §3.11

- **Layout:** sheet `.large`; kicker "Settings & privacy" + ✕; sections as `VStack` blocks separated by `Rule` (not a `Form`: P "no generic iOS chrome where an editorial treatment fits"); section headers in `headline.l`; statements in serif 19; toggles and pills right-aligned; destructive row last in ember.
- **States:** export running (`FaderLine` on the row); export ready; delete sheet; signed-out.
- **Haptics:** `.selection` on toggles; the hold ramp on delete.

### 4.15 Four Shows picker (`FourShowsPicker`, new)

- Sheet `.large`. Header "Your four." + "2 of 4" counter (numerals). Compact `StubRow`s sorted by rating, then recency. Tap to select (ember check; max 4; a fifth tap does nothing with `.impact(weight: .light)` and the counter pulses). `EmberButton("These are my four")` in the bottom inset.

---

## 5. Design system evolution

### 5.1 Type scale (Dynamic Type-native)

Keep the existing voice: SF compressed black for display, condensed bold for names, expanded semibold for kickers, New York (system serif) for prose, monospaced compressed numerals. **Change:** every token scales with Dynamic Type. `Typeface` currently uses fixed `CGFloat` sizes; replace with tokens built on `@ScaledMetric(relativeTo:)` sizes so they grow with the user's setting.

```swift
// Design/Type.swift
enum TypeToken {
    case displayXXL, displayXL, displayL, displayM, displayS
    case headlineL, headlineM, headlineS
    case serifL, serifM, serifS
    case kicker, kickerS
    case numeralsXL, numeralsL, numeralsM, numeralsS
}
// Each token = (base size, weight, width/design, relativeTo text style, max scale).
// Implement as a ViewModifier: .type(.displayL) that reads a @ScaledMetric for the size.
```

| Token | Base pt | Face | `relativeTo` | Max scale | Used for |
|---|---|---|---|---|---|
| `displayXXL` | 150 | system black, `.compressed` | `.largeTitle` | 1.0 (already maximal; wraps instead) | Sign-in wordmark |
| `displayXL` | 84 | black, compressed | `.largeTitle` | 1.3 | Show hero title, Year Live numbers |
| `displayL` | 64 | black, compressed | `.largeTitle` | 1.4 | Masthead, Up next title, Reveal counter, year headers |
| `displayM` | 40 | black, compressed | `.title` | 1.6 | Add field, empty-card titles, count sentence, recap title |
| `displayS` | 30 | black, compressed | `.title2` | 1.8 | Widget title, share-card title in extension |
| `headlineL` | 28 | bold, `.condensed` | `.title2` | 2.0 | Section headers ("Up next", "Setlist") |
| `headlineM` | 22 | bold, condensed | `.title3` | 2.2 | Stub artist, venue on hero |
| `headlineS` | 17 | bold, condensed | `.headline` | 2.5 | Card titles, widget names |
| `serifL` | 22 | serif regular italic | `.title3` | 2.2 | Taglines, recap question |
| `serifM` | 19 | serif italic | `.body` | 2.5 | Stat sentences, empty-state body, facts |
| `serifS` | 15 | serif italic | `.callout` | 2.5 | Footnotes under countdowns |
| `kicker` | 11 | semibold, `.expanded`, tracking 0.2em, uppercase | `.caption` | 2.0 | Kickers |
| `kickerS` | 9 | semibold, expanded | `.caption2` | 2.0 | Units under numerals, setlist tags |
| `numeralsXL` | 72 | black, compressed, `.monospacedDigit()` | `.largeTitle` | 1.3 | Rating on Show, widget numeral |
| `numeralsL` | 54 | as above | `.largeTitle` | 1.4 | Countdown on hero |
| `numeralsM` | 30 | as above | `.title` | 1.8 | DateBlock day |
| `numeralsS` | 15 | as above | `.subheadline` | 2.5 | D-counts, setlist numbers |

Body text that isn't in the table (list subtitles, footnotes) uses the system text styles (`.subheadline`, `.footnote`) as it does today.

### 5.2 Colour tokens

Dark-only. Aftie is a premium printed object, not a utility; a light mode halves the design work and dilutes the poster system. The one light object is the paper stub, which carries light where it means something. (Re-evaluate if users ask; the rubric says easiest to undo, and tokens make it possible.)

Existing `Ink` (keep): `night #0A0A0C`, `stage` (raised), `paper #F3EFE6`, `ember #FF5A36` (the one accent), `dim` (paper 56%), `faint` (paper 32%), `hairline` (paper 12%).

**Changes and additions (sparingly):**

| Token | Value | Why |
|---|---|---|
| `Ink.faint` | paper at **40%** (was 32%) | 32% on night is ~2.6:1 and fails WCAG even for large text. 40% is ~3.5:1: allowed for large text (≥ 18pt bold or 24pt) and non-text UI. Body-size secondary text uses `dim` (~5.9:1). |
| `Ink.carbon` | `#1A1814` | Text ink on paper stubs and share cards (~14:1 on paper). |
| `Ink.emberInk` | `#C2381A` | Ember for text on paper (~4.5:1 on paper; plain ember on paper is ~2.6:1). Used only on stubs and share cards. |
| `Ink.perforation` | paper at 20% | The dashed tear line on stubs. |

No green, no red, no blue. Success is ember plus `.success` haptic plus a word ("Kept."). Destructive is ember text plus the word. Ember on night is ~6.4:1, so it's safe for text at any size.

### 5.3 Poster-art system

The poster is how a show looks everywhere, with no images and no network (`Poster` / `PosterArt`, exist and deterministic via FNV-1a). Three tiers, in priority order:

1. **The user's cover photo** (optional, local only). After a recap with photos, "Use as cover" in the photo row's context menu. Stored as a local thumbnail; never synced, never uploaded. On other devices the show falls back to tier 3.
2. **Typeset lineup poster** (festivals and multi-act bills): tier 3's gradient with the lineup set in billing tiers (`LineupFlow`), like a gig poster.
3. **Generative poster** (default, exists): seeded by the show title. Keep the seed as the *artist or festival name*, not the show, so the same artist always wears the same light across years (the archive gains rhythm: your 31 Phish stubs share one colour). Add the year as a second, subtle variable: rotate the radial glow's centre by `(year % 7) * 0.08` so each year of the same artist looks related but not identical.

We do **not** show Ticketmaster or other third-party images in the archive (CAPABILITIES §2.3: no rehosting; drop after the show). They may appear in Add results for upcoming shows, hot-linked, at 40% opacity under the gradient, and are never stored.

### 5.4 The ticket stub motif

VOICE §1f: "I miss having tangible concert tickets to put in a memory box." The archive is the shoebox. Every attended show is a stub.

**`StubShape`** (a `Shape`): a rounded rectangle (radius 14) with two semicircle notches (radius 9) cut from the top and bottom edges at 26% of the width from the leading edge, using `.fill(style: FillStyle(eoFill: true))` or path subtraction. A vertical dashed line (`StrokeStyle(lineWidth: 1, dash: [3, 4])`, `Ink.perforation`) joins the notches.

**`StubRow`** (replaces `ShowRow` in the archive), 88pt tall at default size:
- **Tear-off (left 26%):** `Ink.stage` fill with a 4pt leading edge in the poster's `a` colour (the archive's colour rhythm). "No." `kickerS` over the Show number in `numeralsM` (e.g. "048"). Under it, the date "14 MAR" `kickerS` in ember.
- **Body (right 74%):** artist `headlineM` (1 line), venue · city `.subheadline` `Ink.dim` (1 line), and a third line in `kickerS` `Ink.faint` with whatever is earned: "FIRST" (ember), "23 SONGS", "FESTIVAL · 14 SETS", "5TH TIME".
- **Trailing:** the rating as a mini meter (five 3×14pt bars) with the number "4.5" in `numeralsS`, or nothing if unrated (no "unrated" mark, no guilt).
- **Upcoming variant** (`style: .upcoming`): no Show number (it hasn't happened); the tear-off shows the `DateBlock` instead and the trailing shows the D-count.

**The paper stub** is the export object (share card, Year Live closing card): `Ink.paper` card stock with `Grain(0.05)` in `.multiply` blend, `Ink.carbon` type, `Ink.emberInk` details, the poster gradient as a 6pt band at the top, and a printed-looking serial "AFTIE · No. 048 · ADMIT ONE".

**Ceremony: *Tear*.** When a recap is kept, the Show hero's perforated edge shows the tear-off separating by 6pt and rotating 2° (`.offset` + `.rotationEffect`, spring 0.35/0.6), then settling back. `.impact(flexibility: .rigid, intensity: 0.8)` at the separation.

### 5.5 Iconography stance

Words first. Aftie is a magazine; the type does the work.
- **Allowed SF Symbols** (weight `.black` or `.heavy`, sized to the adjacent text): `xmark` (close), `ellipsis` (menu), `plus` (in the Add button only), `checkmark`, `arrow.right` (inline text CTAs), `arrow.up.right` (external links), `square.and.pencil` (by hand; exists), `ticket.fill` (day-of tickets row only).
- **No icon-only buttons** except close and the menu, both with `accessibilityLabel`.
- **No tab icons** (there are no tabs). **No emoji** in UI copy or notifications (NORTH_STAR §6; this overrides the 🎸 in the CAPABILITIES #8 example). **No custom icon set.**
- The app icon and wordmark stay typographic.

### 5.6 Dynamic Type rules

The 100x bar: every screen works at AX5.
1. Every text uses a `TypeToken` or a system text style. No fixed `.system(size:)` outside `TypeToken`.
2. `minimumScaleFactor` is allowed **only** on display titles, never below 0.6, and only for `lineLimit` ≥ 2. At accessibility sizes (`dynamicTypeSize.isAccessibilitySize`), titles drop the line limit and wrap instead.
3. Use `ViewThatFits` (or an `isAccessibilitySize` branch) for horizontal layouts that break:
   - `CountdownDigits`: HStack of four units → 2×2 grid → "12 days, 4 hours" as a sentence at AX3+.
   - `StubRow`: tear-off moves above the body (a vertical stub) at AX1+; the row height becomes intrinsic.
   - `DateBlock` becomes an inline "14 Mar 2026" text at AX1+.
   - `ClashBlock`: side-by-side → stacked with "or" between.
4. The hero frames (440/480pt) become `minHeight` at accessibility sizes so content can grow.
5. Tap targets ≥ 44×44pt always; the `RatingMeter` bars are ≥ 44pt wide and 56pt tall in every context except the read-only mini meter.

### 5.7 VoiceOver rules

1. **One element per stub.** `StubRow` uses `.accessibilityElement(children: .ignore)` with a label like "Show 48. Wet Leg at O2 Academy Brixton, London. Friday 14 March 2026. Rated 4 and a half out of 5. First time seeing them." and `.accessibilityActions`: "Rate", "Share", "Remove".
2. **Headings.** Masthead, section headers and year headers get `.accessibilityAddTraits(.isHeader)`, so the rotor jumps by year.
3. **Countdowns.** Exists: `CountdownDigits` ignores children with a day+hour label. Add `.accessibilityAddTraits(.updatesFrequently)` and round the label to the minute so it doesn't chatter.
4. **`RatingMeter`** is one adjustable element: `.accessibilityValue("4 and a half out of 5")`, `.accessibilityAdjustableAction` steps by half; double-tap with no value sets 3.
5. **Ceremonies announce.** *Stamp*, *Stack* and *Tear* post `AccessibilityNotification.Announcement("Kept. Show 48 is in the archive.")`.
6. **Decorative views hidden:** `Grain`, `EqualizerBars` (exists), `StageLights`, `PosterWall`, `YearRail`.
7. **The poster** is described once, by the title, never as "gradient".
8. **Live Activity and widgets** provide `accessibilityLabel`s that read as sentences ("Fontaines D.C. at Brixton Academy, in 12 days").

### 5.8 Motion vocabulary

Timing tokens (`Motion` enum): `instant 0.1s`, `quick 0.2s`, `base 0.35s`, `slow 0.6s`, `ceremony 1.2s`. Springs are named; engineers use the names, not raw numbers.

| Name | Where | Spec |
|---|---|---|
| **Press** | Every tappable | `PressableStyle` (exists): scale 0.96 (0.98 for rows), `.spring(response: 0.25, dampingFraction: 0.6)` |
| **Roll** | Every count (masthead, Reveal counter, D-counts, Year Live) | `.contentTransition(.numericText(countsDown:))` + `.snappy` (exists) |
| **Curtain** | Sheets and covers | System sheet; covers use `.transition(.opacity.combined(with: .scale(0.98)))` at `slow` |
| **Curtain up** | Sign in → Find my shows | `StageLights` brightens 20% over `slow`, wordmark scales 1.0 → 1.04 and fades, cover fades in |
| **Spotlight** | Stub/hero → Show | iOS 18: `.navigationTransition(.zoom(sourceID: entry.id, in: ns))` with `.matchedTransitionSource`. iOS 17: system push |
| **Deal** | Reveal cards, suggestions | insertion `.scale(0.92).combined(with: .opacity).combined(with: .offset(y: 24))`, `.spring(response: 0.5, dampingFraction: 0.8)`, stagger 40ms |
| **Stack** | Keep all (Reveal) | `ceremony`: cards scale to stub size and `matchedGeometryEffect` into year piles; counter rolls; ends with `.success` |
| **Stamp** | Add confirmed, milestone | Ember flood (`AddedOverlay`, exists): `.opacity.combined(with: .scale(1.08))`, `.spring(response: 0.35, dampingFraction: 0.75)`, hold 0.85s |
| **Tear** | Recap kept | §5.4 |
| **House lights** | Countdown reaches doors (foreground only) | `ceremony`: digits collapse (`.scale(0.6).opacity`), poster brightness +0.15, "DOORS ARE OPEN." rises with `.spring(response: 0.6, dampingFraction: 0.7)`; "drop" haptic |
| **Page** | Year Live cards | `.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity)`, `base`, `.easeOut` |
| **Collapse** | Remove, lens filtering, dismissed suggestions | `.smooth(duration: 0.35)` height to zero + opacity |
| **Fader** | `FaderLine` loading | Indeterminate: a 30%-width ember segment sweeps along the hairline every 1.4s, `.easeInOut`. Determinate: fills left to right |

**Reduce Motion** (`@Environment(\.accessibilityReduceMotion)`): every transition becomes a `quick` cross-fade; *Deal* and *Stack* become fades; `StageLights`, `PosterWall`, `EqualizerBars` and `PulsingDot` freeze on their first frame; numeric rolls become instant. **Low Power Mode** (`ProcessInfo.isLowPowerModeEnabled`): same as Reduce Motion, plus `Grain` off.

### 5.9 Haptic vocabulary

Via `.sensoryFeedback` (iOS 17) unless noted. **Every tap gets feedback in < 100ms** (100x bar): visual via *Press*, haptic per this table.

| Feedback | When |
|---|---|
| `.impact(weight: .medium)` | Primary ember buttons (exists) |
| `.impact(weight: .light)` | Ghost and text buttons (exists), pull-to-add threshold, Paste, a refused fifth pick |
| `.selection` | Meter half-steps, toggles, pills, year-rail ticks, picking a lineup act, choosing a clash |
| `.success` | Show added, recap kept, Keep all done, export ready |
| `.warning` | Show removed (with undo) (exists) |
| `.error` | Only a real failure the user must act on (rare; sign-in failure) |
| `.impact(flexibility: .soft, intensity: 0.4)` | Each Reveal card arrival (throttled), each Year Live advance (0.5) |
| `.impact(flexibility: .rigid, intensity: 0.8)` | *Tear* |
| Hold ramp (Core Haptics `CHHapticEngine`, continuous intensity 0.2 → 1.0 over 1.5s, then a sharp transient) | `HoldToConfirmButton` |
| **"The drop"** (Core Haptics: three transients at 0, 120, 240ms rising 0.4/0.6/0.9 sharpness, then a 300ms continuous at 0.7) | *House lights*, milestone stamps, the Year Live closing card |

No haptics in widgets (not possible) or during a show other than set reminders the user turned on.

### 5.10 New and changed components (engineer index)

| Component | New / changed | Notes |
|---|---|---|
| `TypeToken` + `.type(_:)` modifier | New | Replaces direct `Typeface` calls over time; `Typeface` stays for the widget, made scalable |
| `StubShape`, `StubRow` | New | §5.4 |
| `RatingMeter` | New | Five bars; `rating: Binding<Int?>` stored 1–10; tap bar k = 2k, drag for halves, tap the current top bar again to clear; sizes `.full`, `.compact`, `.mini` |
| `FaderLine` | New | Replaces every `ProgressView` |
| `UndoToast` | New | 6s, above the Add button, `.safeAreaInset(edge: .bottom)` |
| `HoldToConfirmButton` | New | §3.11 |
| `SentenceStat`, `FourShowsRow`, `FourShowsPicker` | New | §3.7 |
| `RingingCard`, `SuggestionCard`, `CoverCard` | New | §4.3 |
| `YearRail` | New | §4.3 |
| `RevealCard`, `PosterWall` | New | §4.2 |
| `DayOfCard` | New | Phase variant of `UpNextHero` |
| `FactLines` | New | §4.7 |
| `LineupFlow` (`Layout`), `ClashBlock` | New | §3.6 |
| `ShareComposer`, `ShareCardRenderer` | New | §3.9 |
| `Motion`, `Haptics` enums | New | Names in §5.8–5.9 |
| `UpNextHero`, `CountdownDigits`, `EmberButton`, `GhostButton`, `PressableStyle`, `PosterArt`, `Grain`, `Kicker`, `DateBlock`, `Rule`, `EmptyCard`, `StatusToggle` (re-used as a generic pill), `AddedOverlay` | Keep | Small changes noted inline |
| `ShowRow`, `RecapEditor`, `FirstShowEmptyState`, `ProgressView` uses | Retire | Replaced as above |

---

## 6. Copy deck

Rules applied to every string (NORTH_STAR §6, VOICE copy principles):
- Short declaratives. Full stops. **No exclamation marks.** No emoji.
- Fan nouns: show, set, setlist, opener, headliner, doors, set times, lineup, clash, encore, stub. **Never** "event", "experience", "content", "engagement", "entry", "item", "user", "Wrapped", "vibes", "bestie", "unlock", "level up", "streak", "achievement". (Attribution copy says "Listings from Ticketmaster", not "Event data".)
- Earned dialect only (**careful** terms appear only behind data: bustout, surprise songs, gap, B2B, couch tour).
- Localise: en-GB/IE/AU use "gig" for show and "support" for opener (LEXICON rows 3, 8). Strings marked ⟨gig⟩ swap.
- Numbers come with a sentence. Privacy is said plainly at the moment it matters.
- `{braces}` are variables. Ordinals are localised ("3rd").

### 6.1 Sign in
| ID | Where | String |
|---|---|---|
| S1 | Kicker | For people who live for live |
| S2 | Wordmark | AFTIE |
| S3 | Tagline | Every show you've been to. Every show you're counting down to. |
| S4 | Footnote | Private by default. Nothing leaves your phone unless you post it. |
| S5 | Offline error | You're offline. Connect once to sign in. |
| S6 | Generic error | Couldn't sign in. Try again. |

### 6.2 Find my shows, permissions, Reveal
| ID | Where | String |
|---|---|---|
| F1 | Kicker | Before we start |
| F2 | Headline | YOU'VE BEEN TO MORE SHOWS THAN YOU REMEMBER. |
| F3 | Body | Aftie can find them in your photos and calendar. We look at when and where, on your phone. Nothing is uploaded. |
| F4 | Primary | Find my shows |
| F5 | Secondary | I'll add them myself |
| F6 | Fine print | You can change this any time in Settings. |
| P1 | `NSPhotoLibraryUsageDescription` | Aftie looks at when and where your photos were taken to find the shows you've been to. It happens on your phone. Your photos are never uploaded. |
| P2 | `NSCalendarsFullAccessUsageDescription` | Aftie looks for shows in your calendar, on your phone. Your calendar is never uploaded. |
| P3 | Notifications primer (inline card) | Want a nudge the morning after? One message per show. Nothing else. |
| P4 | Primer buttons | Yes, the morning after · No thanks |
| P5 | `NSLocationWhenInUseUsageDescription` (Next) | Used on show day to work out when to leave. Only while Aftie is open. Never stored. |
| P6 | `NSAppleMusicUsageDescription` (Next) | Aftie reads the artists in your library to put them first in search. It only changes your library when you make a playlist. |
| R1 | Scanning kicker | Reading your photos and calendar. On your phone. |
| R2 | Counter | WE FOUND {n} NIGHTS OUT. (n = 1: WE FOUND ONE NIGHT OUT.) |
| R3 | Calendar-only counter | WE FOUND {n} SHOWS IN YOUR CALENDAR. |
| R4 | Subhead when done | The earliest: {artist}, {year}. |
| R5 | Coming-up row header | Coming up |
| R6 | Primary | Keep all {n} |
| R7 | Low-confidence header | Was this a show? |
| R8 | Low-confidence buttons | Yes, keep it · Not a show |
| R9 | Card evidence line | {n} photos that night |
| R10 | Limited access | You shared some photos, not all. Pick photos from a night out and we'll find the show. |
| R11 | Zero found, headline | NOTHING OBVIOUS IN YOUR PHOTOS. |
| R12 | Zero found, body | Your shows are still out there. Start with the one you still talk about. |
| R13 | Stack line | {n} shows. Your archive is open. |
| R14 | Got more? | Got more? setlist.fm username · Share a spreadsheet · Search |
| R15 | setlist.fm field | Your setlist.fm username |
| R16 | setlist.fm done | {n} shows came with you. |
| R17 | Scan error | The scan stopped. Your phone may be busy. Try again. |

### 6.3 Home
| ID | Where | String |
|---|---|---|
| H1 | Masthead count | No. {n} |
| H2 | Masthead status | Offline · saved · Syncing |
| H3 | Add button | Add a show |
| H4 | First night, headline / body | THE LIGHTS ARE DOWN. / No problem. Every show belongs here. Start with the one you still talk about. |
| H5 | First night, field / sample stub / share hint | Who did you last see live? / Show #1 goes here. / Got a ticket screenshot? Share it to Aftie from Photos. |
| H6 | Under countdown, > 30 days | {n} days out. Ticket's in. |
| H7 | 8–30 days | {n} days. Start pacing yourself. |
| H8 | 2–7 days | This week. {weekday}. |
| H9 | 1 day | Tomorrow. Charge your phone, not your expectations. |
| H10 | Day-of / at doors | TONIGHT. Doors {time}. / Doors are open. We'll be here after. |
| H11 | Up next empty | Nothing on the calendar / THE SILENCE AFTER THE ENCORE. / That's a fixable problem. / Add your next show |
| H12 | Still ringing | Still ringing · How was it? · Kept. Show #{n}. |
| H13 | Suggestions | Were you there? · Keep · Not me · See all {n} |
| H14 | On this day | {Five} years ago tonight: {artist} at {venue}. (1 year: One year ago tonight: …) |
| H15 | You, live: count | {n} shows since {artist} at {venue}, {year}. |
| H16 | Most seen | Most seen: {artist}, {n} times. Last was {venue}, {year}. |
| H17 | Firsts | {n} firsts this year. Latest: {artist}. |
| H18 | Your room | Your room: {venue}. {n} shows. |
| H19 | Songs | {n} songs heard live. |
| H20 | Pace | {n} shows this year. {m} last year. |
| H21 | Four Shows, empty | Your four. The shows that made you. · Choose four |
| H22 | Archive | Your archive · {year} · {n} shows |
| H23 | Lens pill | {artist} · {n} |
| H24 | Colophon | Aftie. Private by default. · Settings & privacy · Export my shows |
| H25 | Next up after a recap | Next up: {artist}, {n} days. / Who are you seeing next? |
| H26 | Seasonal milestone cover | Show #{n} is {weekday}. |

### 6.4 Add, manual, Share Extension
| ID | Where | String |
|---|---|---|
| A1 | Kicker | Add a show |
| A2 | Field placeholder | Who? |
| A3 | Hint | Artist, festival or venue. Add a year for older shows: "Phish 1997". |
| A4 | Result groups | In your archive · Coming up · Already been |
| A5 | Paste row | Paste ticket link |
| A6 | Screenshot row | From your latest screenshot: {artist}, {date}. |
| A7 | By hand | Add "{query}" by hand |
| A8 | Already added | Already yours |
| A9 | No results | No dates found for "{query}". Add it by hand in four taps. |
| A10 | Offline | You're offline. Add it by hand. It syncs when you're back. |
| A11 | Failed | Search hiccuped. Try again in a moment, or add it by hand. |
| A12 | Stamp, upcoming | {ARTIST} / {n} days to go. (0: Tonight.) |
| A13 | Stamp, past | {ARTIST} / Show #{n}. |
| A14 | Manual status, future | Upcoming. We'll start the countdown. |
| A15 | Manual status, past | In the past. It goes in your archive. |
| X1 | Share card kicker | Found a show |
| X2 | Share card button | Add to Aftie · Add {n} shows |
| X3 | Share card privacy | Read on your phone. The image stays here. |
| X4 | Share card done | Added. {n} days to go. |
| X5 | Share card ambiguous | Which one? |
| X6 | Share card not found | Couldn't read a show from this. Open Aftie to add it by hand. |
| X7 | Share card offline | Saved. Details fill in when you're back online. |
| X8 | Timetable recognised | Timetable read. {n} set times for {festival}. |

### 6.5 Show
| ID | Where | String |
|---|---|---|
| D1 | Phase kickers | Got tickets · Counting down · Tonight · Fresh memory · In the archive · Show #{n} · Festival · {n} days |
| D2 | Countdown footnote | Counting to ~8pm doors until real times are out. |
| D3 | Facts | First time seeing {artist}. |
| D4 | Facts | Your {ordinal} time seeing {artist}. Last was {venue}, {year}. |
| D5 | Facts | Your first show at {venue}. |
| D6 | Spoilers | Spoiler-free until you're there. · See what they've been playing |
| D7 | Setlist | Setlist · {n} songs · Encore · Setlist via setlist.fm |
| D8 | Earned tags (careful) | BUSTOUT · {gap} SHOWS · TOUR DEBUT · FIRST TIME YOU'VE HEARD IT |
| D9 | No setlist | No setlist on record for this one. |
| D10 | Offline setlist | The setlist lands when you're back online. |
| D11 | Day-of rows | Tickets are in {app}. Open · {artist} {time} · {temp}° and dry at doors · Leave by {time} |
| D12 | Menu | Edit details · Rate and add a line · Counts toward your total · Make it one of my four · Share · Remove show |
| D13 | Undo | Removed. Undo |
| D14 | Milestone stamp | That's show #100. Welcome to triple digits. (#1: Show #1. Everything starts here. #50: Show #50. Half a hundred nights.) |

### 6.6 Recap, notifications, Live Activity
| ID | Where | String |
|---|---|---|
| C1 | Recap kicker / question | Your night / How was it? |
| C2 | Line placeholder | The moment you'll still talk about. |
| C3 | Privacy | Only you can see this. |
| C4 | Button | Keep it |
| C5 | Saved | Kept. Show #{n} is in the archive. |
| C6 | Photos row | Your photos from last night · On your phone. Tap to leave one out. |
| C7 | Photos without access | Add photos from last night |
| C8 | Meter value (VoiceOver and label) | {n} of 5 · {n} and a half of 5 |
| N1 | Walk-out (passive) | How was {artist}? / Rate it before you're home. |
| N2 | Morning after, unrated | Still ringing? {artist}, last night. Rate it before it fades. |
| N3 | Morning after, rated | Last night is ready. {n} songs, {m} photos, your {r} of 5. |
| N4 | Festival Monday | {festival} is over. Which sets did you catch? |
| N5 | On this day (opt-in) | {Five} years ago tonight: {artist} at {venue}. |
| N6 | Set reminder | {artist} in 15 minutes. {stage}. |
| N7 | Tour announcement (Next, opt-in) | {artist} just announced {city}, {date}. You've seen them {n} times. |
| L1 | Live Activity | TONIGHT · Doors {time} · Doors are open. We'll be here after. · On stage: {artist} · How was it? · Kept. Show #{n}. |

### 6.7 Festivals
| ID | Where | String |
|---|---|---|
| V1 | Lineup | Your lineup · Tap who you're seeing. |
| V2 | Weekend | Your weekend · Also on |
| V3 | Clash | Clash · {time} · Choose one. You can change it. |
| V4 | No set times | Set times aren't out yet. Share the timetable screenshot when it drops and we'll build your weekend. |
| V5 | Reminders | Buzz me 15 minutes before each set. |
| V6 | Times caveat | Times from the festival timetable. Check on site. |
| V7 | After | Which sets did you catch? |
| V8 | Festival stub line | {n} sets · {d} days |

### 6.8 Your Year Live and sharing
| ID | Where | String |
|---|---|---|
| Y1 | Cover | {YEAR}, LIVE. / Your year in shows. Only yours. / Open it |
| Y2 | December note | Counting through New Year's Eve. |
| Y3 | Cards | {n} nights out. · {n} cities. {m} countries. · Most seen: {artist}, {n} times. · {n} firsts. The first was {artist} in {month}. · Your highest-rated night: {artist}, {venue}. {r} of 5. · Busiest month: {month}. {n} shows. |
| Y4 | Earned cards (careful) | You heard "{song}", first time in {gap} shows. · You saw {artist} in a {cap}-cap room. |
| Y5 | Close | {n} nights. One voice left. |
| Y6 | Thin year | A quiet year. {n} shows, every one counted. |
| Y7 | Building | Setting the type. |
| Y8 | Share | Share this card |
| W1 | Composer formats / toggles | Stub · Poster · Rating · Your line · A photo |
| W2 | Composer privacy | Made on your phone. Only what you see here is shared. |
| W3 | Composer button | Share as image |
| W4 | Card serial (printed on paper stub) | AFTIE · No. {n} · ADMIT ONE |

### 6.9 Settings, export, delete
| ID | Where | String |
|---|---|---|
| T1 | Title | Settings & privacy |
| T2 | Privacy statements | Your shows are private. Only you can see them. · Your photos never leave your phone unless you share a card. · We never sell your data. Not to anyone, not ever. · No ads. No trackers. |
| T3 | Counting | What counts as a show · Festivals: One show · Every day counts · Your count, your rules. |
| T4 | Nudges | The morning after · On this day · Show night on the Lock Screen · Tour announcements |
| T5 | Tour opt-in explainer | To tell you when artists you love announce near you, Aftie needs to know which artists and your city. Nothing else. |
| T6 | Permissions | Photos · Calendar · Notifications · Apple Music — Full access · Some photos · Off · Open Settings |
| T7 | Photos note | Photos you add stay on this phone. Other devices show the poster. |
| T8 | Bring in more | Bring in more shows · Scan photos and calendar again |
| T9 | Export | Export my shows · A spreadsheet and a JSON file. Every show, rating and line. · Ready. {n} shows. |
| T10 | Sign out | Sign out · Your shows stay safe in your account. This phone forgets them. |
| T11 | Delete sheet | DELETE EVERYTHING? · This removes every show, rating and line from our servers and this phone. It can't be undone. · Export first · Hold to delete everything |
| T12 | After delete | Deleted. Thanks for the nights. |
| T13 | Credits | Listings from Ticketmaster. Setlists from setlist.fm. Artist data from MusicBrainz. |
| T14 | Aggregate opt-in (Later) | Help the scene · Add my ratings to Aftie's anonymous year-end charts. Never with your name. Groups of 50 or more only. |

### 6.10 Widgets
| ID | Where | String |
|---|---|---|
| G1 | Kicker | Next up |
| G2 | Empty, archive exists | No. {n} / Last: {artist}, {relative time}. |
| G3 | Empty, brand new | THE LIGHTS ARE DOWN. / Tap to add your next show. |
| G4 | Lock Screen inline | {artist} in {n} days |

(Count: 140+ strings across 10 groups.)

---

## 7. What we cut, and why

| Cut | Why |
|---|---|
| **Tab bar** (any tabs) | One subject, ordered by time; each candidate tab fails P4 on its own (§1.1). |
| **Profile page** | Identity lives on Home ("You, live"). A profile implies an audience; there isn't one (private by default, P3). |
| **Social feed, followers, likes, comments, friend graph** | NORTH_STAR non-goal 1. Sharing is outbound, as an image. |
| **"Who with" as a social link** | Deferred. If it ships (Next+), it's a private free-text line with a "Solo" chip, never a tag that notifies anyone. |
| **Public share pages and links on share cards** | Nothing leads back to a profile because no profile exists. The read-only share page in NORTH_STAR §9.4 waits for an explicit post feature. |
| **Discover / "events near you" tab** | Fails P8 (more scrolling). Discovery arrives as specific shows: tour alerts (opt-in) and the "Next up" nudge. |
| **Charts, graphs, maps of venues** | P9: data is typeset, not charted. A venue map is also a picture of where you live and when you're away (COMPETITIVE avoid #7). |
| **Badges, streaks, XP, "goals"** | Non-goal 7; VOICE copy rule 3. Milestones are celebrated once, on the show itself. |
| **Stars and the 1–10 grid** | Stars carry guilt; ten buttons don't fit a thumb at 11:40pm. Five bars with halves keep 10 levels of precision (the stored value doesn't change). |
| **The Going / Already went toggle** | The date decides (P2). One fewer decision in the most important flow. |
| **Archive sort and filter UI** | The archive is chronological, always. Tapping a stat sentence filters it; search finds anything. |
| **Onboarding carousel or tour** | The Reveal *is* the tour: the product explains itself by working. |
| **Confirmation dialogs** | Undo replaces them (except account delete, which uses hold-to-confirm). |
| **Spinners** | P7. Replaced by `FaderLine`, skeletons and optimistic UI. |
| **Light mode** | Dark-only keeps the premium object consistent; the paper stub carries the light (§5.2). |
| **Showing tickets or QR codes** | Never be the app that must work at the door (COMPETITIVE avoid #17). We link to where the ticket lives. |
| **In-show prompts, check-ins, "post now"** | NORTH_STAR §5 day-of "never"; COMPETITIVE avoid #11. The walk-out prompt is passive and arrives after the estimated end. |
| **Background location, geofenced auto check-in** | Trust (rubric step 1); CAPABILITIES §5. |
| **Generated captions, AI recaps, chat assistant** | Non-goal 6; VOICE §6 (Wrapped 2024 backlash). The user's line is theirs. |
| **Daily or weekly engagement notifications** | Max one recap prompt per show; "On this day" notifications are opt-in. |
| **A Settings tree** | One page. Anything that needs a sub-screen gets cut or becomes a sentence. |
| **Paywalled recap or export** | Non-goal 10; COMPETITIVE avoid #8. |
| **A watch app** | Later at most (CAPABILITIES #17). The Live Activity reaches the watch on its own. |

---

## 8. Build order for design work

Design leads engineering by one slice. Each item ships with: final copy (from §6), the empty/loading/offline/error states, the Dynamic Type AX5 and VoiceOver pass, and a stopwatch run with five new users where it touches a timed target.

### Now (next ~6 weeks; CAPABILITIES "Now")

| # | Design work | Maps to | Why this order |
|---|---|---|---|
| N1 | **Foundation:** `TypeToken` with Dynamic Type, `Ink.faint` fix, `Ink.carbon`/`emberInk`, `Motion` + `Haptics` enums, `FaderLine` replacing every `ProgressView`, `UndoToast` | P7, 100x accessibility | Everything else is built from these. Cheap. |
| N2 | **Universal Add sheet:** remove `StatusToggle`, grouped results ("In your archive / Coming up / Already been"), richer Ticketmaster rows (time, doors), `PasteButton` row, Stamp shows Show #N or days-to-go | CAP #1; G1 (Opp 8) | The first-add moment of truth (SEGMENTS §5.2). |
| N3 | **Share Extension confirm card** (links, `.pkpass`, screenshots) | CAP #2; B2 (Opp 9) | The highest-opportunity "never type" job. |
| N4 | **Stub archive:** `StubShape`, `StubRow`, Show #N, counting rules, `YearRail`, the 500-show performance pass | VOICE §1f; A1 (Opp 8) | Makes every existing user's archive feel like the premium object. |
| N5 | **Recap:** `RatingMeter`, `RecapSheet`, *Tear*, "Still ringing" on Home, walk-out `RecapNotificationExtension`, morning-after notification, "On this day" on Home | CAP #8; R1 (Opp 9), R2 (Opp 8) | The retention loop and the north-star metric (Shows Remembered). |
| N6 | **"Got more?" import:** setlist.fm username and CSV via Share | CAP #6; A2 (Opp 9) | Lets the lighthouse community (jam archivists) arrive full before the photo scan ships. |
| N7 | **You, live v1:** count sentence, `SentenceStat`s, lens filtering, Four Shows + picker, facts on Show, milestones | CAP #4; A3, S1 | Identity is why a head evangelises. |
| N8 | **Settings & privacy, export, delete, sign out**, `HoldToConfirmButton`, widget empty-state fix | P10; never-do #9 | Required for trust and App Store account-deletion rules. |
| N9 | **Share composer** (Stub and Poster) | S2; reach | Cheap once the stub exists; the start of the growth loop. |

### Next (~6–12 weeks; CAPABILITIES "Next")

| # | Design work | Maps to |
|---|---|---|
| X1 | **Find my shows + Reveal** (photos, calendar, limited/denied/zero states, *Deal*, *Stack*), the First-night fallback, "Were you there?" suggestions | CAP #3, #9; A2 (Opp 9); the first 60 seconds |
| X2 | **Day-of card** (tickets row, set times, WeatherKit, leave-by) + **Live Activity** with the in-activity rating meter; *House lights* | CAP #5; X1 (Opp 8); R1 at 1 tap |
| X3 | **Morning-after photo picks** (on-device selection, local thumbnails, cover photo tier) | R3 (Opp 7) |
| X4 | **Tour announcements** opt-in and alert → confirm card | CAP #7; D1 (Opp 7) |
| X5 | **Apple Music**: search ranking (invisible), "Make it a playlist" on setlists | CAP #10; R4 |
| X6 | **Lock Screen widgets, App Intents, Spotlight** | CAP #11 |

### Later (quarter 2+)

| # | Design work | Maps to |
|---|---|---|
| L1 | **Your Year Live** (design complete by September; ships 1 December 2027) | CAP #12; S1 (Opp 8) |
| L2 | **Festivals:** Your lineup, Your weekend, `ClashBlock`, set reminders, timetable share, sets-caught recap | CAP #14; X2 (Opp 7) |
| L3 | **Earned setlist tags** (bustout, tour debut, first time you've heard it) and "before they were big" | CAP #13, #15 |
| L4 | **Aggregate opt-in** ("Help the scene") | NORTH_STAR flywheel step 2 |

**Ordering note for the lead.** The first 60 seconds (X1) is our most important flow, but it depends on the photo scan and gazetteer, which CAPABILITIES puts in Next. Until X1 ships, new users land on the **First-night** Home (§2.2) with "Got more?" (N6) and the universal search inline. That is good enough to pass P5 and the < 10s first-show target. Design X1 during Now so it is ready the day the scanner is.

---

## 9. Open questions and bets to verify

1. **[bet]** The 38-second first minute assumes the first poster lands < 3s after the Photos grant on an iPhone 12 with a 20k-photo library. Benchmark the `PhotoScanner` before committing to the frame timings.
2. **[verify]** `UIPasteboard.hasURLs` does not trigger the paste alert on iOS 17 and 18.
3. **[verify]** Interactive notification content extensions still accept taps on the Lock Screen without unlocking when the device is locked (they may require unlock; if so, the walk-out flow is long-press + Face ID + tap, still ≤ 3 taps).
4. **[verify]** Push-to-start Live Activities without a recent foreground launch, and their budget.
5. **[verify]** `VNCalculateImageAestheticsScoresRequest` availability and speed for picking morning-after photos; fallback is even spacing through the cluster.
6. **Name check:** "Your Year Live" against Live Nation's reported "Year in Live" (COMPETITIVE §2.9). Fallback "Your Year in Shows".
7. **Rating migration:** existing 1–10 ratings display as halves out of 5 (7 → 3.5). No data changes. Confirm with the Data Structure lead that exports label it "out of 5".
