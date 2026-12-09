# Aftie

A lifelong home for concert heads. The core object is a **show**, which moves through a lifecycle:

```
GOING (ticket bought) → COUNTDOWN (≤30 days) → DAY-OF → RECAP (rate/caption) → ARCHIVE
```

**Stage 1** (this repo): data model, Sign in with Apple, add-a-show (search + manual), Home, show detail, countdown widget, first-party instrumentation, and offline-first sync.

```
ios/                      SwiftUI app (iOS 17+), generated with XcodeGen
  Packages/AftieKit/      Local Swift package, linked by the app and the widget:
    AftieCore             Foundation-only: ShowDay, lifecycle/countdown, widget snapshot,
                          rating scale, launch timeline, MetricKit shaping
    AftieIngest           Ingestion pipeline (scaffold until M5)
    AftieDesign           Design system: colour + Dynamic Type tokens (.type(_:)), poster,
                          ticket stub, FaderLine/skeletons (no spinners), motion + haptics
  Aftie/App               AppModel (session, lifecycle hooks), AppServices (deferred start),
                          entry point, background refresh
  Aftie/Data              SwiftData models, DTOs, Backend protocol, SupabaseBackend,
                          SyncEngine (outbox), ShowStore (single write path), WidgetBridge
  Aftie/Telemetry         LaunchClock (launch budget), MetricsSubscriber (MetricKit, no SDK)
  Aftie/Features          Auth, Home, AddShow (search + manual), ShowDetail (+ recap editor)
  AftieWidget/            Small + medium countdown widget
  AftieTests/             Lifecycle/countdown, offline-sync and launch-path tests (hosted)
  AftieUITests/           Launch smoke tests against the in-memory FakeBackend
supabase/
  migrations/             Schema + RLS + catalog ingest function
  functions/events/       Edge Function: POST /events/search, POST /events/setlist
  functions/_shared/      Pure setlist.fm mapping logic + tests
  tests/rls_test.sql      The RLS proof
scripts/
  test-rls.sh             Runs the RLS proof (Supabase stack, or bare Postgres via a shim)
  check-no-secrets.sh     Fails on any privileged key in a source tree or built .app
  check-egress.sh         Fails on any network host not in scripts/egress-allowlist.txt
  check-size.sh           Fails if the unsigned Release .app is over 32MB uncompressed
  pick-simulator.sh       Pins CI to iPhone 16 (falls back to any iPhone)
.github/workflows/ci.yml  Backend + AftieKit (swift test) + iOS build/unit/UI tests + size gate
```

## Setup

### Supabase

```bash
supabase link --project-ref <ref>
```

```bash
supabase db push
```

```bash
supabase secrets set SETLISTFM_API_KEY=<your key>
```

```bash
supabase functions deploy events
```

Then in the dashboard: **Authentication → Providers → Apple**: enable it and add the app's bundle id (`com.aftie.app`) under *Client IDs*. Native sign-in uses `signInWithIdToken`, so no Services ID or secret key is needed. Disable email sign-ups.

### iOS

```bash
brew install xcodegen
```

```bash
cd ios && cp Config/Supabase.example.xcconfig Config/Supabase.xcconfig
```

Fill in `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` and `DEVELOPMENT_TEAM`, then:

```bash
cd ios && xcodegen && open Aftie.xcodeproj
```

Before running on a device, register the App Group `group.com.aftie.shared` and enable *Sign in with Apple* for the bundle id in the Apple Developer portal. The project already declares both entitlements.

## Architecture

### Data model
The Postgres tables (`profiles`, `venues`, `artists`, `events`, `event_artists`, `entries`) are mirrored 1:1 in SwiftData. A few additions to the spec, and the reasons for them:

| Addition | Why |
|---|---|
| `created_by` on `venues`/`artists`/`events` | Separates the **shared catalog** (from setlist.fm, `created_by = NULL`, written only by the service role) from **manual entries**, which are private to the person who created them. Without it, one user's "my cousin's band at the barn" would become visible to every user. |
| `analytics_events` | First-party instrumentation. Users can only insert or read their own rows. |
| `events_cache` | The Edge Function's response cache. RLS is on with no policies, so only the service role can touch it. |
| `ingest_setlistfm()` | Executable by the service role only. Upserts search results into the catalog by external id, so the app gets back canonical event ids and only ever writes its own `entries` row. |

