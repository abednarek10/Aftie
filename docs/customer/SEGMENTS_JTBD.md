# Aftie: Segments, Personas & Jobs-to-be-Done

Owner: CCO team (Segments & JTBD). Status: v1, 2026-12-08.
Inputs: CHARTER.md, web research (sources at the end, numbered [S1]...).

**How to read this doc**
- **[Fact]** is sourced, with a citation.
- **[Est]** is our own estimate or arithmetic. The method is always shown.
- **[Inf]** is an inference or judgment, to be tested with users.
- **Research limit:** this session could not fetch pages directly (the network blocked luminatedata.com, yougov.com, hollywoodreporter.com and others). Every fact below comes from search-engine excerpts of the cited pages. Before any figure goes into external material (pitch, press), check it against the original. The Luminate *Live Music 2026* PDF [S4] has the frequency tables we most need.

---

## 0. The one-paragraph answer

The US has roughly **6 million "concert heads"** (10+ shows a year), plausibly 4–13M, and there are roughly **16 million worldwide** (10–30M) **[Est]**. They are a small slice of the ~90M+ Americans who see any concert in a year, but they account for a disproportionate share of attendance and spend. Spend concentrates the same way in festivals: "hardcore festies", 20% of festival-goers, drive more than half of festival ticket spend [S12]. Today they run their live-music life across 4–8 disconnected tools: ticket apps, Bandsintown, setlist.fm, spreadsheets, the camera roll and Instagram. Nobody owns **"my life in shows."**

**Beachhead: "The Regular".** This is the high-frequency, multi-genre city concert head (15–60 shows a year, often solo, 24–40). Jam-band archivists are the lighthouse community that seeds it. The jobs with the biggest opportunity sit at three points:
- **after the show:** capture the feeling, then get the setlist and photos stitched in automatically;
- **at the start:** backfill my lifetime archive with zero effort;
- **at buying:** auto-capture tickets, whichever app they were bought in.

---

## 1. Market sizing: how many concert heads?

**Definition.** A *concert head* attends **10 or more ticketed live-music shows a year**. A multi-day festival counts as one show; each day of a residency counts as one. Within that group, *heavy heads* attend 25 or more.

### 1.1 Facts we size from

| # | Data point | Source |
|---|---|---|
| F1 | "5% of U.S. adults attend 10 or more concerts a year" (self-reported; page ~5 years old per search excerpt) | CivicScience [S7] |
| F2 | 30% of US respondents attended a live concert in the past 12 months (n=1,172, 2023); Mintel elsewhere says "nearly half" of adults | YouGov [S8]; Mintel via search [S9] |
| F3 | Superfans are **29% of live-music attendees vs 19% of the general US population** | Luminate *Live Music 2026* [S4] |
| F4 | Superfans spend **$113/month on live events vs $68** for the average listener (+66%) | Luminate [S5] |
| F5 | Gen Z concertgoers spend **$101/month** on live music vs Millennials' $94 (Q1 2026). The share of Gen Z attending 2+ concerts a year rose from **29% (Q1 2024) to 37% (Q1 2026)** | Luminate via Music Ally / RouteNote [S6] |
| F6 | Of concertgoers planning summer shows, 66% expect only 1–2; **8% expect 5+ in a single summer** | CivicScience [S7] |
| F7 | "Hardcore festies" are 20% of festival-goers. They attend 5–6 festivals a year and drive **more than half** of NA festival ticket spend. In Australia, 14% of attendees drove ~80% of spend | Eventbrite/MusicWatch 2016 [S12] |
| F8 | Live Nation: **159M fans in 2025** (+5%), with international above the US for the first time. **2026 is guided to ~180M**; Q3 2026 alone had 61.1M fans (+19%) | LN FY2025 release [S1]; LN Q3 2026 [S2] |
| F9 | Pollstar Top-100 worldwide tours 2025: **$8.9B gross, 67M tickets** (≈$133 average ticket **[Est]**) | Pollstar [S3] |
| F10 | Global live-music ticket revenue passed **$40B in 2025** | Omdia via Cyprus Mail [S10] |
| F11 | Bandsintown: **100M registered fans**, 40M MAU, 196 countries | Bandsintown / MBW [S11] |

### 1.2 Method A: top-down self-report (upper bound)
~265M US adults **[Est, Census-based approximation]** × 5% (F1) = **~13M**.
Self-report tends to overcount, and the question may include unticketed bar or church music. We treat ~13M as the **ceiling**.

### 1.3 Method B: attendee funnel (central case)
1. US adults who attended any concert in the last 12 months: 30–45% (F2). Central 35% gives **~93M concertgoers [Est]**.
2. Share of concertgoers at 10+ shows a year: no clean source. Three proxies:
   - F6: 8% expect 5+ shows in one summer, which implies roughly 10+ across a year for many of them;
   - F7: 20% of festival-goers do 5–6 festivals, before counting any club shows;
   - a secondary aggregator claims 12% of concertgoers are 10+ "super fans" [S13] (weak source).

   Central **5–8%** gives **4.7–7.4M [Est]**.

**Working US number: ~6M concert heads [Est].** That is about 2.3% of adults and about 6% of concertgoers. **Heavy heads (25+ a year) are ~1–1.5M [Est]**, assuming 20–25% of heads.

