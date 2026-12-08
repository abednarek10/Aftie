# Aftie: Competitive Landscape and Review Mining

Owner: CCO team (Competitive and reviews). Status: v1, 2026-12-08.
Reads with: `docs/team/CHARTER.md`. Feeds: NORTH_STAR, CAPABILITIES, DESIGN, DATA_MODEL.

## How to read this doc (method and limits)

- **Sources.** Everything here comes from web search over App Store and Google Play listings, Trustpilot, press (TechCrunch, MBW, Paste, Hypebot and others), company help centres and academic papers. Each claim has a URL.
- **Quotes.** In this session, direct page fetches (apps.apple.com, justuseapp.com and similar) and reddit.com were blocked by the network. Quoted review text is therefore the **verbatim fragment that the search index returned** for that URL, and it is short by necessity. Before any quote is used externally, re-verify it on the live page. Reddit sentiment is **not** covered directly. That gap should be closed in the VOICE.md research.
- **Markers.** **[Inference]** marks our own reasoning. **[Vendor claim]** marks figures that a company publishes about itself. **[Unverified]** marks a claim from an aggregator or a weak source.
- **Recency.** The concert-diary category has filled with indie iOS apps in 2025 and 2026, including Gigs, Encore, Banded, Concerts Remembered, Rail, Melo, GigChase and Stubs. Expect new entrants monthly.

---

## 1. Summary table

| Product | Category | Core loop | Users love | Users hate | Business model | Data source | Aftie: steal / avoid |
|---|---|---|---|---|---|---|---|
| **setlist.fm** | Setlist wiki plus attendance log | Search artist → find date → "I was there" → stats | Canonical setlists; per-user stats (times seen per artist and venue) | No official app; the attendance list is a "flat catalogue"; spoilers | Live Nation-owned (2012); ads; API is free for non-commercial use only | Volunteer community (9.7M setlists) | Steal its stats depth. **Avoid** depending on its API (licence risk, §3.1) |
| **Concert Archives** | Concert diary plus social | Add attended show → photos and notes → profile and stats → follow friends | Reliving memories; gap-filling; imports | Crashes, duplicates, navigation | Free and ad-supported; Patreon tiers (Silver removes ads) | 12M+ concerts, user-added; setlist.fm and Songkick import | Steal imports and "bucket list". Avoid ads and clutter |
| **Gigs** (2026) | AI concert archive | Share ticket, email or screenshot → on-device AI parses it → rate → attach media | Ticket-to-entry automation | Too new to judge | Freemium, ~$2.99/mo [Unverified] | Apple Foundation Models; setlist.fm and Concert Archives import | **Closest threat to Aftie's speed thesis.** Beat it on zero-input capture plus editorial design |
| **Gigography / Stubs / Banded / Encore / Concerts Remembered / Rail / Melo / GigChase** | Indie diaries | Log → rate → stats | Simplicity, iCloud, auto photo matching | Crashes, broken photo links, ads, tiny databases | $1.99 one-off plus IAP; free; freemium | setlist.fm, Ticketmaster API, manual | A fragmented field with no winner. Speed and design can win it |
| **Songkick** | Discovery and alerts | Import library → track artists → tour alerts → buy | Early alerts; calendar | Lost tracked artists; late alerts; **data sold to Suno in 2026** | Ticket affiliate; now owned by Suno | Promoter and ticketing feeds | Avoid. A cautionary tale about trust |
| **Bandsintown** | Discovery and alerts | Follow artists → alerts → RSVP → tickets | Early tour announcements | Spam emails; phantom messages; unfollow bugs | Artist and promoter paid "Boost", Pro tier, ticket referrals; 100M fans [Vendor claim] | Artist-posted events (700K artists) | A possible upcoming-shows data source. Avoid its notification pattern |
| **JamBase** | Listings plus B2B data | Search shows near me | Jam-scene depth | App can't show past shows | B2B data licensing (REST, bulk, MCP) | 60+ ticketing and venue partners | **Candidate licensed data source** for Decision 7 |
| **Spotify concerts** | Discovery inside a streamer | Listening → Live Events feed or "Concerts Near You" playlist → ticket link | Zero-effort relevance | (Little logging; no memory) | Ticket referral (40+ partners; SeatGeek 2026) | Ticketing partners | Steal "your taste → your shows". It is not a memory product |
| **Shazam / Apple Music** | Discovery plus setlist playlists | Shazam a song → concerts; setlist → playlist | Native, free | Shallow | Apple ecosystem | **Bandsintown** data | Steal setlist → playlist. Shows Apple uses Bandsintown |
| **Ticketmaster / Live Nation** | Primary ticketing | Buy → wallet → scan | It is where the tickets are | Fees; tickets won't load; "unusual behavior" lockouts | Fees; LN app "Timeline / Year in Live" | Own inventory | The ticket is the best "going" signal. Avoid fee resentment by association |
| **AXS** | Primary ticketing | Buy → app → rotating QR | US satisfaction is OK | SMS login failures; vanished tickets; QR codes rotate every 59s | Fees | Own inventory | Ticket-email parsing must work across vendors |
| **DICE** (Fever, 2025) | Indie ticketing | Discover → all-in price → waitlist | No hidden fees; waitlist | Waitlist blocks transfers; refunds | Ticketing fees, all-in pricing | Own inventory | Steal its honesty: all-in, no dark patterns |
| **SeatGeek / Fever** | Ticketing and experiences | Buy → attend | Discovery (Fever) | Fees; vouchers instead of refunds; BBB complaints | Fees; Fever is a VC-scale discovery platform | Own inventory | Avoid. Commerce-first erodes trust |
| **Festival apps** (Coachella; Aloompa-built) | Single-event utility | Lineup → build schedule → set alerts → map | Grid view; set alerts | Schedules deleted; "one giant list"; downloads stuck | B2B (festival pays) | Festival CMS | Steal the clash grid and set alerts. Make them **portable across festivals** |
| **Clashfinder** | Fan-made festival grids | Pick acts → printable clash grid | Covers every festival | Unofficial times can be stale | Free fan site | Community-edited | Steal the format. It is the de facto UK standard |
| **Phish.net / Phantasy Tour** | Single-band superfan databases | My shows → stats → ratings → song gaps | Obsessive stats; community ratings | Niche | Non-profit (Mockingbird Foundation) | Volunteer archivists | Steal stats like "shows seen", "songs caught" and "debuts witnessed" |
| **Letterboxd** (analog) | Film diary plus social | Watch → log/rate/review → diary → lists → Year in Review | Four Favourites; review culture; lists | (Ads on free tier) | Pro $18.99/yr, Patron $48.99/yr; ads | TMDb plus user-generated content | **The gold standard.** Identity, lists, year review |
| **Untappd** (analog) | Check-in plus badges | Drink → check in → badge | Collecting | Ethically grey drinking badges | Insider $5.99/mo; B2B venue tools | User plus breweries | Steal check-in speed. Avoid quantity-maximising badges |
| **Strava** (analog) | Activity log plus social | Record → upload → kudos → Year in Sport | Kudos; identity | Year in Sport paywalled; heatmap privacy scandal | $79.99/yr | Device sensors | Steal the recap and kudos. Avoid public-by-default |
| **Spotify Wrapped** (analog) | Annual recap | Passive data → December stories → share | Shareability; surprise | 2024 "AI slop" backlash | Marketing for subscriptions | Passive listening | Steal the ritual. Avoid AI filler |
| **BeReal / Locket** (analog) | Day-of moment | Prompt or widget → photo to close friends | Intimacy; widget presence | BeReal's novelty faded | Locket: ads plus IAP | Camera | Steal the private, close-friend, widget-first moment |