Dates are stored as `date` / ISO `yyyy-MM-dd` strings (`ShowDay`), never as `Date`. That way a 9pm show in New York can't slip to "tomorrow" because some device or server is on UTC.

### Privacy by architecture
- **RLS on every table.** `anon` has no grants at all.
- `entries.is_private` defaults to `true`. Nothing in Stage 1 exposes anything publicly.
- Apple sign-in requests `fullName` (kept only as an optional `display_name`) and `email`. Supabase Auth needs the email for the user record, and Apple usually provides a relay address. We never copy it into our own tables.
- Signing out wipes the local SwiftData store and the widget snapshot.
- The widget only receives what it renders: title, venue, city and dates for the next 5 shows.
- Analytics events carry an event name and a couple of enum-valued properties. There are no device ids, IPs, or third-party SDKs.

### Offline-first sync
```
UI change ─► SwiftData (instant) + PendingMutation (same save)
                         │
sync(): push outbox FIFO ─► pull entries ─► merge (unsynced local edits win)
```
- Sync runs on launch, on foreground, after every change, when connectivity returns (`NWPathMonitor`), and in the daily `BGAppRefreshTask`.
- When several edits to the same entry pile up while offline, they coalesce into a single upsert.
- Rejected mutations (RLS/constraint errors) are dead-lettered after 3 attempts so they can't wedge the queue.
- Each session is persisted locally. The app opens straight to cached shows with no network.

### Launch path
Nothing heavy runs before the first frame: launch opens SwiftData and reads one UserDefaults string, so a
returning user sees cached shows immediately. The Supabase client, auth, sync, widget refresh, connectivity,
background refresh and MetricKit all start in `AppModel.startServices()` after the first frame. `LaunchClock`
records process start → first frame → interactive and counts any guarded work that ran too early; the UI
tests fail if that count isn't zero.

### Lifecycle
`ShowLifecycle` (in `AftieCore`) is a set of pure functions. `going` flips to `attended` on the day **after** `ends_on ?? starts_on`, and the client checks for this on launch, on foreground, and in the daily background refresh. With no start time available, the countdown targets **~8pm local** ("doors").

### Widget
After every local change, `WidgetBridge` writes a `WidgetSnapshot` to the App Group and calls `reloadTimelines`. The timeline has hourly entries for 48h plus exact entries at midnight and doors. The snapshot holds the next 5 shows, so the widget rolls over to the next show by itself.

**Live Activities (later):** add an ActivityKit target that reuses `WidgetSnapshot.NextShow` as content state and `CountdownDisplay` for copy. The extension point is already marked in `AftieWidgetBundle`.

## Acceptance criteria

| Criterion | How it's met | Verified |
|---|---|---|
| Install → first show in <30s | Sign-in screen = one line + Apple button; after the first sync a brand-new user gets the Add sheet automatically with the field focused; search is debounced at 280ms; tap a result to add it. Manual entry is 4 fields and works offline. | Needs a timed run on a device |
| Widget updates within one refresh cycle | `reloadTimelines(ofKind:)` after every save (not budgeted while foregrounded) | Needs a device |
| Airplane mode | Session restored locally; SwiftData cache; outbox; sync on reconnect | `OfflineSyncTests` (runs in CI on a simulator) |
| Can't read another user's entries | RLS + `supabase/tests/rls_test.sql` (32 assertions, including writes, forged ownership, private catalog rows, anon) | ✅ Passes locally on Postgres 16; a mutation check (loosening the select policy) makes it fail |
| Zero API keys in the binary | The setlist.fm key exists only in Edge Function secrets. `check-no-secrets.sh` scans source and the built `.app` (CI) for secret/service_role keys and privileged JWTs | ✅ Source scan clean; binary scan runs in CI |

## Tests

```bash
scripts/test-rls.sh
```

```bash
node --experimental-strip-types --test supabase/functions/_shared/setlistfm_test.ts
```

```bash
scripts/check-no-secrets.sh .
```

```bash
swift test --package-path ios/Packages/AftieKit
```

```bash
scripts/check-egress.sh
```

iOS tests: run ⌘U in Xcode (unit and UI tests), or let the CI `ios` job handle it. The UI tests launch the
app with `-uiTesting -fakeBackend -seed:returning`, which (in Debug builds only) swaps Supabase for the
in-memory `FakeBackend` and seeds a returning user, so they need no network or Apple ID. Use the same
arguments in the scheme to demo the app without a backend.