### 1.4 Method C: supply-side sanity check
- US ticketed live-music attendances (arena, stadium, club, theatre, festival-days) are plausibly ~250–300M a year **[Est]**. Basis: LN alone had ~70M US fans in 2025, since international exceeded the US out of 159M (F8), and LN is not the whole market.
- 6M heads × ~18 shows on average **[Est]** ≈ 108M attendances, or ~35–40% of the total.
- That share is consistent with the concentration in festivals, where 14–20% of fans drive 50–80% of spend (F7). The central estimate passes the check.

### 1.5 Global
- The US is the densest concert-head market, but no longer the majority of attendance: LN's international fans passed the US in 2025–26 (F8). APAC is wide but shallow. YouGov APAC found most go 1–2 times a year, and even Indonesia, the most frequent market, had only 5% of concertgoers at 6+ events [S14]. UK, DACH, Nordics, Australia, Japan, Korea and Mexico/Brazil have dense pockets.
- Multiplier: global heads ≈ **2.5–3.5×** the US figure **[Est]**, which gives **~16M concert heads worldwide (range 10–30M)**.
- Rising heads (5–9 shows a year) are roughly 2–3× the head count: **~15M in the US, ~40M+ globally [Est]**. This is Aftie's natural growth funnel. Gen Z is moving into it fastest (F5).

### 1.6 Value of the market [Est]
- A concert head spends **~$1.5k–6k a year** on live music, travel included. Basis: 10–40 shows × $35 (club) to $133+ (F9) average tickets, plus travel. Live Nation reports only ~40% of a fan's live-music travel budget goes to the event itself [S15].
- 6M US heads × ~$3k ≈ **$18B a year** in US live spend flows through this group. Aftie will never take most of it. The point is that this audience is a premium, high-intent media audience.

---

## 2. Behavioural segments

Six segments. The first five are concert heads (10+ a year), and their shares of the ~6M US heads add to 100%. The sixth is an adjacent amplifier. All sizes are **[Est]**: the share of the ~6M US heads, derived from the proxies above. Validate them with an in-app or panel survey.

### 2.1 The Regular (multi-genre city scene-goer)
- **Size:** ~35% of heads, about **2.1M US**.
- **Profile:** 24–40, lives in a music city (NYC, LA, Chicago, Austin, Nashville, Denver, Seattle, plus London and Berlin abroad). Club, theatre and the occasional arena. **Often solo.**
- **Frequency:** 15–60 shows a year, weeknights included. The extreme: Tim Schaefer, the Guinness record holder with 289 concerts in 12 months, says he has done "well over 100 concerts" in nearly every non-shutdown year since 2016 [S16].
- **Spending:** lower ticket price ($25–60) but the highest volume. $1.5k–4k a year **[Est]**.
- **Motivations:** discovery, identity ("I'm someone who goes out"), community with the venue, the staff and the bands [S16], and filling the "empty" nights.
- **Tools today:** Dice, Ticketmaster/AXS, Bandsintown and Songkick for alerts, venue newsletters, Instagram, setlist.fm "attended" lists (some users log 400–1,200 shows [S17]), Google Sheets. One r/Concerts user rebuilt 150 concerts across 41 years from ticket stubs [S18].
- **Value from Aftie:**
  - adding a show takes under 10 seconds, and the season is visible at a glance;
  - a complete lifetime archive that is finally theirs;
  - stats like "times seen" and venue counts;
  - a one-tap rating after every show.
- **Evangelises when:** their **Year in Live** card or a milestone ("Show #300") looks better than anything Spotify Wrapped gives them, and friends ask "what app is that?"

### 2.2 Festival Lifer (including rave/EDM heads)
- **Size:** ~20% of heads, about **1.2M US**.
- **Profile:** 19–35. 4–8 festivals a year plus club nights. Increasingly goes **solo**: Ticketmaster reports solo festival-goers rose from **8% in 2019 to 29% in 2025** [S19].
- **Frequency:** hardcore festies average 5–6 festivals a year [S12], plus 5–20 club or rave nights.
- **Spending:** the highest per event. Hardcore festies spend 78% more per festival ticket than casual ones, with a most-ever ticket averaging $419 [S12]. Add travel and camping: $2k–6k a year **[Est]**.
- **Motivations:** escape, tribe and identity, plus the lineup as a status object. Ticketmaster: 39% buy once a few artists are announced [S19].
- **Tools today:** official festival apps (single-use, deleted after), Clashfinder-style schedule grids, Resident Advisor, Insomniac app, Instagram, group chats, Spotify.
- **Value from Aftie:**
  - **one festival object that holds my personal set schedule**, with clash warnings;
  - after the weekend, it becomes a single recap with every act I caught, every set's setlist, and my best photos;
  - a lifetime count of how many times I've seen a given DJ.
- **Evangelises when:** the Monday-after recap is good enough to post, and their crew all want their own.