---

## 2. Per-competitor sections

### 2.1 setlist.fm (and its third-party apps)

- **What it does.** setlist.fm is a community wiki of setlists. Logged-in users mark "I was there" and get attendance and statistics pages. Live Nation acquired it in March 2012, describing it as "a community of active music fans who collect and share concert set lists online" ([Live Nation PR via TNW](https://thenextweb.com/news/live-nation-acquires-wiki-site-setlist-fm-and-its-database-of-400000-set-lists)). By January 2026 it held "9.7 million setlists across 434k artists… 426k venues and 214k festivals", which its publisher calls "100% user-generated" ([Chartmetric interview with Joe Fleischer](https://hmc.chartmetric.com/setlist-fms-joe-fleischer/)).
- **Core loop.** Search artist → find the date → open the setlist → "I was there" → your `/concerts/<user>` stats page shows times seen per artist, venues and "Days at Venues" ([example stats page](https://www.setlist.fm/concerts/Setlistish)). There is also a "concerts attended by you and X" comparison ([example](https://www.setlist.fm/concerts/stateless)).
- **Users love.** It is the canonical record. Fans use the site because it is the "canonical source of setlist data", and diary apps exist on top of it ([AlternativeTo listing](https://alternativeto.net/software/setlist-fm/)).
- **Users hate.**
  - **No official app.** The forum says "currently no official setlist.fm [app] planned" ([forum](https://www.setlist.fm/forum/setlistfm/setlistfm-api/official-setlistfm-app-73d6b649)).
  - **Third-party apps degrade.** The top one, Setlist Concert for Setlist.fm, rated 4.7 from ~820 ratings, draws complaints that ads "cannot be closed" and "I love this app but now it is unusable" (Sept 2025) ([App Store reviews](https://apps.apple.com/us/app/setlist-concert-for-setlist-fm/id1164020210?see-all=reviews&platform=iphone)).
  - **Weak diary.** Its attendance list is criticised as "essentially a flat catalogue" by a competitor's blog, so this is biased ([Banded blog, via search](https://banded-web.pages.dev/blog/banded-vs-setlist-fm)).
  - **Spoilers.** One critic argues setlist.fm "has become a predictive tool" that spoils the surprise central to live music ([jermtheory / Aesthetics for Birds](https://jermtheory.substack.com/p/the-aesthetics-of-setlists)).
- **Business model.** Owned by Live Nation; ads. The API is "only free for non-commercial projects" ([api.setlist.fm](https://api.setlist.fm/)).
- **Data.** Volunteers. This is the data moat: nobody else has song-level history at this scale.
- **Steal.**
  - "Times seen" per artist and venue.
  - Shared-attendance overlap ("shows we both went to").
  - Song-level stats.
- **Avoid.**
  - A flat-list diary.
  - Ad-choked UX.
  - Pre-show setlist spoilers by default. Make them opt-in, behind a "spoilers" tap. **[Inference]**

#### 2.1.1 Critical risk for Aftie: setlist.fm API licence

The setlist.fm API terms grant a licence "for non-commercial purposes only". The terms also include conditions against "using the API in a product that competes with setlist.fm's own offerings" and against "keeping copies of the data beyond short-term caching" ([API terms](https://www.setlist.fm/help/api-terms); paraphrased by the search index; last updated 2019).

Aftie's Stage 1 `events` Edge Function and `ingest_setlistfm` cache setlist.fm data into a shared catalogue. **[Inference]** That is likely outside the free licence on three counts: Aftie is commercial, it competes on attendance logging, and its storage is persistent.

**Action:** the Lead and Capability lead should contact setlist.fm for a commercial licence, or plan a JamBase-style licensed source (§2.6), before launch. This needs a founder decision.

### 2.2 Concert Archives

- **What it does.** A diary and social network founded in 2013 by Justin Thiele ([about](https://www.concertarchives.org/about)). Its listing describes it as "the place to track every concert you've seen and plan the next ones", with a database of "more than 12 million concerts" [Vendor claim]. You can add photos, videos and notes, keep favourites and keep a "future bucket list" ([App Store](https://apps.apple.com/us/app/id1531993239)).
- **Core loop.** Search or add a past concert → attach media → see your profile and stats → follow friends.
- **Imports.** It imports from Songkick and spreadsheets. setlist.fm import shipped later, as "one of the most requested" features; it had to merge setlist.fm's per-band pages into multi-act shows ([Backstage Pass post](https://www.concertarchives.org/backstagepass/?p=2060)).
- **Users love.** It "brings back memories". One user said "it brings me back to the exact date" ([Google Play](https://play.google.com/store/apps/details?id=org.concertarchives&hl=en_US)). Another said it fills memory gaps for shows whose dates they forgot ([JustUseApp aggregate](https://justuseapp.com/en/app/1531993239/concert-archives/reviews)). Store ratings run 4.7 to 4.9.
- **Users hate.**
  - It "regularly freezes and crashes when you try to view artist's concerts" ([Google Play](https://play.google.com/store/apps/details?id=org.concertarchives&hl=en_US)).
  - It crashed "after two days of entering shows" ([JustUseApp](https://justuseapp.com/en/app/1531993239/concert-archives/reviews)).
  - Duplicate entries ([chrome-stats](https://chrome-stats.com/d/org.concertarchives)) [Unverified].
  - "Not the best UI, hard to navigate back to 'my concerts'" ([AlternativeTo](https://alternativeto.net/software/concert-archives/)).
  - Import is "only available on the website, not the mobile apps" ([support forum](https://support.concertarchives.org/forums/232754-general/suggestions/17700346-import-events-from-songkick)).
- **Business model.** Free and ad-supported. Patreon "VIP Lounge": Bronze gets early features, Silver is ad-free, Gold includes a shirt ([backstagepass](https://backstagepass.concertarchives.org)).
- **Steal.**
  - Imports from everything (setlist.fm, Songkick, CSV).
  - Merging multi-act bills into one show.
  - A "bucket list".
- **Avoid.**
  - Data entry measured in "days".
  - Ads.
  - Web-only power features.
  - Duplicate catalogue rows. Our shared catalogue needs dedupe. **[Inference]**

### 2.3 The new indie diary wave (2025–2026): Gigs, Gigography, Stubs, Banded, Encore, HearHear, Concerts Remembered, Rail, Melo, GigChase, Afterlight

- **Gigs** (launched April 2026) is the most strategically important of these.
  - It helps fans "turn years of concerts, tickets, and photo and video memories into a personal archive using Apple's on-device AI".
  - Users add a "ticket, email, screenshot, or website link" and it extracts dates, venues and lineups.
  - It imports from setlist.fm and Concert Archives, and prompts a rating after the show ([TechCrunch](https://techcrunch.com/2026/04/17/gigs-turns-your-concert-history-into-a-personal-live-music-archive/)).
  - Free, with ~$2.99/mo for export and unlimited media ([Mezha](https://mezha.net/eng/bukvy/gigs_launches_this/)) [Unverified].
  - **[Inference]** This validates Aftie's "hide complexity in ingestion" thesis, and it means "AI parses your ticket" is now table stakes, not a moat.
- **Gigography.** $1.99 plus a $3.99 stats IAP; iCloud sync; CSV export. It "automatically associates photos taken near an event's location and date" ([mwm.ai](https://mwm.ai/apps/gigography/1380040536); [App Store](https://apps.apple.com/us/app/gigography/id1380040536)). Complaints:
  - Photos unlink once they are removed from Photos.
  - One user wished "photos would be stored within the app".
  - Crashes "instantly" on one device.
  - **[Inference]** Lesson: referencing PHAssets is private but fragile. Aftie needs a clear model for what happens when a user deletes a photo.
- **Stubs: Concert Tracker.** "Scan a paper stub or a screenshot and Stubs reads the artist, venue, and date"; it "tracks festivals day by day, stamps a world map, and remembers who you went with" ([listing via chrome-stats](https://chrome-stats.com/d/id6758583124)).
- **Encore / HearHear** (Adam Offitzer). Pitched as "letterboxd/goodreads/beli for concerts"; invite-only at launch ([Substack note](https://substack.com/@aoffitzer/note/c-294984856); [Paste](https://www.pastemagazine.com/music/encore/could-concert-based-social-media-be-the-next-big-thing-in-live-music); [HearHear launch](https://hearhear.substack.com/p/the-hearhear-app-is-officially-here)). Paste describes a "diary" that links to scene reports and albums, in "the spirit of peer review". This is the closest attempt at the Letterboxd social and editorial layer.
- **Others.**
  - GigChase says you can "log the show in 15 seconds".
  - Encore: Concert Diary has a yearly "Wrapped".
  - Melo offers Attended, Going and Wishlist states.
  - Rail logs via "I Was There" over setlist.fm history.
  - ConcertCritic uses Ticketmaster search plus "GPS-verified check-ins".
  - Sources: [Melo](https://apps.apple.com/app/id6763952800), [Rail](https://apps.apple.com/app/id6772891700), [ConcertCritic](https://apps.apple.com/us/app/concertcritic/id6740501524), [Encore Diary](https://apps.apple.com/app/id6748657647).
- **Market read.** A third-party guide concludes that no app matches Letterboxd: "neither has the lists or reviewing culture that make Letterboxd what it is" ([Afterglow](https://www.weareafterglow.app/letterboxd-for-concerts.html)).
- **[Inference]** The category is crowded with lookalikes that compete on features. None has distribution, editorial voice, a data moat or a premium-object design. **Speed plus taste plus trust is the opening.**

### 2.4 Songkick

- **What it does.** Imports your library and sends alerts when tracked artists tour nearby ([App Store](https://apps.apple.com/us/app/songkick-concerts/id438690886?ls=1)). In 2009 it had an "I was there" past-show feature ([TechCrunch 2009](https://techcrunch.com/2009/06/08/songkick-aims-to-make-a-database-of-every-concert-ever-—-and-its-well-on-its-way/)). The current app is forward-looking, with "Your plans".
- **Users love.**
  - Early alerts.
  - A calendar that is "real simple for people who attend many shows" ([Android Central](https://www.androidcentral.com/songkick-android-app-review)).
- **Users hate.**
  - Losing all tracked artists and cities after a reset ([unitQ](https://www.unitQ.com/unitq-scorecards/songkickconcerts/)).
  - Presale has often started by the time the alert arrives.
- **Ownership shock.** Suno acquired Songkick from WMG in November 2025 ([MBW](https://www.musicbusinessworldwide.com/suno-is-now-the-controller-of-songkick-user-data-and-is-hiring-a-gm-to-wire-it-into-its-ai-music-platform/)). From 30 April 2026 Suno became "controller" of account details, artist preferences, location and alert settings. It is hiring to connect "Songkick's live music data with Suno's creation ecosystem".
  - Songkick's FAQ concedes that "some fans may prefer not to continue" ([FAQ](https://support.songkick.com/hc/en-us/articles/36545448038301-Songkick-and-Suno-Frequently-Asked-Questions)).
  - Paste called it theft of user data ([Paste](https://www.pastemagazine.com/music/songkick/suno-acquires-songkick-data)). Hypebot: "Pirate Suno now controls your Songkick data" ([Hypebot](https://www.hypebot.com/pirate-suno-now-controls-your-songkick-data/)).
  - Suno later disclosed a breach affecting ~55M accounts ([MBW](https://www.musicbusinessworldwide.com/suno-admits-data-breach-that-reportedly-leaked-55.3-million-users-data)).
  - There is also a separate class action alleging tracking despite cookie rejection ([Courthouse News](https://courthousenews.com/articles/songkick-com-users-claim-tracking-despite-cookie-rejection)).
- **Aftie lesson.** "Your concert life is not training data." This is a marketing wedge and a promise to architect for. Make it a public pledge, for example "we will never sell or transfer your history; export and delete anytime". **[Inference]**

### 2.5 Bandsintown

- **What it does.** Follow artists, get alerts, RSVP and click out to buy. It reports 100M registered fans and 700K artists [Vendor claim] ([MBW](https://www.musicbusinessworldwide.com/live-music-discovery-platform-bandsintown-reaches-100m-registered-users)). Since August 2025 it is YouTube's exclusive concert-listings partner ([Hypebot](https://www.hypebot.com/bandsintown-is-now-you-tubes-exclusive-concert-source.md)). Apple's Shazam, Music and Maps concert features also use Bandsintown ([Bandsintown blog](https://venues.bandsintown.com/support/blog/apple-music-apple-maps-and-shazam-expand-concert-discovery-leveraging-bandsintown)).
- **Users love.** Early tour announcements.
- **Users hate.**
  - Emails about "artists they never followed"; unsubscribing doesn't stop them.
  - Weekly "a band sent you a message" alerts with nothing in the app.
  - The app "stopped sending concert alerts and repeatedly unfollowed artists".
  - An alert arriving two hours after tickets sold out.
  - All from [Trustpilot](https://www.trustpilot.com/review/bandsintown.com?page=3), where the TrustScore is 2/5.
  - Location used "even when closed" ([App Store](https://apps.apple.com/us/app/id471394851?l=en-us)).
- **Business model.** Artists and promoters pay for "Boost" ("promoted placement across our homepage, app, website, and emails") ([help](https://help.artists.bandsintown.com/en/articles/13533897-how-to-use-boost)). There is also a Pro tier for venues, plus ticket affiliate revenue ([TechCrunch](https://techcrunch.com/?p=100045)).
- **Steal.** Artist-sourced event data, either as a candidate upcoming-events source or by licence.
- **Avoid.**
  - Paid promotion disguised as notifications.
  - Background location.
  - "Phantom message" engagement bait.

### 2.6 JamBase

- **What it does.** A consumer listings app plus a B2B data business: "a B2B dataset licensed to ship inside your product, on your brand". It claims 2.8M+ shows, 91K venues and 20K festivals, sourced via 60+ ticketing and venue partnerships ("not scraping"). Delivery is via REST, bulk feeds, webhooks or MCP. The public tier allows 5,000 calls a day ([data.jambase.com](https://data.jambase.com/compare/bandsintown)).
- **Proof point.** It powers Momento Music's "track every concert they have ever attended" ([JamBase](https://www.jambase.com/article/jambase-momento-music-data-partnership)).
- **Users hate.** The app "cannot show past shows" though the website can ([App Store review](https://apps.apple.com/us/app/jambase/id291878172)).
- **Aftie.** The leading candidate for Decision 7 (upcoming-events source). It also gives historical depth with a commercial licence that setlist.fm's API lacks. **[Inference]** The Capability lead should price it.

### 2.7 Spotify concert features

- **Live Events feed** (2022). Listings come from ticketing partners, originally "AXS, Dice, Eventbrite, See Tickets, Ticketmaster" ([Adweek](https://www.adweek.com/social-marketing/spotify-debuts-live-events-feed/); [TechCrunch](https://techcrunch.com/2022/06/23/spotify-revamps-in-app-concert-discovery-with-new-live-events-feed)).
- **"Concerts Near You"** (March 2025). A weekly playlist of 30 songs by local touring artists, with ticket links; 3M+ users ([Spotify newsroom](https://newsroom.spotify.com/tag/concerts-near-you/)).
- **Ticketing.** SeatGeek ticket links from February 2026. Spotify claims $1B+ in ticket sales for artists ([MBW](https://www.musicbusinessworldwide.com/spotify-says-its-helped-artists-generate-more-than-1bn-in-ticket-sales-to-date-now-its-integrating-with-seatgeek-to-drive-even-more/)).
- **Spotify has no memory of shows attended.** Wrapped never mentions your concerts. **[Inference]** This is a clear gap Aftie can own: "your year in live", not "your year in streams".
- **Steal.**
  - Taste-driven relevance without any setup.
  - The "pre-game" playlist built from what you're about to see.
- **Avoid.** Being a ticket-link funnel.

### 2.8 Shazam and Apple Music concerts

- **Shazam Concerts** (October 2023) suggests nearby shows from your Shazam history, using Bandsintown data ([9to5Mac](https://9to5mac.com/2023/10/25/apple-shazam-concerts/); [Apple support](https://support.apple.com/guide/shazam/dev08d87910a/web)).
- **Apple Music.** Curated Set Lists arrived in May 2023 ([Apple Newsroom](https://apple.com/newsroom/2023/05/apple-launches-new-concert-discovery-features-on-apple-maps-and-apple-music)). Since October 2024 artists can publish setlists as playlists ([9to5Mac](https://9to5mac.com/2024/10/17/apple-music-now-lets-artists-publish-their-concert-set-lists-as-playlists/)).
- **Steal.**
  - "Setlist → playlist" in one tap, via MusicKit, both before and after the show.
  - Shazam-during-the-show as a signal. **[Inference]** A song Shazamed at a venue during a show is a near-perfect "I was here" signal, but that history is not available to third parties.

### 2.9 Ticketmaster and the Live Nation app

- **What.** The dominant primary ticketer. The Live Nation app reportedly has a "Timeline… digital diary of all the concerts they have attended… shareable video summaries" and "Year in Live" recap videos. The same reviewer noted manual entry could be tedious ([ScreensDesign teardown](https://screensdesign.com/showcase/live-nation-for-concert-fans)) [Unverified; no official source found].
- **Collectibles.** UK checkout offers mailed "souvenir tickets" ([TM UK help](https://help.ticketmaster.co.uk/hc/en-us/articles/4420104387857-Souvenir-Tickets)). There are also NFT-style digital collectibles.
- **Users hate.**
  - "tickets weren't showing when they logged into the app before the event".
  - The app "wouldn't load the barcode/qr code".
  - "sign in page just will not load over half the time".
  - Flagged for "unusual behavior".
  - Sources: [Unstar analysis](https://unstar.app/blog/ticketmaster-app-not-working-cant-access-tickets-2026); [Choice AU](https://choice.com.au/shopping/everyday-shopping/tickets/articles/ticketmaster-app-issues).
  - Fees: a $50 ticket with ~$31 in fees ([Trustpilot](https://www.trustpilot.com/review/ticketmaster.com?page=1)).
- **Aftie lesson.**
  - Ticket confirmations, in email and Apple Wallet passes, are the **highest-signal, lowest-effort GOING trigger**.
  - Never make Aftie the place where you *need* your ticket on the door. That is someone else's failure mode.
  - **[Inference]** If Live Nation ships a good Timeline it has distribution, but fans resent the brand. Aftie's neutrality across ticketers is a feature.

### 2.10 AXS

- **Users hate.**
  - SMS codes that "never arrive".
  - "No matter what I do the system thinks I'm a bot".
  - Tickets that "were missing from my app".
  - QR codes that "renew every 59 seconds!", so a screenshot won't work offline.
  - Sources: [Trustpilot AXS UK](https://uk.trustpilot.com/review/axs.co.uk?page=2). UK TrustScore is 1.2, while AXS USA scores 4.4 ([Trustpilot US](https://ie.trustpilot.com/review/www.axs.com)).
- **Aftie lesson.** The same as Ticketmaster: ticket parsing must cover AXS, DICE, SeatGeek, Eventbrite, See Tickets and venue box offices. **[Inference]**

### 2.11 DICE (acquired by Fever in June 2025)

- **What.** Indie and club ticketing with all-in prices and a face-value waitlist. Fever acquired DICE alongside a $100M raise. DICE continues "as an independent app" ([Fever newsroom](https://newsroom.feverup.com/en-US/250537-fever-and-dice-join-forces-to-build-a-live-entertainment-tech-powerhouse/); [MBW](https://www.musicbusinessworldwide.com/dice-acquired-by-live-events-discovery-platform-fever/)).
- **Users love.**
  - "no hidden booking fees"; booking "taking seconds" ([Trustpilot](https://ca.trustpilot.com/review/dice.fm)).
  - The waitlist is "a holy grail" ([App Store](https://apps.apple.com/gb/app/dice-live-shows/id898358948?uo=2)).
- **Users hate.**
  - The waitlist is "hit or miss" ([Grand Screen](https://grand-screen.com/apps/dice-live-shows/)).
  - It "says 'error' after I choose my ticket… the event is sold out" ([Google Play](https://play.google.com/store/apps/details?id=fm.dice)).
  - Refunds: "waiting for weeks… they refused to refund me".
- **Steal.**
  - DICE's *brand honesty*: no hidden anything. It is the closest consumer-trust analog among ticketers.
  - Its dark, editorial, music-first aesthetic as a peer reference. **[Inference]**

### 2.12 SeatGeek and Fever

- **SeatGeek.** Fees are the "#1 source of user frustration" ([guide](https://eathealthy365.com/what-real-users-say-about-seatgeek/)) [Unverified]. Reviewers call fees "unreasonable" ([ConsumerAffairs](https://www.consumeraffairs.com/entertainment/seatgeek.html?page=2)).
- **Fever.** A no-refund policy and vouchers instead of refunds ([reviews.co.uk](https://www.reviews.co.uk/company-reviews/store/fever-com/EJ)). It has "1,055 total complaints in the last 3 years" and is not BBB accredited ([BBB](https://prod.bbb.org/us/ny/new-york/profile/event-ticket-sales/fever-0121-176777/complaints?page=80)).
- **Lesson.** Commerce-first apps accumulate resentment. If Aftie monetises through commerce, keep it out of the memory surfaces. **[Inference]**

### 2.13 Festival apps (Coachella and Aloompa-built)

- **Aloompa** says it built "the first ever mobile app for a music festival in 2009". Its apps let fans "build their own personal schedule" with linked map pins and push messages for "lineup and stage changes to inclement weather" ([Aloompa](https://aloompa.com/music)). It is white-label B2B: each festival is its own app.
- **Coachella Official.**
  - Praise: the grid view, set-start alerts and a "live section" on the home screen.
  - Complaints: the app "glitched and deleted their whole Saturday-night schedule", and "Create Your Own Schedule" was broken ([JustUseApp](https://justuseapp.com/en/app/632833729/coachella-official/reviews)).
- **Bonnaroo.**
  - The schedule is "one giant list, so you are unable to see what is playing at the same time".
  - The personal schedule "would not save bands".
  - "it's been 6hrs and it still says downloading" ([JustUseApp](https://justuseapp.com/en/app/1187358763/bonnaroo-music-arts-festival/reviews)).
  - In 2025 the push alert was the channel for the mid-festival cancellation ([Stereogum](https://stereogum.com/2311754/bonnaroo-2025-canceled/news)).
- **Third parties fill the gaps.** Festival Dust, SetLine and Festiverse add friend schedules and offline mode ([SetLine](https://apps.apple.com/us/app/setline/id6758883667)).
- **The gap.** **[Inference]** Festival apps are single-use and die after the weekend. Your schedule, the sets you actually saw and the clashes you chose are **thrown away**. Nobody turns a festival into a durable archive entry, for example "Glastonbury 2025: 14 sets, 3 stages, 38 km walked". Aftie should treat a festival as a parent SHOW with child sets.

### 2.14 Clashfinder

- A fan-built, community-edited timetable and clash grid for nearly every major festival. Glastonbury's fansite promotes it ([glastonburyfestivals.co.uk](https://glastonburyfestivals.co.uk/download-the-clashfinder-pdf/)). Time Out points readers to it for the full lineup ([Time Out 2024](https://www.timeout.com/uk/news/the-full-glastonbury-2024-line-up-and-stage-times-you-need-to-know-062724)).
- It is "a printable timetable for an event where there are several venues" ([clashfinder.com](https://clashfinder.com/show/instructions.html)). There is an accuracy caveat: unofficial times can be stale ([eFestivals forum](https://www.efestivals.co.uk/forums/topic/176461-is-there-a-clashfinder-with-the-official-times/)).
- **Steal.**
  - The clash grid with tap-to-pick.
  - Shareable "my picks" output.
  - **[Inference]** Partner with or license Clashfinder rather than rebuild festival timetables.

### 2.15 Phish.net and Phantasy Tour (single-band superfan archives)

- **Phish.net.** A non-profit under the all-volunteer Mockingbird Foundation since 2005 ([Wikipedia](https://en.wikipedia.org/wiki/Mockingbird_Foundation)). Each user page lists attended shows with community ratings and totals, for example "@mdphunk's Shows 189 show(s) (1 show does not count towards stats)" ([phish.net](https://phish.net/user/mdphunk/shows)). Side projects are tracked separately.
- **Phantasy Tour.** A fan forum used to "track your shows, run your stats, predict what they'll play" [Unverified; source quality poor].
- **Why it matters.** Jam fans, Deadheads, Swifties and Phish fans are the extreme concert-head archetype. They want:
  - Song-level stats ("I've caught 212 unique songs").
  - "Bustouts" and "debuts witnessed".
  - Gap charts.
  - Community show ratings.
  - Historical lineage: David Steinberg's "Phish Stats" profiled in 2003 ([jambands.com](https://jambands.com/fan-sites/2003/12/29/zzyzx-s-phish-stats/)).
- **Steal.** Song-level "collection" stats as the deep layer under a simple surface. **[Inference]**

### 2.16 "Concert memories" from Live Nation and other incumbents

- See §2.9. No official confirmation was found of a Live Nation "concert memories" feature beyond the third-party teardown of "Timeline / Year in Live".
- Ticketmaster's answer to memory is souvenirs (paper) and collectibles (NFTs), not a diary.
- **[Inference]** Incumbents treat the past show as a merchandising opportunity, not as identity. That is the gap.

### 2.17 Ticket-stub and diary apps on the App Store

- TicketShelf, TicketBoard, Stage Stubs, NEXFES, GigLog, Rock Logster and Concert Craze all exist ([search listing](https://apps.apple.com/us/app/ticketboard/id6443687485)).
- An open-source SwiftUI "Stubs" uses SwiftData, MapKit and TheAudioDB, which is close to Aftie's stack ([GitHub](https://github.com/bodhichristian/Stubs)).
- **Pattern.** The "ticket stub" is the emotional object people want back now that tickets are QR codes.
- **[Inference]** Aftie's RECAP should produce a beautiful, generated **digital stub**: artist, venue, date, seat, rating. This is the premium object and the share card.

### 2.18 Letterboxd (analog: gold standard)

- **Scale.**
  - 30M+ members by July 2026, with ~10M added between January 2025 and January 2026.
  - In 2025 members logged 898.5M films (+28%), wrote 143.6M reviews (+49%) and created 12.9M lists (+88%) ([Wikipedia](https://en.wikipedia.org/wiki/Letterboxd)).
  - Tiny bought 60% for $50–60M in 2023. Netflix, Sony and Paramount reportedly circled it in 2026 ([Hypebeast](https://hypebeast.com/2026/7/letterboxd-draws-netflix-sony-and-paramount-buyout-talks); [TheWrap](https://www.thewrap.com/industry-news/deals-ma/why-buy-letterboxd-netflix-sony/)).
- **Core loop.** Watch → log (date, rating, like, review, tags) → diary → lists → Year in Review.
- **Why users love it.**
  - "every user gets to proudly display their top four films" ([ScreenHub](https://www.screenhub.com.au/news/features/the-letterboxd-phenomenon-why-film-lovers-love-this-app-2659530/)).
  - "movie taste is part of our personal identity" ([Substack essay](https://amywild.substack.com/p/why-letterboxd-is-the-only-social)).
  - Four Favourites is asked of celebrities on red carpets, which acts as marketing.
  - "funny one-liner reviews"; "seeing what my friends are up to".
- **Pricing.** Pro $18.99/yr (no ads, stats); Patron $48.99/yr (extra stats, backdrops). Year in Review is Pro-only and needs at least 10 diary entries ([letterboxd.com/about/pro](https://letterboxd.com/about/pro/); [About](https://letterboxd.com/about/)).
- **Monetisation critique.** "undermonetized"; it relies on display and programmatic ads ([TheWrap](https://www.thewrap.com/industry-news/deals-ma/why-buy-letterboxd-netflix-sony/)).
- **Steal.**
  - Four Favourites becomes "Four Shows That Made Me".
  - The diary as a calendar.
  - Lists.
  - Year in Review as a paid perk.
  - Celebrity "four favourites" content: ask artists for their four favourite gigs they attended.
- **Avoid.** Ads in the free tier.

### 2.19 Untappd (analog)

- **What.** Beer check-in plus badges. Insider costs $5.99/mo or $54.99/yr ([help](https://help.untappd.com/hc/en-us/articles/4409476745492-What-are-my-pricing-options-to-become-an-Untappd-Insider)). B2B venue tools, with some badges tied to paid venue promotions ([Wikipedia](https://wikipedia.com/wiki/Untappd)).
- **Critique.** A 2026 longitudinal study calls badges that reward "high-frequency or high-quantity alcohol consumption" "an ethically grey area" ([arXiv 2601.04841](https://arxiv.org/abs/2601.04841v1)). A Brews News column argues badges pull people away from enjoying the beer ([Brews News](https://brewsnews.com.au/the-anti-social-social-beer-app)).
- **Steal.**
  - Check-in at the moment, in a few seconds.
  - The venue as a first-class object.
- **Avoid.** Quantity badges such as "10 shows in a month!" that push spending and FOMO. For concert heads, reward *depth and meaning* instead, for example "first time seeing them", "10th time seeing them" or "saw them in 3 countries". **[Inference]**

### 2.20 Strava (analog)

- **What.** An activity log plus social. $79.99/yr in the US ([pricing](https://strava.com/pricing)). Users gave "14 billion kudos" in 2025 ([Year in Sport report](https://www.endurancesportswire.com/strava-releases-12th-annual-year-in-sport-trend-report-revealing-that-doomscrolling-is-out-movement-is-in/)).
- **Recap.** Year in Sport requires "an active subscription", which drew the headline "Strava puts popular 'Year in Sport' recap behind an $80 paywall" ([Strava support](https://support.strava.com/hc/en-us/articles/22067973274509-Your-Year-in-Sport); [Ars via Harvard feed](https://tagteam.harvard.edu/hub_feeds/3415/feed_items/17132945/about)).
- **Privacy scandal.** In 2018 the public heatmap revealed military bases. Privacy zones were "not on by default", and users contributed to the heatmap by default and had to opt out ([TechCrunch](https://techcrunch.com/2018/01/29/us-military-reviewing-tech-use-after-strava-privacy-snafu); [Engadget](https://www.engadget.com/2018-02-02-strava-s-fitness-heatmaps-are-a-potential-catastrophe.html)).
- **Steal.**
  - Kudos as low-effort, positive-only social.
  - Lifetime totals.
  - The recap ritual.
- **Avoid.**
  - Public-by-default.
  - Aggregate maps that leak location patterns. A concert history reveals where you live and when you're away from home.
  - Paywalling the one viral moment. Keep the recap free and shareable; put the deep stats in the paid tier. **[Inference]**

### 2.21 Spotify Wrapped (analog)

- **2025.** 200M+ engaged users and 500M+ shares in 24 hours, +19% year on year. In 2024 it took ~62 hours to reach 200M ([TechCrunch](https://techcrunch.com/2025/12/04/spotify-says-wrapped-2025-is-its-biggest-yet-with-200m-users-in-its-first-day); [MBW](https://www.musicbusinessworldwide.com/spotify-wrapped-campaign-hit-200m-engaged-users-in-24-hours-a-19-yoy-increase)). Q4 totals were 300M users and 630M shares. New features included "listening age" and multiplayer.
- **2024 backlash.**
  - An AI podcast and missing genres drew "one of the most boring" and "spiritually evil" ([Creative Bloq](https://creativebloq.com/design/spotify-wrapped-enters-its-flop-era); [Forbes AU](https://www.forbes.com.au/news/world-news/spotify-wrapped-is-here-for-2024-and-users-are-furious/)).
  - Users suspected the numbers were AI-fabricated ([Fast Company](https://www.fastcompany.com/91241436/internet-furious-2024-spotify-wrapped-ai-boring)).
- **Steal.**
  - A fixed annual date.
  - Story format.
  - One surprising, identity-defining stat per card, like "listening age".
  - Share cards sized for Instagram Stories.
- **Avoid.**
  - AI filler.
  - Dropping the stats people expect.
  - Anything that feels unearned or inaccurate.
- **[Inference]** For Aftie, the recap stats must be *true and verifiable*. A concert head will notice a wrong count.

### 2.22 BeReal and Locket (analogs for day-of moments)

- **BeReal.** Peaked at 73.5M MAU in August 2022, then declined as the "novelty had worn off" ([BeReal stats](https://www.charleagency.com/articles/bereal-statistics/); [Platformer](https://platformer.news/how-bereal-missed-its-moment)). The once-a-day mechanic may have reduced its "leverage… to return daily".
- **Locket.** 80M+ downloads and 9M+ DAU in 2025, "10 billion photos" shared. Rollcall drove "over a million shares" in its first week ([TechCrunch Aug 2025](https://techcrunch.com/2025/08/06/photo-sharing-app-locket-is-banking-on-a-new-celebrity-focused-feature-to-fuel-its-growth); [TechCrunch Nov 2025](https://techcrunch.com/2025/11/03/lockets-social-app-is-picking-up-steam-with-gen-alpha)).
- **Steal.**
  - Widget-first presence on the home screen.
  - Close-friends sharing, not a public feed.
  - A *weekly* rollup ritual (Rollcall) rather than a daily one.
- **Avoid.** Global, synchronized "post now" pressure. The concert equivalent ("BeReal during the encore") would pull people out of the moment. DAY-OF should capture *after* the moment, or ambiently. **[Inference]**

---

## 3. Synthesis

### 3.1 The gap: what no product does well for concert heads today

1. **Nobody owns the full lifecycle.**
   - Discovery apps (Songkick, Bandsintown, Spotify, Shazam) stop at the ticket link.
   - Ticketers (Ticketmaster, AXS, DICE) stop at the door scan.
   - Festival apps die after the weekend.
   - Diaries (setlist.fm, Concert Archives, Gigs) start after the show and depend on manual entry.
   - No one carries one SHOW object from GOING → COUNTDOWN → DAY-OF → RECAP → ARCHIVE.
2. **Logging is still admin.**
   - The best-in-class flows still need search, scroll and tap per show.
   - Backfilling a 15-year history is measured in days (Concert Archives' "after two days of entering shows").
   - Only Gigs (2026) parses tickets with AI, and it is reactive: you must bring it the ticket.
3. **The archive isn't identity.**
   - setlist.fm offers a "flat catalogue".
   - Diaries offer a list plus a few stats.
   - None has a Letterboxd-grade profile (Four Favourites, lists, reviews culture) or an editorial, premium-object design.
   - Afterglow's verdict: none has "the lists or reviewing culture".
4. **Festivals are second-class.** No one turns a festival weekend (many sets, clashes chosen, sets actually seen) into a single beautiful archive entry.
5. **There is no live-music "Wrapped".** Spotify's 500M shares a day prove the appetite. Concerts are *more* identity-laden than streams, yet no one ships a credible "Year in Live". Live Nation's is unverified, and the indie versions have no reach.
6. **Trust is collapsing elsewhere.**
   - Songkick's data went to an AI music company with a 55M-account breach.
   - Bandsintown spams.
   - Ticketers lock users out.
   - Strava's defaults leaked bases.
   - **No one markets "private by architecture" in this category.** [Inference]
7. **Song-level depth exists only in fandom silos.** Phish.net-style stats ("songs caught", "debuts") exist only per band. Nobody generalises them across all of your shows.

**Aftie's position:** a single, beautiful, private SHOW object that fills itself in, plus identity and a recap layer, plus an editorial voice. [Inference]

### 3.2 Patterns that make logging feel like identity, not admin (Letterboxd, Strava, Wrapped)

1. **A curated self.** Letterboxd's Four Favourites is a compressed identity statement that people debate and change ("change mine all the time!"). Aftie: **"Four Shows"** on the profile.
2. **The diary as a calendar, not a form.** Letterboxd's diary shows *when*, which makes a life timeline. Aftie: the ARCHIVE is a year-by-year wall of stubs.
3. **Ratings plus a one-line take, never essays.** Letterboxd's culture is "funny one-liner reviews". Aftie: rating plus a caption only.
4. **Lifetime counters that mean something.** Strava totals; setlist.fm "times seen"; Phish.net show counts. Aftie: "47th show of 2026", "6th time seeing Wilco", "first show at the Fillmore".
5. **Positive-only social.** Strava kudos: no comments needed and no dislikes. Aftie: a single "I was there too" or "wish I'd been there" reaction among close friends.
6. **An annual ritual with a fixed date.** Wrapped and Year in Sport arrive in early December. Aftie: "Year in Live" on the same calendar beat, with *verifiable* stats (§2.21 lesson).
7. **Shareable artefacts, not shareable feeds.** Wrapped's 500M shares were images sent to *other* platforms. Aftie: generated stubs and recap cards that you export. Nothing is posted publicly by default.
8. **Celebrity mirroring.** Letterboxd's red-carpet Four Favourites. Aftie editorial: artists' four favourite gigs they *attended*.
9. **Effort is invisible.** Wrapped requires zero input. The more data Aftie gathers without asking, the more the profile feels like a mirror rather than homework.

### 3.3 Speed benchmarks

None of these flows has been published, so the tap and second counts below are **[Inference]**. Each is a walkthrough of the documented flow and should be verified with a stopwatch in the Design phase.

| Product | Flow to log one past show | Taps (approx.) | Typing | Time (est.) |
|---|---|---|---|---|
| setlist.fm (web) | Search artist → artist page → scroll or paginate to the date → open setlist → "I was there" | 5–8 | Artist name | 30–60s (minutes for an old show) |
| Concert Archives | + Add → search → pick or create → confirm (multi-act merge) | 5–7 | Artist or venue | 30–60s; backlogs take "days" |
| Rail / setlist apps | Search artist → browse history → "I Was There" | 4–6 | Artist | 20–40s |
| GigChase | Search-based entry | ~4–5 | Yes | **"15 seconds"** [Vendor claim] |
| Gigs (2026) | Share ticket, screenshot or email → AI parses it → confirm | 3–5 (includes leaving the app to find the ticket) | None | ~10–20s |
| Letterboxd (analog) | Search film → film page → log → star → save | 4–5 | Title | ~10–15s |
| Untappd (analog) | Search beer → check in → (rate) → post | 3–5 | Beer name | ~10–15s |
| Aftie Stage 1 | Search or 4-field manual entry | n/a | Yes | Charter target: under 10s |

**Benchmark to beat:**

- The **best-in-class competitor is about 10–15 seconds and 4–5 taps**. That is GigChase's claim and Gigs' AI parse.
- An order of magnitude better means **≈1–1.5 seconds, 0–1 tap, zero typing** for the common case.
- **[Inference]** That is only possible if Aftie **proposes** the show before the user asks:
  - **GOING.** A ticket confirmation (Mail share sheet or forwarding address), an Apple Wallet pass, or a calendar event creates a pre-filled card: "Add Wilco · Fri 14 Mar · The Anthem?" The user makes one tap.
  - **ARCHIVE backfill.** Photo-library metadata (date plus GPS clusters at known venues, processed on-device) and setlist.fm or Concert Archives import produce "We found 112 shows. Keep all?" That is one tap for a hundred shows, or ~0.01 taps per show.
  - **DAY-OF and RECAP.** A Live Activity or lock-screen prompt after the show ends ("How was it?") lets the user rate with one tap of a star.
  - **Manual fallback.** Type-ahead on artist plus date, with the venue inferred, in 3 taps and under 5 seconds.
- **Metric:** median seconds from intent to saved show. Target: under 2s with a proposal, under 5s manual. The charter's "under 10s" is the floor, not the goal.

### 3.4 Retention and engagement mechanics

**Mechanics that work and fit a privacy-first brand:**

| Mechanic | Evidence | Aftie version |
|---|---|---|
| Countdown utility | Festival apps' set alerts are praised | COUNTDOWN widget and Live Activity: doors time, set times, weather, setlist-spoiler toggle |
| Annual recap ritual | Wrapped: 200M users in 24h | "Year in Live", free, early December |
| Lifetime milestones | Strava totals; setlist.fm "times seen" | "100th show", "10th time seeing X". Meaningful, never quantity-pushing |
| Positive-only reactions | 14B Strava kudos | Close-friends "I was there too" |
| Shared-attendance discovery | setlist.fm "shows attended by you and X" | "You and Sam were both at…" (opt-in, mutual) |
| Pre-show playlist | Spotify Concerts Near You; Apple setlists | One-tap "prep playlist" from recent setlists |
| Widget presence | Locket: 9M DAU, widget-first | Countdown or "on this day" widget |
| "On this day" memories | Concert Archives: "brings me back to the exact date" | Anniversary resurfacing: local only, quiet, no badge count |
| Imports that respect history | Concert Archives' most requested feature | Day-one import from setlist.fm, Concert Archives, Songkick and CSV |

**Mechanics that feel manipulative and would betray the brand (do not ship):**

| Anti-pattern | Who does it | Why not |
|---|---|---|
| Notifications for artists you never followed; "a band sent you a message" | Bandsintown | Spam erodes trust; users report them as spam |
| Paid promotion disguised as alerts | Bandsintown Boost | Mixes ads into the memory surface |
| Background location "even when closed" | Bandsintown | Fails the privacy test; drains battery |
| Public-by-default activity and aggregate heatmaps | Strava 2018 | A concert history reveals home and absence patterns |
| Quantity badges ("10 shows this month") | Untappd | "Ethically grey"; pushes spend and FOMO |
| Daily streaks or "post now" synchronized prompts | BeReal | Pulls people out of the show; novelty decays |
| Paywalling the viral recap | Strava Year in Sport | Kills the free distribution loop |
| AI-generated filler in recaps | Spotify Wrapped 2024 | "Spiritually evil"; breaks trust in the stats |
| Selling or transferring user data in an acquisition | Songkick → Suno | Category-defining breach of trust |
| Ads in free tier | Concert Archives; setlist apps ("taken over by obnoxious ads") | Cheapens the premium object |

### 3.5 Media-empire angle: how logging data plus editorial content compounds

1. **Letterboxd shows the model.** 12.9M lists and 143.6M reviews in 2025 are SEO-indexable, shareable user-generated content. Every log makes the catalogue richer and the site more discoverable. Studios want to buy it for the *taste graph* (TheWrap). **[Inference]** Aftie's equivalent asset is the **attended-show graph**: who actually went, how they rated it, and which songs moved them. This is more valuable than streams because it is costly, deliberate behaviour.
2. **setlist.fm shows data-moat economics.** 9.7M volunteer setlists made it the canonical source that everyone queries, including Apple's setlist features, indie apps and Aftie itself. **[Inference]** Aftie should *contribute back*: user-confirmed setlists, set times and festival sets actually seen, with consent. Over time that builds a licensed, first-party dataset instead of dependence on setlist.fm.
3. **Wrapped shows virality economics.** 500M shares in a day is free marketing that arrives every December. **[Inference]** "Year in Live" share cards, branded and beautiful, are Aftie's single biggest growth lever. "Concerts are the most identity-rich music data" is also a press story every year: "The most-seen artist of 2026 by Aftie users".
4. **Editorial compounding** **[Inference]**:
   - Aggregated, anonymised, k-thresholded data powers stories such as "the best-rated tour of the year by people who were there", "venues fans rate highest", "the deepest-cut setlists" and tour retrospectives.
   - The editorial in turn pulls readers into logging their own shows.
   - Artist interviews ("four gigs that made me") mirror Letterboxd's red-carpet format.
5. **Monetisation stack** **[Inference]**:
   - A Pro tier for deep stats, song-level collections, export and unlimited media, at roughly Letterboxd Pro's $18.99/yr anchor.
   - A sponsor-safe editorial layer.
   - B2B anonymised insights only with strict aggregation.
   - Never ads in personal surfaces and never sale of individual data.
   - Ticket affiliate links only on GOING discovery, clearly labelled.
6. **Privacy as the moat.** Songkick's sale to Suno shows that fans' live-music data is an acquisition target. A written, architectural "we cannot sell what we don't have" promise is both brand and defence. **[Inference]**

---

## 4. Steal / Avoid

### Steal (one line each)

1. Letterboxd's Four Favourites becomes "Four Shows That Made Me" at the top of every profile.
2. Letterboxd's diary-as-calendar becomes an ARCHIVE wall of generated stubs, grouped by year.
3. Letterboxd's one-line review culture: rating plus caption, never a form.
4. Spotify Wrapped's fixed December ritual and story cards become a free "Year in Live" with verifiable stats.
5. Wrapped's one surprising, identity stat per card, the "listening age" equivalent: "your show age", "furthest you travelled".
6. Strava kudos becomes a single positive reaction for close friends only.
7. Strava lifetime totals and setlist.fm "times seen" become meaningful milestones (10th time seeing X).
8. setlist.fm's "attended by you and X" becomes mutual, opt-in "we were both there".
9. Phish.net song-level stats become an optional deep layer: songs caught, debuts and bustouts witnessed.
10. Gigs' ticket/screenshot/email parsing, done proactively and on-device.
11. Gigography's photo-to-show matching by date plus location, done on-device without uploading photos.
12. Concert Archives' multi-source import (setlist.fm, Songkick, CSV), on mobile from day one.
13. Concert Archives' "bucket list" becomes a "want to see" list that powers alerts.
14. Clashfinder's clash grid with tap-to-pick, kept forever as the festival's archive.
15. Coachella's set-start alerts and "live now" home module become the DAY-OF Live Activity.
16. Apple Music's setlist-to-playlist becomes one-tap prep and recap playlists via MusicKit.
17. Spotify's taste-driven relevance means suggested upcoming shows from library artists, with no setup.
18. DICE's all-in honesty: no hidden anything, in pricing or in data.
19. Locket's widget-first, close-friends presence.
20. Stubs' paper-stub scanning, plus "who you went with" as a private field.
21. JamBase's licensed, partner-sourced data as a commercially safe upcoming and historical source.
22. Letterboxd's celebrity "four favourites" format becomes artist "four gigs I attended" editorial.

### Avoid (one line each)

1. Depending on the setlist.fm free API commercially or caching it persistently; it is licensed for non-commercial use only.
2. Songkick's path: user data treated as an asset to transfer or sell (Suno).
3. Bandsintown's notifications for artists the user never followed.
4. Bandsintown's "a band sent you a message" phantom-engagement bait.
5. Paid "Boost" placements disguised as personal alerts.
6. Background location "even when closed".
7. Strava's public-by-default activity and aggregate heatmaps that leak patterns.
8. Paywalling the one shareable recap (Strava Year in Sport).
9. AI-generated filler or unverifiable stats in recaps (Wrapped 2024).
10. Untappd-style quantity badges that reward more consumption.
11. BeReal-style synchronized "post now" prompts during the show.
12. Ads in the free tier (Concert Archives, third-party setlist apps).
13. A flat-list diary with no identity layer (setlist.fm attended list).
14. Data entry measured in days (Concert Archives backlog), and web-only power features.
15. Duplicate catalogue entries and per-band fragmentation of multi-act bills.
16. Festival schedules as "one giant list", and schedules that can be lost (Coachella and Bonnaroo bugs).
17. Becoming the app that *must* work at the door (ticket-loading failures belong to ticketers).
18. Pre-show setlist spoilers by default; hide them behind a deliberate tap.
19. Fragile photo references that silently unlink (Gigography); define delete semantics clearly.
20. Commerce-first surfaces (SeatGeek, Fever) bleeding into memory surfaces.
21. Being "another Letterboxd for concerts" clone that competes on features instead of speed, taste and trust.

---

## 5. Open items for other teams

- **Lead and founder (decision).** setlist.fm API licence exposure (§2.1.1). Options: (a) request a commercial licence; (b) license JamBase; (c) limit setlist.fm use to live, uncached, user-initiated lookups while negotiating.
- **Capability lead.**
  - Price JamBase Data.
  - Evaluate Bandsintown or Clashfinder partnerships.
  - Evaluate on-device ticket parsing (Foundation Models), Wallet pass and Mail share-sheet ingestion, and photo-metadata venue clustering.
- **Design lead.** Stopwatch-verify §3.3 against setlist.fm, Concert Archives, Gigs and Letterboxd. Design "Four Shows", the stub artefact and "Year in Live".
- **VOICE.md team.** Reddit (r/Concerts, r/phish, r/festivals, r/LetterboxdForConcerts-style threads) was inaccessible here; cover it directly.
