#!/usr/bin/env bash
# Run the RLS proof against a throwaway Postgres.
#
#   With the Supabase CLI stack running:   DATABASE_URL=postgresql://postgres:postgres@127.0.0.1:54322/postgres scripts/test-rls.sh
#   With nothing but Postgres installed:   scripts/test-rls.sh
#
# In the second mode we boot a temporary cluster and install a minimal shim of the
# pieces of Supabase the migration depends on (roles, auth.users, auth.uid()).
# The shim mirrors Supabase's real definitions of auth.uid().
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if [[ -n "${DATABASE_URL:-}" ]]; then
  psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -f "$ROOT/supabase/tests/rls_test.sql"
  exit 0
fi

PGBIN="$(ls -d /usr/lib/postgresql/*/bin 2>/dev/null | sort -V | tail -1)"
[[ -x "$PGBIN/initdb" ]] || PGBIN="$(dirname "$(command -v initdb)")"
TMP="$(mktemp -d)"
PORT="${PGPORT_TEST:-55432}"
cleanup() { "$PGBIN/pg_ctl" -D "$TMP/data" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$TMP"; }
trap cleanup EXIT

RUN_AS=()
if [[ "$(id -u)" == "0" ]]; then
  id postgres >/dev/null 2>&1 || useradd -r postgres
  chown -R postgres "$TMP"
  RUN_AS=(su postgres -s /bin/bash -c)
  run() { "${RUN_AS[@]}" "$*"; }
else
  run() { bash -c "$*"; }
fi

run "'$PGBIN/initdb' -D '$TMP/data' -U postgres -A trust >/dev/null"
run "'$PGBIN/pg_ctl' -D '$TMP/data' -o '-p $PORT -k $TMP -c listen_addresses=' -l '$TMP/log' start -w >/dev/null"

PSQL=(psql -h "$TMP" -p "$PORT" -U postgres -d postgres -v ON_ERROR_STOP=1 -q)

"${PSQL[@]}" <<'SQL'
-- Minimal Supabase shim
create role anon nologin noinherit;
create role authenticated nologin noinherit;
create role service_role nologin noinherit bypassrls;
create schema auth;
grant usage on schema auth to anon, authenticated, service_role;
create table auth.users (id uuid primary key, raw_user_meta_data jsonb default '{}'::jsonb);
create function auth.uid() returns uuid language sql stable as $$
  select coalesce(
    nullif(current_setting('request.jwt.claim.sub', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')
  )::uuid
$$;
grant execute on function auth.uid() to anon, authenticated, service_role;
-- Supabase's default privileges on public
grant usage on schema public to anon, authenticated, service_role;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
SQL

for f in "$ROOT"/supabase/migrations/*.sql; do
  "${PSQL[@]}" -f "$f"
done

"${PSQL[@]}" -t -A -f "$ROOT/supabase/tests/rls_test.sql" 2>&1 | grep -v "^$" | sed 's/^psql:[^ ]* NOTICE:  /  /'

# Real-concurrency check of the pull_changes paging fix (three sessions via dblink). It commits
# data, so it runs only here on the throwaway cluster, and only where dblink ships with the server.
if ls "$PGBIN"/../../../../share/postgresql/*/extension/dblink.control /usr/share/postgresql/*/extension/dblink.control >/dev/null 2>&1; then
  "${PSQL[@]}" -t -A -v conninfo="host=$TMP port=$PORT user=postgres dbname=postgres" \
    -f "$ROOT/supabase/tests/sync_interleave_test.sql" 2>&1 | grep -v "^$" | sed 's/^psql:[^ ]* NOTICE:  /  /'
else
  echo "  (skipped sync_interleave_test.sql: dblink is not installed)"
fi