### 2.3 Jam Band Archivist (Phish, Dead & Co, Goose, Billy Strings, Widespread Panic, Umphrey's)
- **Size:** ~10% of heads, about **0.6M US**.
- **Profile:** 28–60. Stats-obsessed, sees runs of multiple nights, and "couch tours" the nights they miss. Phish webcast every date of its 2025 tours via LivePhish [S20]. Dead & Co's 2024 Sphere run sold **476,945 tickets over 30 nights** [S21], so multi-night attendance is the norm.
- **Frequency:** 10–50 shows a year. Phish.net user pages show lifetime counts of 40–80+ for ordinary users [S22].
- **Spending:** $2k–6k a year with travel **[Est]**, plus recordings (nugs/LivePhish).
- **Motivations:** catching the rare song or the 30-minute jam, completeness ("my stats"), and being able to say "I was there."
- **Tools today:** phish.net (personal show lists and stats), setlist.fm, nugs.net/LivePhish, Reddit and Discord, spreadsheets. **This segment already proves people will log every show.**
- **Value from Aftie:**
  - setlist auto-attached to every show;
  - per-song stats ("songs I've heard live: 214; first time: Tweezer, 2019");
  - "you were there" moments;
  - a run modelled as one object.
- **Evangelises when:** Aftie's stats are more beautiful and portable than phish.net's, and work across *all* their bands.

### 2.4 Tour Chaser (superfan of one artist: Swifties, K-pop stans, Boygenius/Beyoncé-tier fandoms)
- **Size:** ~15% of heads, about **0.9M US** (heads by volume only during tour cycles).
- **Profile:** 16–35, majority women **[Inf]**. Travels long distances. 45% of Eras attendees travelled 100+ miles [S23], and 3% of surveyed Swift fans had seen her 10+ times [S23]. In Asia, 65% of concertgoers in a Trip.com × Live Nation study had travelled abroad for a concert [S24]. BTS's April 2026 Goyang shows drew foreign fans averaging 7.4 days and ₩2.91M spend [S24].
- **Frequency:** bursty, 3–20 shows of one artist per tour cycle, plus 5–10 others.
- **Spending:** the highest per show once travel is included. Gen Z's travel-cost barrier fell from 60% to 30% between 2024 and 2026 [S6].
- **Motivations:** devotion, community (friendship bracelets), collecting dates/outfits/surprise songs.
- **Tools today:** X/TikTok, Weverse, fan Discords, ticket-drop alerts, Notes app lists of surprise songs.
- **Value from Aftie:**
  - a tour object: dates, cities, and a "my night's surprise songs" card;
  - countdowns;
  - shareable outfit/photo recaps;
  - travel logistics in one place.
- **Evangelises when:** the shareable countdown and recap cards spread through the fandom. This is the highest viral coefficient of any segment, but the lowest retention between tours **[Inf]**.

### 2.5 Big-Room Omnivore
- **Size:** ~20% of heads, about **1.2M US**.
- **Profile:** 30–55. Mostly arenas, amphitheatres and stadiums. 10–20 shows a year across genres, with a partner or friends. Higher income.
- **Spending:** $1.5k–4k a year **[Est]**. Pollstar's average Top-100 ticket is ~$133 and rising [S3].
- **Motivations:** big nights out and nostalgia. Life chapters are marked by shows: Live Nation finds 1 in 4 fans have gotten a tattoo to mark a live-music memory [S25].
- **Tools today:** Ticketmaster, calendar, camera roll. The archive is a shoebox of stubs.
- **Value from Aftie:** never forgetting a show, and anniversaries ("3 years ago tonight: Springsteen").
- **Evangelises when:** a beautiful import of 20 years of Ticketmaster history makes them emotional.

### 2.6 Plus-one Social Goer (adjacent, not a head)
- **Size:** tens of millions. They are the 1–4 shows-a-year majority (F2, F6).
- **Profile:** goes because a friend (often a head) bought tickets.
- **Value from Aftie:** a shared show invite, and a recap they get "for free."
- **Role:** acquisition channel and future heads, not the target. Every shared show card is an invitation **[Inf]**.

**Cross-segment fact:** solo going is mainstream. 80% of US attendees say going alone sounds enjoyable, and 34% planned to in the next year (Bandsintown) [S26]. An Australian Live Nation study reports ~89% of Gen Z attend solo or consider it, to connect with others [S27]. **The product must work for one person first; social features are optional [Inf].**

---

## 3. Primary personas

These are composites **[Inf]**. Quotes are real and attributed. They come from search-engine excerpts, so re-verify the wording before external use.

### Persona 1: **Maya Ortiz, 29: "The Regular"** (beachhead)
Brooklyn. UX researcher. 48 shows last year (31 solo), 2 festivals. Spends ~$2.8k a year. Keeps a Google Sheet she has "meant to clean up" since 2019, and a setlist.fm account she updates in bursts.

**Week in the life**
- **Mon:** Dice push for a band she saw open last spring. Buys at lunch, then has to remember to add it to the Sheet and her calendar.
- **Tue:** Bandsintown alert. Her favourite band adds a Philly date. Screenshots it "to decide later."
- **Wed:** Solo show at Baby's All Right. 140 photos, 6 she'll keep. Walking to the train at 11:40pm she wants to remember how the encore felt. By Friday she can't.
- **Thu:** Friend asks "how many times have you seen Big Thief?" She guesses 6. It's 8.
- **Sat:** Two shows in one night. Tickets live in two apps and one email.
- **Sun:** The post-show low. Builds a playlist of Wednesday's setlist by hand from setlist.fm.

