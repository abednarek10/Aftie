# Deployments

## aftie-dev (Supabase)
- Project ref: `lplbpdkrrntcyxfhfohq` (us-east-1, Postgres 17). URL: https://lplbpdkrrntcyxfhfohq.supabase.co
- Deployed 2026-12-10 by the lead through the Management API (token stored only as a network secret on the session's `aftie` environment).
- Migrations applied (recorded in `supabase_migrations.schema_migrations`, so the CLI sees them): stage1_core, stage2_catalog_and_ingest, sync_v2, wave_b, wave_b_cron. The cron migration skipped scheduling because pg_cron/pg_net are not enabled yet.
- Verified live: RLS on 27/27 public tables; the full RLS proof (`supabase/tests/rls_test.sql`, 368 assertions) passed against the live database inside a rolled-back transaction, and a deliberate canary failure proved errors surface.
- Edge Functions deployed: `events`, `parse`, `jobs`.
- Live smoke test (temporary user, deleted afterwards): `/events/ping` OK; upcoming search via Ticketmaster OK (found and fixed ticket bundles appearing as shows); past search empty until `SETLISTFM_API_KEY` is set; `parse` returns `unavailable/not_configured` until `ANTHROPIC_API_KEY` is set.
- Auth: Sign in with Apple enabled (client id `com.aftie.app`); email provider disabled; site URL `aftie://`.

### Secrets (names only)
| Secret | Status |
|---|---|
| TICKETMASTER_API_KEY | set (founder) |
| SETLISTFM_API_KEY | missing |
| ANTHROPIC_API_KEY | missing |
| CRON_SECRET + Vault `aftie_jobs_url` / `aftie_cron_secret` | not yet (needed when pg_cron is enabled) |
| APNS_KEY / APNS_KEY_ID / APNS_TEAM_ID | not yet (tour alerts, M12) |

### Redeploy
Functions: `supabase functions deploy events parse jobs --project-ref lplbpdkrrntcyxfhfohq --use-api`. New migrations go through the same Management API path, or `supabase db push` from a machine with a direct database connection.