**Real voices that are Maya**
- "Sometimes if I like a band that no one else does I just go by myself because I don't want to miss them." Esmé, *Dazed* solo-gigging guide [S28].
- Solo gig-going "can actually improve self-confidence and give a greater sense of self-identity." Dr Jaffee, quoted in NME (viagogo-sponsored feature) [S29].
- Tim Schaefer (289 shows in 12 months) says he values the friends, venue staff and bands he meets at shows "perhaps even more than the music itself." This is a paraphrase from the Guinness write-up [S16].

**What she'd pay for:** "my life in shows, complete, beautiful, and mine."

### Persona 2: **Dev Shah, 36: "The Archivist"** (lighthouse community)
Denver. Software engineer. 22 shows last year: 9 Phish (including a 4-night run), 5 Goose, 3 Billy Strings, the rest mixed. 81 lifetime Phish shows on phish.net. Couch-tours the rest.

**Week in the life**
- **Mon:** Checks phish.net stats after summer tour. Compares his "gap chart" with friends on Discord.
- **Wed:** Fall tour announced. Builds a spreadsheet of which runs he can do and what they'll cost in flights.
- **Fri–Sun:** Three-night run at Dick's. Each night: setlist from phish.net the next morning, his ratings in Notes, photos in the camera roll. Three separate places.
- **Following Tue:** Wants to know "how many songs have I heard live across all bands?" No tool can answer.

**Real voices that are Dev**
- "135 shows though to me means that you know and love the phish." phish.net forum [S22].
- A 2016 survey of 683 Phish fans found the top 15% have seen "just over 22% of possible shows" since they started [S22].
- "Concert Joe" in NYC kept a journal through a year of 1,031 full shows, not counting openers (Relix) [S30]. The archive instinct is old and analogue.

**What he'd pay for:** cross-band stats and setlist intelligence, and an archive that outlives any one fan site.

### Persona 3: **Jordan Lee, 23: "The Festival Lifer"**
Austin. Marketing coordinator. 6 festivals (EDC, Lollapalooza, ACL, two regional raves, one abroad) plus 15 club nights. Spends ~$101 a month on live music, Luminate's Gen Z average [S6]; festival months spike. Went to two festivals solo this year.

**Week in the life**
- **Festival Thursday:** Downloads the official app *again*, rebuilds the schedule, and screenshots the clash grid to the group chat.
- **Fri–Sun:** Phone at 9%. The ticket QR is in an email; the set times are in a screenshot.
- **Monday after:** Can't remember which sets she actually caught. 600 photos. Posts 10 to an Instagram carousel. Feels the post-festival crash. Healthline reports 17.1% of respondents in a 2020 study had low mood "all day, nearly every day" for two weeks after an event [S31].
- **Two weeks later:** Lineup drop for next year. Wants to see which acts she's already seen.

**Real voices that are Jordan**
- Gen Z is "most likely to have attended a festival solo – 56 per cent." NME/viagogo [S29].
- Live Nation's Gen Z study describes the desire for "tangible, shareable artefacts, from scrapbooking to collecting ticket stubs and merch" [S32]. Our reading: digital tickets killed the stub, and Jordan wants it back **[Inf]**.

**What she'd pay for:** probably nothing directly. She *is* the distribution, through shareable festival recaps.

---

## 4. Jobs-to-be-done across the lifecycle

**Scoring.** Importance (I) and current satisfaction (S) are rated 1–5. They are **team estimates [Inf]** informed by the sources above: tool fragmentation [S17][S18], solo-going [S26], unwatched footage [S33], post-show low [S31] and festival behaviour [S19]. Validate them with a 300+ respondent survey of 10+/year fans.

**Opportunity = I + max(I − S, 0).** The maximum score is 9.

| ID | Stage | When… | I want to… | So I can… | I | S | Opp |
|---|---|---|---|---|---|---|---|
| D1 | Discover | an artist I love announces a tour | instantly see which dates are near me or worth travelling to | plan before presale | 5 | 3 | 7 |
| D2 | Discover | I have a free night | see the good shows on in my city this week, ranked by my taste and history | not miss a great small show | 4 | 2 | 6 |
| D3 | Discover | a festival lineup drops | see which acts I've seen, love, or have never seen | decide if it's worth it | 4 | 2 | 6 |
| D4 | Discover | people with my taste or my friends are going to something | see it, privately and opt-in | discover through trusted people | 3 | 2 | 4 |
| B1 | Buy | presale or on-sale approaches | get a reminder with the time and code at the right moment | get tickets at face value | 5 | 3 | 7 |
| **B2** | Buy | I buy a ticket in *any* app (Ticketmaster, AXS, Dice, venue site) | have the show land in Aftie automatically | never enter it twice | 5 | 1 | **9** |
| B3 | Buy | my tickets are scattered across apps and emails | see where each show's ticket lives, with one tap to open it | get in at the door without panic | 4 | 2 | 6 |
| **G1** | Going | I commit to a show | add it in seconds with search that just finds it | logging never feels like work | 5 | 2 | **8** |
| G2 | Going | I have many shows ahead | see my season at a glance (conflicts, spend, travel) | budget time and money | 4 | 2 | 6 |
| G3 | Going | I'm going with others | share the show with my plus-ones in one tap | coordinate without a group chat | 3 | 2 | 4 |
| C1 | Countdown | a show is days away | feel the anticipation build (countdown, widget, recent setlists) | enjoy the waiting as part of the show | 4 | 2 | 6 |
| C2 | Countdown | a show is close | get a playlist of the likely setlist | know the songs going in | 4 | 3 | 5 |
| C3 | Countdown | I'm travelling for a show | keep set times, travel and stay in one place | not juggle five apps | 4 | 2 | 6 |
| **X1** | Day-of | the day arrives | see doors and set times, ticket, venue rules and getting-there at a glance | arrive calm and on time | 5 | 2 | **8** |
| X2 | Day-of | I'm at a festival | keep my personal set schedule with clash warnings, working offline | not miss the acts I came for | 5 | 3 | 7 |
| X3 | Day-of | I'm in the show | know what song is playing or how rare it is, without staring at my phone | stay present | 3 | 2 | 4 |
| X4 | Day-of | I'm going solo | optionally feel connected to other fans there | not feel alone | 3 | 2 | 4 |
| **R1** | Recap | I walk out of the venue | capture how it felt (rating plus one line) in about 5 seconds, offline, on low battery | keep the feeling before it fades | 5 | 1 | **9** |
| **R2** | Recap | the show is over | have the real setlist attached automatically | keep a record that is accurate without effort | 5 | 2 | **8** |
| R3 | Recap | I have 200 photos and videos from the show | have the best few attached to the show, on-device, never uploaded | find my memories with the show, not lost in the roll | 4 | 1 | 7 |
| R4 | Recap | the post-show low hits | relive it (setlist playlist, my clips, the moment I rated) | make the feeling last | 4 | 2 | 6 |
| **A1** | Archive | I think about my live-music life | have every show I've ever been to in one trustworthy place that's mine forever | own my history | 5 | 2 | **8** |
| **A2** | Archive | I first join | backfill years of past shows from setlist.fm, ticket emails and Ticketmaster history with near-zero typing | have my archive complete on day one, never blank | 5 | 1 | **9** |
| A3 | Archive | I'm curious about my patterns | see stats: shows, artists, venues, cities, songs heard live, times seen | understand who I am as a fan | 4 | 2 | 6 |
| A4 | Archive | someone asks "when did you first see X?" | get the answer instantly | win the argument and tell the story | 4 | 3 | 5 |
| **S1** | Relive/share | the year ends or I hit a milestone (100th show) | get a beautiful "Year in Live" or milestone card | show my identity and flex | 5 | 2 | **8** |
| S2 | Relive/share | a friend asks about a show | share a gorgeous card (setlist, rating, one photo) | tell the story in one tap | 4 | 2 | 6 |
| S3 | Relive/share | it's the anniversary of a great show | be gently reminded | relive it | 3 | 2 | 4 |
| S4 | Relive/share | I meet another head | see the shows we were both at | bond over "we were there" | 3 | 2 | 4 |
| S5 | Relive/share | I use any of this | have everything private by default and share only by explicit choice | trust Aftie with my life | 5 | 3 | 7 |
| S6 | Relive/share | an artist I've seen often tours again | see "you've seen them 7 times, last in 2023" | decide fast and feel recognised | 3 | 2 | 4 |

That is 31 jobs.

### Top 8 jobs by opportunity

1. **A2 Backfill my lifetime archive on day one** (9)
2. **R1 Capture how it felt in 5 seconds on the way out** (9)
3. **B2 Auto-capture tickets bought in any app** (9)
4. **G1 Add a show in seconds** (8)
5. **X1 Day-of essentials at a glance** (8)
6. **R2 Setlist attached automatically** (8)
7. **A1 One trustworthy, permanent archive** (8)
8. **S1 Year in Live / milestone card** (8)

These eight are the product spine **[Inf]**:
- Arrive full (A2).
- Never type (B2, G1).
- Be magical at the edges of the show (X1, R1, R2).
- Become the permanent record (A1).
- Spread through identity artefacts (S1).

These are already in the Stage 1 build and need no new work:
- setlist.fm integration, which serves R2 and part of A2;
- under-10-second add (G1);
- the countdown widget (C1).

---

## 5. Moments of truth: where Aftie wins or loses a user forever

1. **The first 60 seconds: "The Mirror."**
   - **Wins:** a new user sees *their own history* before they've typed anything (import from setlist.fm username, Apple Wallet passes, ticket emails, or "tap the artists you've seen" against a smart catalog). It must work with no blank states, as the Charter requires.
   - **Loses:** an empty archive and a "+ Add your first show" screen. An empty screen tells a 300-show head that Aftie is "another app to fill in." Gigography's App Store reviewers already call back-entry tedious [S18].
2. **The first add: the 10-second promise.**
   - **Wins:** they search "phoebe thurs" and the right show is the top result. One tap.
   - **Loses:** they reach the 4-field manual form for a show that obviously exists. **Wrong or missing catalog data here is fatal [Inf].**
3. **The walk-out: 11:40pm, 8% battery, signal dead.**
   - **Wins:** a Live Activity or notification offers "How was it?". They give a rating with one haptic tap and can add a voice or one-line note. It works offline (the outbox already exists).
   - **Loses:** if the app asks them to *open, log in, or wait*, the feeling is gone and so is the habit.
4. **The morning after: the first magic artefact.**
   - **Wins:** the show has quietly become a finished recap: the setlist attached, their 3 best photos suggested on-device (never uploaded), their rating, and a "relive" playlist. This is the answer to the post-show low and the moment they realise Aftie *gives back* more than they put in.
   - **Loses:** they have to do the stitching themselves.
5. **The milestone share: Year in Live, Show #100, "10th time seeing them."**
   - **Wins:** the shareable card is so good they post it, and friends ask what it is. This is where evangelism happens. Spotify Wrapped and Bandsintown's year-end "High Notes" [S11] trained the behaviour; no one owns it for *attended* music.
   - **Loses:** the card looks generic or gets the counts wrong. An archive head who spots a wrong count stops trusting everything.

**Cross-cutting, the unforgivable failures:**
- **Losing a show.** Data loss in a lifelong archive is permanent churn.
- **Any sign that photos left the device without consent.** Both break the "lifelong home" promise.

---

## 6. Beachhead and expansion

### 6.1 Recommendation: own **The Regular** first, seeded through **Jam Band Archivists**

Six reasons we pick The Regular **[Inf, reasoned from the data above]**:

| Criterion | Regular | Festival Lifer | Jam Archivist | Tour Chaser | Omnivore |
|---|---|---|---|---|---|
| Size (US heads) | **~2.1M** | ~1.2M | ~0.6M | ~0.9M | ~1.2M |
| Shows a year (value of the loop) | **15–60** | 10–25 | 10–50 | bursty | 10–20 |
| Pain from fragmentation | **High** | High (seasonal) | Med (phish.net serves part) | Med | Low–Med |
| Fit with Stage 1 product (show lifecycle, setlist.fm, countdown) | **Exact** | Needs festival object | Exact + stats | Needs tour object | Good |
| Retention (weekly reason to open) | **Weekly** | Seasonal | Tour-cycle | Tour-cycle | Monthly |
| Word-of-mouth | Medium-high (identity, Year in Live) | High | High within tribe | **Very high** | Low |

1. **The value scales with show count, not with any one artist.** The Regular's 15–60 shows a year means the GOING → ARCHIVE loop runs weekly, which builds habit.
2. **It is the biggest head segment**, and it is concentrated in a handful of cities. Bandsintown names NYC the world's most important music city [S11]. So city-by-city launch and editorial is possible.
3. **It is the most solo, so it needs the app most.** No group chat holds their memory [S26][S28].
4. **It is underserved.** Their tools are setlist.fm, spreadsheets and the camera roll. Bandsintown and Songkick own *discovery*, not *my life in shows*.
5. **The Stage 1 product already fits** (search add, setlist.fm, countdown widget, archive).
6. **Jam Band Archivists are the lighthouse.** They already log every show, already love stats, and their communities (phish.net, Reddit, Discord) are dense. Win 5–10k of them with cross-band stats and setlist intelligence. Their stats posts become the proof that seeds Regulars.

**Why not the others first:**
- Tour Chasers spread fastest but churn between tours.
- Festival Lifers need a separate festival object and are seasonal.
- Omnivores come along naturally once import is strong.

**Beachhead success signal [Inf]:** ≥40% of week-1 users imported 10+ past shows, ≥60% of attended shows get a walk-out rating within 12h, and a D90 retention curve that flattens.

### 6.2 Expansion path: from archive to media empire [Inf]

1. **Utility, years 0–1:** become the default record of the Regular's and Archivist's live life. The moat is the archive (switching cost grows with every show) and import quality.
2. **Adjacent segments, years 1–2:**
   - festival object and clash planner → Festival Lifers;
   - tour object, travel and shareable countdowns → Tour Chasers;
   - Ticketmaster/Wallet history import → Omnivores.

   Each segment is a new *object type*, not a new app.
3. **Identity and distribution, from year 1:** Year in Live, milestones and show cards. Every recap shared is an ad, and the Plus-one Social Goer arrives through invites. Social stays opt-in, private by default.
4. **Editorial and media, years 2–3:** aggregated, consented, anonymised signals become content no one else has:
   - "the most-loved shows in Chicago this month", from real attendee ratings;
   - "songs fans travel for";
   - venue and tour reports.

   These feed an editorial music magazine (the Charter's design language already *is* a magazine), city scene guides, newsletters, podcasts and video. Think *Letterboxd for live music, with a magazine on top*.
5. **Commerce and industry, year 3+:**
   - ticket and travel affiliate at the D1/B1 moments;
   - partnerships for live recordings (nugs/LivePhish model) attached to the shows you attended;
   - artist and venue insight products built on aggregate, opt-in data only.

   Live Nation's own research shows concert fans take 38% more trips and that the lineup beats the destination for 78% of them [S15]. The commercial surface around the show is large.

**Guardrail:** every expansion must pass the Charter's privacy test. Personal data stays private by default. Media products use only aggregated, opt-in signals, and photos never leave the device without explicit posting.

---

## 7. Open questions for validation
1. The real share of US adults at 10+ and 25+ shows a year. Get the Luminate *Live Music 2026* frequency table [S4], or field our own panel of n≈2,000.
2. Import feasibility, which is the #1 job (A2). Coordinate with the Capability lead (docs/product/CAPABILITIES.md) on setlist.fm user import, Apple Wallet passes and ticket-email parsing. Each must be privacy-safe and preferably on-device.
3. Importance and satisfaction scores: run a MaxDiff with 300+ concert heads recruited from r/Concerts, r/phish, r/aves and phish.net.

---

## Sources
(The quoted text below is from search-engine excerpts; see the research limit at the top.)

- [S1] Live Nation FY & Q4 2025 results: "159 million fans", "international markets delivered record fan count, exceeding the U.S. for the first time". https://news.livenationentertainment.com/news/live-nation-entertainment-full-year-and-fourth-quarter-2025-results
- [S2] Live Nation Q3 2026: Q3 fans 61.1M (+19%), full year "expected to approach 180 million". https://musicbusinessworldwide.com/live-nation-generated-10-1b-in-q3-up-19-yoy-as-international-markets-overtook-the-us-in-fan-attendance-this-year ; SEC 8-K https://www.sec.gov/Archives/edgar/data/0001335258/000133525826000052/lyv-2026q3xex991er.htm
- [S3] Pollstar 2025 Year-End: Top 100 Tours "$8.9 billion and 67 million tickets sold". https://news.pollstar.com/2025/12/23/year-end-business-analysis-a-return-to-earth-2025-grosses-ticket-sales-drop-averages-increase-beyonce-oasis-coldplay-have-top-tours-venues-stadiums-rock/
- [S4] Luminate, *Live Music 2026*: superfans "29% versus 19%" of live attendees vs general population; 3–4 concerts/yr share growing. https://luminatedata.com/reports/live-music-2026/ ; https://www.hypebot.com/luminate-live-music-report-of/
- [S5] Luminate superfans: 20% of US listeners (2024); "$113 vs $68 (+66%) monthly" on live events. https://luminatedata.com/blog/supercharge-your-super-fan-strategy ; https://www.hypebot.com/what-luminates-report-reveals-about-fan-engagement-in-2026/
- [S6] Luminate via Music Ally/RouteNote: Gen Z "$101 per month… Millennials' $94"; Gen Z 2+ concerts 29%→37%; travel barrier 60%→30%. https://musically.com/2026/07/08/gen-z-are-outspending-millennials-on-live-music-in-the-us/ ; https://routenote.com/blog/gen-z-live-music-spending-us/ ; https://www.hypebot.com/for-gen-z-concerts-are-worth-the-money-and-the-trip/
- [S7] CivicScience: "5% of U.S. adults attend 10 or more concerts a year"; summer plans "66%… one or two… 8%… five or more". https://civicscience.com/5-things-you-didnt-know-about-people-who-regularly-attend-concerts/ ; https://civicscience.com/summer-concerts-trends-in-2025-gen-z-and-buy-now-pay-later-take-center-stage/
- [S8] YouGov: "Three in ten… attended a live music concert in the past 12 months (30%)". https://yougov.com/en-us/articles/47243-capturing-videos-to-dodging-objects-understanding-the-behavior-of-american-concertgoers ; genre frequency: https://yougov.com/en-us/articles/49136-rock-is-us-most-popular-music-genre-but-listeners-attend-gigs-less-frequently-than-other-fans
- [S9] Mintel (search excerpt): "nearly half of adults attended a concert in the last year". https://reports.mintel.com/display/872287
- [S10] Omdia via Cyprus Mail: global live ticket revenue "surpassed $40 billion in 2025". https://cyprus-mail.com/2026/05/10/global-live-music-revenue-tops-40bn-with-further-growth-expected
- [S11] Bandsintown: "100 million registered fan users across 196 countries"; 40M MAU; High Notes 2025 (NYC). https://www.musicbusinessworldwide.com/live-music-discovery-platform-bandsintown-reaches-100m-registered-users ; https://www.hypebot.com/bandsintowns-high-notes-reveals-the-artists-genres-cities-that-led-live-music-in-2025 ; https://www.timeout.com/newyork/news/nyc-is-the-most-important-city-in-the-world-when-it-comes-to-music-121725
- [S12] Eventbrite/MusicWatch "Hardcore festies": "20% of all festival-goers; attend an average of five to six festivals"; >half of spend; Australia 14%/~80%. https://www.eventbrite.com.au/blog/academy/hardcore-festies-most-valuable-fan-driving-todays-growth-in-music-festivals ; https://themusicnetwork.com/?p=12173
- [S13] ZipDo (secondary aggregator, low confidence): "super fans (attending 10+ concerts annually)… 12% of the total". https://zipdo.co/concert-attendance-statistics/
- [S14] YouGov APAC Concert Goers 2026 / mCanvas: most go 1–2 times; Indonesia "5% of concertgoers attended six or more". https://yougov.com/reports/55456-following-the-music-apac-concert-goers-report-2026 ; https://www.marketing-interactive.com/concert-culture-is-booming-but-the-audience-is-bigger-than-the-venue
- [S15] Live Nation travel study: fans take "38% more trips"; ~40% of travel budget on the event; 78% artist over destination; 87% stay more than one night. https://www.ticketnews.com/2026/09/live-nation-says-concert-fans-take-38-more-trips-than-other-travelers/ ; https://www.hypebot.com/fans-travel-38-more-for-live-music-new-study-shows/
- [S16] Guinness World Records: Tim Schaefer, 289 concerts (16 Apr 2024–15 Apr 2025); "well over 100 concerts" most years since 2016; values friends, staff, bands. https://www.guinnessworldrecords.com/news/2026/2/coming-soon-to-a-show-near-you-one-mans-journey-to-attend-over-280-concerts-in-365-days ; Joshua Beck 86 shows: https://www.guinnessworldrecords.com/news/2023/5/diehard-music-fan-smashes-record-by-attending-86-concerts-in-one-year-746407
- [S17] setlist.fm attended profiles (e.g. 502, 487, 1,203 attended shows). https://www.setlist.fm/attended/Listener ; https://www.setlist.fm/attended/themerryphan
- [S18] Concert-tracking practices: r/Concerts spreadsheet of 150 concerts over 41 years from stubs; Gigography and Concert Archives; App Store reviewers say back-entry is tedious (search summary). https://sheetflux.pages.dev/blog/concert-tracker-google-sheets ; https://apps.apple.com/app/id1380040536 ; https://stagedhaze.com/2019/07/18/how-to-archive-your-concert-history
- [S19] Ticketmaster *State of Play: Festivals 2025*: solo festival-goers "8% in 2019 to 29% in 2025"; "39% buy after a few artists are announced". https://business.ticketmaster.co.uk/wp-content/uploads/2025/08/Ticketmaster-Festivals-A4_v11.2.pdf ; https://www.musicweek.com/live/read/festivals-are-the-new-family-holiday-ticketmaster-report-reveals-festival-trends/092524
- [S20] JamBase: Phish "will livestream all eight dates" of September 2025 tour via LivePhish. https://www.jambase.com/article/phish-livestreams-september-2025
- [S21] Dead & Co Sphere 2024: "476,945 total tickets sold" over 30 shows, $131.4M. https://liveforlivemusic.com/news/dead-company-forever-2024-sphere-lasvegas-recap-stats-highlights-audio/ ; https://relix.com/news/detail/dead-company-gain-over-130-million-from-30-night-las-vegas-sphere-residency
- [S22] phish.net user show counts (e.g. "80 show(s)"); forum: "135 shows though to me means that you know and love the phish"; 2016 survey of 683 fans, top 15% "just over 22% of possible shows". https://phish.net/user/phishphreak77/shows ; https://forum.phish.net/forum/permalink/1376131969 ; https://phishlisteningroom.blogspot.com/2016
- [S23] Eras Tour: Placer.ai/HVS 45% travelled 100+ miles; QuestionPro (n=592) 3% seen 10+ Swift concerts. https://www.hvs.com/article/9726-look-what-you-made-me-do-to-the-us-economy-taylors-version ; https://www.questionpro.com/research/taylor-swift-study/
- [S24] Trip.com × Live Nation Asia: "65% of Asian concertgoers have travelled overseas for shows"; BTS Goyang 2026: 7.4 days, ₩2.91M average. https://www.bandwagon.asia/articles/65-of-asian-concertgoers-have-travelled-overseas-for-shows-trip-com-group-live-nation-asia-study-finds ; https://www.koreatimes.co.kr/entertainment/k-pop/20260429/bts-concertgoers-outspent-average-tourist-in-korea-data-shows
- [S25] Live Nation *Living for Live* (40,000 respondents, 18–54, 15 countries): 39% would choose live music if limited to one entertainment; "one in four have gotten a temporary or permanent tattoo to mark a live music memory". https://news.livenationentertainment.com/news/global-report-surveying-40000-people-finds-live-music-is-the-worlds-favorite-form-of-entertainment
- [S26] Bandsintown solo survey (n=1,106): "80 per cent… attending a show alone sounds enjoyable"; 34% plan to. https://faroutmagazine.co.uk/study-find-80-per-cent-concert-goers-go-solo/
- [S27] Live Nation "Love Song" Gen Z study (Australia, n=5,692): ~89% of Gen Z attend or consider attending solo to connect. https://mediaweek.com.au/live-nation-love-song-gen-z-study ; https://themusicnetwork.com/news/live-nation-love-song-study-gen-z-brand-connections
- [S28] Dazed solo-gigging guide (Esmé quote). https://www.dazeddigital.com/music/article/70942/1/it-s-an-important-skill-guide-to-solo-gigging-concerts-clubs-alone
- [S29] NME (viagogo paid feature): Dr Jaffee quote; Gen Z "56 per cent" solo festival; 22% "too anxious" to go alone. https://www.nme.com/features/music-features/solo-gig-going-rise-tips-3772014
- [S30] Relix, "Concert Joe" journal of 1,031 shows in a year. https://relix.com/?p=55461
- [S31] Healthline on post-concert depression: 17.1% reported symptoms "all day, nearly every day for 2 weeks" (2020 study). https://healthline.com/health/post-concert-depression
- [S32] Gen Z fandom whitepaper (Live Nation-linked, 2026): "tangible, shareable artefacts, from scrapbooking to collecting ticket stubs". https://www.marketing-interactive.com/from-fandom-to-identity-how-gen-z-is-reshaping-live-content-and-culture
- [S33] Samsung UK survey via MusicRadar: "77%" take videos at gigs; only "31%" of recordings are watched back. https://www.musicradar.com/artists/shows-festivals/unwatched-and-unloved-two-thirds-of-recorded-footage-from-gigs-is-never-played-back
