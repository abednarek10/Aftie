-- Aftie · Stage 2: catalog depth, provenance, follows/alerts, settings, photos, aggregates.
-- Spec and rationale: docs/architecture/DATA_MODEL.md. Every column below is justified there.
--
-- ADDITIVE ONLY. Stage 1 clients must keep working unchanged:
--   * no column is dropped, renamed or retyped; every new column is nullable or has a default;
--   * Stage 1 writes (manual venues/artists/events upserted on id, entries upserted on
--     (user_id,event_id), profiles update, analytics insert) keep their exact shape;
--   * external_ids values stay strings (the Stage 1 client decodes [String: String?]);
--   * ingest_setlistfm keeps its signature and return shape.
--
-- Privacy rules encoded here:
--   * RLS on every new table. anon has no grants on anything.
--   * Service-role-only tables have RLS on, no policies, and no grants to authenticated.
--   * Import candidates / import sessions are NOT here: they stay on the device (DATA_MODEL §7).
--   * Photos: only an opaque PHCloudIdentifier string per attached photo. No pixels, EXIF,
--     location or capture time ever reach the server.
--   * Aggregates: opt-in only, recomputed from scratch per cycle, k >= 50 enforced by a CHECK.

-- ---------------------------------------------------------------------------
-- Types
-- ---------------------------------------------------------------------------
create type public.catalog_source    as enum ('user', 'setlistfm', 'ticketmaster', 'musicbrainz', 'wikidata', 'jambase', 'seatgeek', 'consensus');
create type public.event_status      as enum ('scheduled', 'postponed', 'rescheduled', 'cancelled');
create type public.series_kind       as enum ('tour', 'festival', 'residency');
create type public.follow_source     as enum ('seen', 'apple_music', 'manual');
create type public.catalog_entity    as enum ('artist', 'venue', 'event', 'series');
create type public.notification_kind as enum ('tour_alert');
create type public.push_environment  as enum ('sandbox', 'production');
create type public.aggregate_metric  as enum ('event_attendance', 'event_avg_rating', 'artist_attendance_year', 'venue_avg_rating_year');
create type public.entry_origin      as enum ('search', 'manual', 'share', 'photos', 'calendar', 'setlistfm', 'csv', 'siri');
create type public.notification_status as enum ('queued', 'sent', 'failed');
create type public.sync_entity       as enum ('entry', 'venue', 'artist', 'event', 'series', 'performance', 'artist_follow', 'entry_photo');

create schema if not exists extensions;
create extension if not exists pg_trgm with schema extensions;

-- ---------------------------------------------------------------------------
-- external_ids registry: known keys only, string (or null) values only.
-- Stage 1 clients decode external_ids as [String: String?], so a number or object would
-- break them; an unknown key is a provenance leak we can't explain. 'tour' is the Stage 1
-- legacy key (superseded by events.series_id, kept for old clients).
-- ---------------------------------------------------------------------------
create or replace function public.external_ids_valid(ids jsonb) returns boolean
language sql immutable set search_path = '' as $$
  select jsonb_typeof(ids) = 'object'
     and not exists (
       select 1 from jsonb_each(ids) as kv(k, v)
       where kv.k not in ('mbid', 'setlistfm', 'ticketmaster', 'wikidata', 'jambase', 'seatgeek', 'apple_music', 'tour')
          or jsonb_typeof(kv.v) not in ('string', 'null')
          or coalesce(char_length(kv.v #>> '{}'), 0) > 200
     )
$$;

alter table public.venues  add constraint venues_external_ids_valid  check (public.external_ids_valid(external_ids));
alter table public.artists add constraint artists_external_ids_valid check (public.external_ids_valid(external_ids));
alter table public.events  add constraint events_external_ids_valid  check (public.external_ids_valid(external_ids));

-- ---------------------------------------------------------------------------
-- Provenance on every catalog fact: source (origin of the row's core facts) + fetched_at
-- (last confirmed against that or any licensed source). Private rows are always 'user'.
-- ---------------------------------------------------------------------------
alter table public.venues
  add column timezone   text check (timezone is null or timezone ~ '^[A-Za-z_]+(/[A-Za-z0-9_+\-]+){0,2}$'),
  add column source     public.catalog_source not null default 'user',
  add column fetched_at timestamptz;

alter table public.artists
  add column source          public.catalog_source not null default 'user',
  add column fetched_at      timestamptz,
  add column tour_checked_at timestamptz; -- tour-refresh round-robin cursor (service role)

-- Stage 1 shared rows all came from setlist.fm.
update public.venues  set source = 'setlistfm', fetched_at = created_at where created_by is null;
update public.artists set source = 'setlistfm', fetched_at = created_at where created_by is null;

alter table public.venues  add constraint venues_source_matches_owner  check ((created_by is null) = (source <> 'user'));
alter table public.artists add constraint artists_source_matches_owner check ((created_by is null) = (source <> 'user'));

-- ---------------------------------------------------------------------------
-- event_series: tours, festival series (Glastonbury across years) and residencies/runs.
-- ---------------------------------------------------------------------------
create table public.event_series (
  id            uuid primary key default gen_random_uuid(),
  kind          public.series_kind not null,
  name          text not null check (char_length(name) between 1 and 200),
  artist_id     uuid references public.artists (id) on delete set null, -- tours/residencies: the touring artist
  external_ids  jsonb not null default '{}'::jsonb check (public.external_ids_valid(external_ids)),
  source        public.catalog_source not null default 'user',
  fetched_at    timestamptz,
  created_by    uuid references auth.users (id) on delete cascade, -- NULL = shared catalog
  created_at    timestamptz not null default now(),
  constraint event_series_source_matches_owner check ((created_by is null) = (source <> 'user'))
);

-- ---------------------------------------------------------------------------
-- events: times, status, series, link-out, hot-linked image, provenance.
-- starts_on stays the canonical local ShowDay; starts_at/doors_at are absolute instants.
-- ---------------------------------------------------------------------------
alter table public.events
  add column starts_at  timestamptz,
  add column doors_at   timestamptz,
  add column status     public.event_status not null default 'scheduled',
  add column series_id  uuid references public.event_series (id) on delete set null,
  add column ticket_url text check (ticket_url is null or (ticket_url ~ '^https://' and char_length(ticket_url) <= 1000)),
  add column image_url  text check (image_url  is null or (image_url  ~ '^https://' and char_length(image_url)  <= 1000)),
  add column source     public.catalog_source not null default 'user',
  add column fetched_at timestamptz;

update public.events set source = 'setlistfm', fetched_at = created_at where created_by is null;

alter table public.events
  add constraint events_source_matches_owner check ((created_by is null) = (source <> 'user')),
  add constraint events_doors_before_start   check (doors_at is null or starts_at is null or doors_at <= starts_at),
  -- an instant more than a day away from the local date is a parsing bug, not a fact
  add constraint events_starts_at_near_day   check (starts_at is null or
      (starts_at at time zone 'UTC')::date between starts_on - 1 and coalesce(ends_on, starts_on) + 1);

-- ---------------------------------------------------------------------------
-- performances: per-day lineups and set times (festival stages; openers at a show).
-- Shared rows come from a licensed source or set-time consensus; private rows are one user's
-- parsed timetable (created_by = user) and never visible to anyone else.
-- ---------------------------------------------------------------------------
create table public.performances (
  id          uuid primary key default gen_random_uuid(),
  event_id    uuid not null references public.events (id) on delete cascade,
  artist_id   uuid not null references public.artists (id) on delete cascade,
  day         date not null,          -- festival day (a 01:30 set belongs to the previous day)
  stage       text check (char_length(stage) between 1 and 80),
  starts_at   timestamptz,            -- null = on the day's lineup, time not yet known
  ends_at     timestamptz,
  source      public.catalog_source not null default 'user',
  fetched_at  timestamptz,
  created_by  uuid references auth.users (id) on delete cascade,
  created_at  timestamptz not null default now(),
  constraint performances_times_ordered    check (ends_at is null or starts_at is null or ends_at > starts_at),
  constraint performances_source_matches_owner check ((created_by is null) = (source <> 'user'))
);

-- SECURITY INVOKER on purpose: the lookup is subject to the caller's RLS, so an error
-- can never reveal the dates of an event the caller cannot see.
create or replace function public.performances_before_write() returns trigger
language plpgsql set search_path = '' as $$
declare s date; e date;
begin
  new.event_id  := public.resolve_catalog_id('event', new.event_id);
  new.artist_id := public.resolve_catalog_id('artist', new.artist_id);
  select ev.starts_on, coalesce(ev.ends_on, ev.starts_on) into s, e from public.events ev where ev.id = new.event_id;
  if new.day < s or new.day > e then
    raise exception 'performance day % is outside the event (% .. %)', new.day, s, e;
  end if;
  return new;
end $$;

-- ---------------------------------------------------------------------------
-- entries: festival planning + recap timestamp
-- ---------------------------------------------------------------------------
alter table public.entries
  add column sets_planned uuid[] not null default '{}',  -- artist ids the user means to catch (clash planner)
  add column recapped_at  timestamptz,                   -- first time a rating or caption was saved (north-star metric)
  add column added_via    public.entry_origin;           -- how the show got here; null = Stage 1 / unknown

-- sets_seen (Stage 1) is defined as artist ids, same as sets_planned.
alter table public.entries
  add constraint entries_sets_bounded check (cardinality(sets_seen) <= 500 and cardinality(sets_planned) <= 500);

update public.entries set recapped_at = updated_at where rating is not null or nullif(caption, '') is not null;

create or replace function public.entries_track_recap() returns trigger
language plpgsql as $$
begin
  if new.rating is null and nullif(new.caption, '') is null then
    new.recapped_at := null;
  elsif current_user in ('authenticated', 'anon') then
    -- clients never set it: first recap is stamped by the server and then frozen
    new.recapped_at := case when tg_op = 'UPDATE' and old.recapped_at is not null then old.recapped_at else now() end;
  else
    -- server-side paths (catalog merge) may carry an earlier recap time across
    new.recapped_at := coalesce(new.recapped_at, case when tg_op = 'UPDATE' then old.recapped_at end, now());
  end if;
  return new;
end $$;

create trigger entries_track_recap before insert or update on public.entries
  for each row execute function public.entries_track_recap();

-- ---------------------------------------------------------------------------
-- Catalog dedupe: redirect log. Merged-away ids resolve to the survivor forever, so a
-- Stage 1 client's offline outbox that still references a loser id keeps working.
-- ---------------------------------------------------------------------------
create table public.catalog_redirects (
  kind       public.catalog_entity not null,
  from_id    uuid not null,
  to_id      uuid not null,
  reason     text not null default 'duplicate' check (reason in ('duplicate', 'source_merge', 'mbid_merge', 'manual_review')),
  merged_at  timestamptz not null default now(),
  primary key (kind, from_id),
  constraint catalog_redirects_not_self check (from_id <> to_id)
);

create or replace function public.resolve_catalog_id(p_kind public.catalog_entity, p_id uuid) returns uuid
language sql stable security definer set search_path = '' as $$
  select coalesce((select r.to_id from public.catalog_redirects r where r.kind = p_kind and r.from_id = p_id), p_id)
$$;

create or replace function public.resolve_artist_ids(ids uuid[]) returns uuid[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(distinct public.resolve_catalog_id('artist', i)), '{}') from unnest(ids) as i
$$;

create or replace function public.entries_follow_redirects() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.event_id := public.resolve_catalog_id('event', new.event_id);
  if exists (select 1 from public.catalog_redirects r
             where r.kind = 'artist' and (r.from_id = any(new.sets_seen) or r.from_id = any(new.sets_planned))) then
    new.sets_seen    := public.resolve_artist_ids(new.sets_seen);
    new.sets_planned := public.resolve_artist_ids(new.sets_planned);
  end if;
  return new;
end $$;

create trigger entries_follow_redirects before insert or update of event_id, sets_seen, sets_planned on public.entries
  for each row execute function public.entries_follow_redirects();

-- ---------------------------------------------------------------------------
-- user_settings: one row per user. Consent as data.
-- ---------------------------------------------------------------------------
create table public.user_settings (
  user_id              uuid primary key default auth.uid() references auth.users (id) on delete cascade,
  aggregate_opt_in     boolean not null default false,
  aggregate_opt_in_at  timestamptz,  -- server-stamped; proves when consent was given
  home_city            text check (char_length(home_city) between 1 and 120),
  -- coarse by type: one decimal place (~11 km). Precise coordinates cannot be stored.
  home_lat             numeric(3,1) check (home_lat between -90 and 90),
  home_lng             numeric(4,1) check (home_lng between -180 and 180),
  notify_tour_alerts   boolean not null default false, -- server push; opt-in
  notify_recap_prompt  boolean not null default true,  -- local notification
  notify_on_this_day   boolean not null default true,  -- local notification
  notify_set_times     boolean not null default true,  -- local notification
  updated_at           timestamptz not null default now(),
  constraint user_settings_home_pair check ((home_lat is null) = (home_lng is null))
);

create or replace function public.user_settings_stamp() returns trigger
language plpgsql as $$
begin
  if new.aggregate_opt_in then
    if tg_op = 'INSERT' or not old.aggregate_opt_in then
      new.aggregate_opt_in_at := now();
    else
      new.aggregate_opt_in_at := old.aggregate_opt_in_at;
    end if;
  else
    new.aggregate_opt_in_at := null;
  end if;
  new.updated_at := now();
  return new;
end $$;

create trigger user_settings_stamp before insert or update on public.user_settings
  for each row execute function public.user_settings_stamp();

create or replace function public.user_settings_pin_owner() returns trigger
language plpgsql as $$
begin
  if new.user_id <> old.user_id then raise exception 'user_id is immutable'; end if;
  return new;
end $$;

create trigger user_settings_pin_owner before update on public.user_settings
  for each row execute function public.user_settings_pin_owner();

-- Every profile gets default settings (and existing Stage 1 users are backfilled).
create or replace function public.handle_new_profile() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.user_settings (user_id) values (new.id) on conflict (user_id) do nothing;
  return new;
end $$;

create trigger on_profile_created after insert on public.profiles
  for each row execute function public.handle_new_profile();

insert into public.user_settings (user_id) select id from public.profiles on conflict (user_id) do nothing;

-- ---------------------------------------------------------------------------
-- artist_follows: per-artist tour alerts. Server-side only because the artist-centric
-- refresh fans out inside Postgres. Derived follows exist only while alerts are on.
-- ---------------------------------------------------------------------------
create table public.artist_follows (
  user_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  artist_id   uuid not null references public.artists (id) on delete cascade,
  source      public.follow_source not null default 'manual',
  alerts      boolean not null default true, -- per-artist mute without losing the follow
  created_at  timestamptz not null default now(),
  primary key (user_id, artist_id)
);

create or replace function public.artist_follows_follow_redirects() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.artist_id := public.resolve_catalog_id('artist', new.artist_id);
  return new;
end $$;

create trigger artist_follows_follow_redirects before insert or update of artist_id on public.artist_follows
  for each row execute function public.artist_follows_follow_redirects();

create trigger artist_follows_pin_owner before update on public.artist_follows
  for each row execute function public.user_settings_pin_owner();

-- ---------------------------------------------------------------------------
-- push_tokens: APNs tokens, only while tour alerts are on.
-- ---------------------------------------------------------------------------
create table public.push_tokens (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null default auth.uid() references auth.users (id) on delete cascade,
  token         text not null check (token ~ '^[0-9a-f]{64,200}$'),
  environment   public.push_environment not null default 'production',
  created_at    timestamptz not null default now(),
  last_seen_at  timestamptz not null default now(),
  constraint push_tokens_user_token_unique unique (user_id, token)
);

create trigger push_tokens_pin_owner before update on public.push_tokens
  for each row execute function public.user_settings_pin_owner();

-- Tour alerts off => tokens and derived follows go (minimum collection). Manual follows stay.
create or replace function public.user_settings_alerts_off() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if old.notify_tour_alerts and not new.notify_tour_alerts then
    delete from public.push_tokens where user_id = new.user_id;
    delete from public.artist_follows where user_id = new.user_id and source <> 'manual';
  end if;
  return new;
end $$;

create trigger user_settings_alerts_off after update of notify_tour_alerts on public.user_settings
  for each row execute function public.user_settings_alerts_off();

-- A device signed into a new account must stop receiving the old account's alerts.
create or replace function public.register_push_token(p_token text, p_environment public.push_environment default 'production')
returns void language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'not signed in' using errcode = '42501'; end if;
  if not exists (select 1 from public.user_settings s where s.user_id = uid and s.notify_tour_alerts) then
    raise exception 'tour alerts are off; no push token is stored' using errcode = '42501';
  end if;
  delete from public.push_tokens where token = lower(p_token) and user_id <> uid;
  insert into public.push_tokens (user_id, token, environment) values (uid, lower(p_token), p_environment)
  on conflict (user_id, token) do update set last_seen_at = now(), environment = excluded.environment;
end $$;

-- ---------------------------------------------------------------------------
-- notifications_outbox: queued server pushes. Written only by the service role.
-- ---------------------------------------------------------------------------
create table public.notifications_outbox (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references auth.users (id) on delete cascade,
  kind        public.notification_kind not null,
  event_id    uuid not null references public.events (id) on delete cascade,
  artist_id   uuid references public.artists (id) on delete set null,
  status      public.notification_status not null default 'queued',
  created_at  timestamptz not null default now(),
  sent_at     timestamptz,
  constraint notifications_outbox_once unique (user_id, kind, event_id)
);

-- ---------------------------------------------------------------------------
-- entry_photos: which photos belong to which show. PHCloudIdentifier string only, so the
-- attachment survives a device swap. Never pixels, EXIF, location or capture time.
-- ---------------------------------------------------------------------------
create table public.entry_photos (
  id                uuid primary key default gen_random_uuid(),
  user_id           uuid not null default auth.uid() references auth.users (id) on delete cascade,
  entry_id          uuid not null references public.entries (id) on delete cascade,
  cloud_identifier  text not null check (char_length(cloud_identifier) between 1 and 255),
  position          smallint not null default 0 check (position between 0 and 49),
  created_at        timestamptz not null default now(),
  constraint entry_photos_unique unique (entry_id, cloud_identifier)
);

create trigger entry_photos_pin_owner before update on public.entry_photos
  for each row execute function public.user_settings_pin_owner();

-- ---------------------------------------------------------------------------
-- parse_quota: per-user daily cap on server-side (Claude) parse fallbacks. Service role only.
-- ---------------------------------------------------------------------------
create table public.parse_quota (
  user_id  uuid not null references auth.users (id) on delete cascade,
  day      date not null default current_date,
  count    integer not null default 0 check (count >= 0),
  primary key (user_id, day)
);

-- ---------------------------------------------------------------------------
-- Sync v2 support (ARCHITECTURE §5.2): a server-assigned row_version on every synced
-- table (one global sequence) and tombstones for deletes of user-owned rows.
-- Clients never set row_version: a trigger stamps it on every insert and update.
-- ---------------------------------------------------------------------------
create sequence public.row_version_seq;

create or replace function public.bump_row_version() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.row_version := nextval('public.row_version_seq');
  return new;
end $$;

do $$
declare t text;
begin
  foreach t in array array['profiles', 'venues', 'artists', 'events', 'event_series', 'performances',
                           'entries', 'user_settings', 'artist_follows', 'entry_photos'] loop
    -- existing rows get distinct versions now (evaluated as the migration owner)
    execute format('alter table public.%I add column row_version bigint not null default nextval(''public.row_version_seq'')', t);
    execute format('alter table public.%I alter column row_version set default 0', t);
    execute format('create trigger %I before insert or update on public.%I for each row execute function public.bump_row_version()',
                   t || '_row_version', t);
  end loop;
end $$;

-- A lineup change is a change to its event (pull returns events with their lineup).
create or replace function public.event_artists_touch_event() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.events set row_version = 0 where id = coalesce(new.event_id, old.event_id);
  return null;
end $$;

create trigger event_artists_touch_event after insert or update or delete on public.event_artists
  for each row execute function public.event_artists_touch_event();

-- No FK to auth.users: a tombstone must never block an account deletion. Rows for a
-- deleted account are never written (checked in the trigger) and all rows expire at 90 days.
create table public.sync_tombstones (
  user_id      uuid not null,
  entity       public.sync_entity not null,
  row_id       uuid not null,
  row_version  bigint not null,
  deleted_at   timestamptz not null default now(),
  primary key (user_id, entity, row_id)
);

-- tg_argv: entity, owner column, id column
create or replace function public.write_tombstone() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  rec jsonb := to_jsonb(old);
  owner uuid := (rec ->> tg_argv[1])::uuid;
begin
  if owner is null then return old; end if;                                         -- shared catalog: redirects cover merges
  if not exists (select 1 from auth.users u where u.id = owner) then return old; end if; -- account deletion: leave nothing
  insert into public.sync_tombstones (user_id, entity, row_id, row_version)
  values (owner, tg_argv[0]::public.sync_entity, (rec ->> tg_argv[2])::uuid, nextval('public.row_version_seq'))
  on conflict (user_id, entity, row_id) do update set row_version = excluded.row_version, deleted_at = now();
  return old;
end $$;

-- Delete means delete: an account's tombstones go with it.
create or replace function public.purge_user_tombstones() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.sync_tombstones where user_id = old.id;
  return old;
end $$;

create trigger on_auth_user_deleted after delete on auth.users
  for each row execute function public.purge_user_tombstones();

create trigger entries_tombstone        after delete on public.entries        for each row execute function public.write_tombstone('entry', 'user_id', 'id');
create trigger venues_tombstone         after delete on public.venues         for each row execute function public.write_tombstone('venue', 'created_by', 'id');
create trigger artists_tombstone        after delete on public.artists        for each row execute function public.write_tombstone('artist', 'created_by', 'id');
create trigger events_tombstone         after delete on public.events         for each row execute function public.write_tombstone('event', 'created_by', 'id');
create trigger event_series_tombstone   after delete on public.event_series   for each row execute function public.write_tombstone('series', 'created_by', 'id');
create trigger performances_tombstone   after delete on public.performances   for each row execute function public.write_tombstone('performance', 'created_by', 'id');
create trigger artist_follows_tombstone after delete on public.artist_follows for each row execute function public.write_tombstone('artist_follow', 'user_id', 'artist_id');
create trigger entry_photos_tombstone   after delete on public.entry_photos   for each row execute function public.write_tombstone('entry_photo', 'user_id', 'id');

-- ---------------------------------------------------------------------------
-- Operational tables for the Edge Functions (ARCHITECTURE §4.4, §4.6, §7.4)
-- ---------------------------------------------------------------------------
-- Per-user token buckets. Unlogged: losing them in a crash only resets rate limits.
create unlogged table public.rate_buckets (
  user_id      uuid not null references auth.users (id) on delete cascade,
  route        text not null check (route in ('search', 'resolve', 'resolve-url', 'import/setlistfm', 'parse', 'artist-upcoming')),
  tokens       real not null check (tokens >= 0),
  refilled_at  timestamptz not null default now(),
  primary key (user_id, route)
);

-- Global upstream API budgets (TM ~5k/day, setlist.fm, MusicBrainz 1 rps).
create table public.upstream_budget (
  source        public.catalog_source not null,
  window_kind   text not null check (window_kind in ('minute', 'day')),
  window_start  timestamptz not null,
  used          integer not null default 0 check (used >= 0),
  primary key (source, window_kind)
);

-- MetricKit diagnostics. Deliberately NO user id: crashes are a product-quality signal,
-- never tied to a person. Insert-only for clients; nobody but the service role reads.
create table public.client_diagnostics (
  id            uuid primary key default gen_random_uuid(),
  app_version   text not null check (app_version ~ '^[0-9]+(\.[0-9]+){0,3}( \([0-9]+\))?$'),
  os_version    text not null check (os_version ~ '^[0-9]+(\.[0-9]+){0,2}$'),
  device_class  text not null check (device_class in ('iphone', 'ipad', 'mac', 'other')),
  kind          text not null check (kind in ('crash', 'hang', 'cpu', 'disk', 'launch', 'store_recovered')),
  signature     text check (char_length(signature) <= 200),
  payload       jsonb not null default '{}'::jsonb check (pg_column_size(payload) <= 16384),
  created_at    timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Aggregate (opt-in, k-anonymous) pipeline
-- ---------------------------------------------------------------------------
create table public.aggregate_cycles (
  id            uuid primary key default gen_random_uuid(),
  k_threshold   integer not null check (k_threshold >= 50),
  started_at    timestamptz not null default now(),
  completed_at  timestamptz
);

-- Which users fed which cycle. Lets a user see it, and lets delete/opt-out be audited.
create table public.aggregate_contributions (
  cycle_id  uuid not null references public.aggregate_cycles (id) on delete cascade,
  user_id   uuid not null references auth.users (id) on delete cascade,
  primary key (cycle_id, user_id)
);

-- Published cells. No user column exists. contributors >= 50 is a hard constraint.
create table public.aggregate_cells (
  id            uuid primary key default gen_random_uuid(),
  cycle_id      uuid not null references public.aggregate_cycles (id) on delete cascade,
  metric        public.aggregate_metric not null,
  event_id      uuid references public.events (id) on delete cascade,
  artist_id     uuid references public.artists (id) on delete cascade,
  venue_id      uuid references public.venues (id) on delete cascade,
  year          smallint check (year between 1900 and 2200),
  value         numeric(10,1) not null,
  contributors  integer not null check (contributors >= 50 and contributors % 10 = 0), -- k-anonymity, bucketed
  constraint aggregate_cells_one_subject check (num_nonnulls(event_id, artist_id, venue_id) = 1)
);

-- ---------------------------------------------------------------------------
-- Indexes
-- ---------------------------------------------------------------------------
create unique index artists_ticketmaster_key on public.artists ((external_ids->>'ticketmaster')) where created_by is null and external_ids ? 'ticketmaster';
create unique index venues_ticketmaster_key  on public.venues  ((external_ids->>'ticketmaster')) where created_by is null and external_ids ? 'ticketmaster';
create unique index events_ticketmaster_key  on public.events  ((external_ids->>'ticketmaster')) where created_by is null and external_ids ? 'ticketmaster';
create unique index venues_mbid_key          on public.venues  ((external_ids->>'mbid'))         where created_by is null and external_ids ? 'mbid';
create unique index artists_wikidata_key     on public.artists ((external_ids->>'wikidata'))     where created_by is null and external_ids ? 'wikidata';
create unique index event_series_wikidata_key on public.event_series ((external_ids->>'wikidata')) where created_by is null and external_ids ? 'wikidata';
create unique index event_series_tour_key    on public.event_series (artist_id, lower(name))     where kind = 'tour' and created_by is null;
create index venues_shared_name_idx          on public.venues (lower(name)) where created_by is null;
create index events_venue_day_idx            on public.events (venue_id, starts_on);
create index events_series_idx               on public.events (series_id);
create index events_shared_source_day_idx    on public.events (source, starts_on) where created_by is null;
create index event_series_created_by_idx     on public.event_series (created_by);
create index event_series_artist_idx         on public.event_series (artist_id);
create unique index performances_shared_key  on public.performances (event_id, artist_id, day, coalesce(stage, '')) where created_by is null;
create unique index performances_private_key on public.performances (created_by, event_id, artist_id, day, coalesce(stage, '')) where created_by is not null;
create index performances_artist_idx         on public.performances (artist_id);
create index performances_created_by_idx     on public.performances (created_by);
create index catalog_redirects_to_idx        on public.catalog_redirects (kind, to_id);
create index artist_follows_artist_idx       on public.artist_follows (artist_id) where alerts;
create index push_tokens_token_idx           on public.push_tokens (token);
create index notifications_outbox_queued_idx on public.notifications_outbox (created_at) where status = 'queued';
create index notifications_outbox_event_idx  on public.notifications_outbox (event_id);
create index entry_photos_user_idx           on public.entry_photos (user_id);
create index aggregate_cells_cycle_idx       on public.aggregate_cells (cycle_id, metric);
create index aggregate_cells_event_idx       on public.aggregate_cells (event_id);
create index aggregate_cells_artist_idx      on public.aggregate_cells (artist_id);
create index aggregate_cells_venue_idx       on public.aggregate_cells (venue_id);
create index aggregate_contributions_user_idx on public.aggregate_contributions (user_id);
create index artists_name_trgm_idx           on public.artists using gin (lower(name) extensions.gin_trgm_ops) where created_by is null;
create index venues_name_trgm_idx            on public.venues  using gin (lower(name) extensions.gin_trgm_ops) where created_by is null;
create index artists_tour_checked_idx        on public.artists (tour_checked_at nulls first) where created_by is null and external_ids ? 'ticketmaster';
create index entries_user_version_idx        on public.entries (user_id, row_version);
create index events_version_idx              on public.events (row_version);
create index venues_version_idx              on public.venues (row_version);
create index artists_version_idx             on public.artists (row_version);
create index event_series_version_idx        on public.event_series (row_version);
create index performances_event_version_idx  on public.performances (event_id, row_version);
create index artist_follows_user_version_idx on public.artist_follows (user_id, row_version);
create index entry_photos_user_version_idx   on public.entry_photos (user_id, row_version);
create index sync_tombstones_user_version_idx on public.sync_tombstones (user_id, row_version);
create index sync_tombstones_deleted_idx     on public.sync_tombstones (deleted_at);

create trigger performances_before_write before insert or update of event_id, artist_id, day on public.performances
  for each row execute function public.performances_before_write();

-- ---------------------------------------------------------------------------
-- Row Level Security
-- ---------------------------------------------------------------------------
alter table public.event_series            enable row level security;
alter table public.performances            enable row level security;
alter table public.catalog_redirects       enable row level security;
alter table public.user_settings           enable row level security;
alter table public.artist_follows          enable row level security;
alter table public.push_tokens             enable row level security;
alter table public.notifications_outbox    enable row level security;
alter table public.entry_photos            enable row level security;
alter table public.parse_quota             enable row level security;
alter table public.aggregate_cycles        enable row level security;
alter table public.aggregate_contributions enable row level security;
alter table public.aggregate_cells         enable row level security;
alter table public.sync_tombstones         enable row level security;
alter table public.rate_buckets            enable row level security;
alter table public.upstream_budget         enable row level security;
alter table public.client_diagnostics      enable row level security;

revoke all on all tables in schema public from anon;

-- Read-only for signed-in users (service role writes).
revoke insert, update, delete, truncate on public.catalog_redirects, public.notifications_outbox,
  public.aggregate_contributions, public.aggregate_cells, public.sync_tombstones from authenticated;
-- Service role only.
revoke all on public.parse_quota, public.aggregate_cycles, public.rate_buckets, public.upstream_budget from authenticated;
-- Insert-only for clients.
revoke all on public.client_diagnostics from authenticated;
grant insert on public.client_diagnostics to authenticated;
revoke all on sequence public.row_version_seq from public, anon, authenticated;

-- event_series: same shape as the other catalog tables.
create policy event_series_select on public.event_series for select to authenticated
  using (created_by is null or created_by = (select auth.uid()));
create policy event_series_insert on public.event_series for insert to authenticated with check (
  created_by = (select auth.uid())
  and (artist_id is null or exists (select 1 from public.artists a where a.id = artist_id))
);
create policy event_series_update on public.event_series for update to authenticated
  using (created_by = (select auth.uid()))
  with check (created_by = (select auth.uid()) and (artist_id is null or exists (select 1 from public.artists a where a.id = artist_id)));
create policy event_series_delete on public.event_series for delete to authenticated using (created_by = (select auth.uid()));

-- events: Stage 1 policies, extended so a private event can only point at a series you can see.
drop policy events_insert on public.events;
drop policy events_update on public.events;
create policy events_insert on public.events for insert to authenticated with check (
  created_by = (select auth.uid())
  and (venue_id  is null or exists (select 1 from public.venues v where v.id = venue_id))
  and (series_id is null or exists (select 1 from public.event_series s where s.id = series_id))
);
create policy events_update on public.events for update to authenticated using (created_by = (select auth.uid())) with check (
  created_by = (select auth.uid())
  and (venue_id  is null or exists (select 1 from public.venues v where v.id = venue_id))
  and (series_id is null or exists (select 1 from public.event_series s where s.id = series_id))
);

-- performances: shared rows readable by all signed-in users; private rows only by their author.
create policy performances_select on public.performances for select to authenticated using (
  (created_by is null or created_by = (select auth.uid()))
  and exists (select 1 from public.events e where e.id = event_id)
);
create policy performances_insert on public.performances for insert to authenticated with check (
  created_by = (select auth.uid())
  and exists (select 1 from public.events e where e.id = event_id)
  and exists (select 1 from public.artists a where a.id = artist_id)
);
create policy performances_update on public.performances for update to authenticated
  using (created_by = (select auth.uid()))
  with check (
    created_by = (select auth.uid())
    and exists (select 1 from public.events e where e.id = event_id)
    and exists (select 1 from public.artists a where a.id = artist_id)
  );
create policy performances_delete on public.performances for delete to authenticated using (created_by = (select auth.uid()));

-- catalog_redirects: shared-catalog facts only; readable so clients can remap stale ids.
create policy catalog_redirects_select on public.catalog_redirects for select to authenticated using (true);

-- user_settings: own row only. No delete (it goes with the account).
create policy user_settings_select on public.user_settings for select to authenticated using (user_id = (select auth.uid()));
create policy user_settings_insert on public.user_settings for insert to authenticated with check (user_id = (select auth.uid()));
create policy user_settings_update on public.user_settings for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- artist_follows: own rows, shared-catalog artists only (the refresh needs catalog ids);
-- derived follows ('seen', 'apple_music') only while tour alerts are on.
create policy artist_follows_select on public.artist_follows for select to authenticated using (user_id = (select auth.uid()));
create policy artist_follows_insert on public.artist_follows for insert to authenticated with check (
  user_id = (select auth.uid())
  and exists (select 1 from public.artists a where a.id = artist_id and a.created_by is null)
  and (source = 'manual' or exists (select 1 from public.user_settings s where s.user_id = (select auth.uid()) and s.notify_tour_alerts))
);
create policy artist_follows_update on public.artist_follows for update to authenticated
  using (user_id = (select auth.uid()))
  with check (
    user_id = (select auth.uid())
    and exists (select 1 from public.artists a where a.id = artist_id and a.created_by is null)
    and (source = 'manual' or exists (select 1 from public.user_settings s where s.user_id = (select auth.uid()) and s.notify_tour_alerts))
  );
create policy artist_follows_delete on public.artist_follows for delete to authenticated using (user_id = (select auth.uid()));

-- push_tokens: own rows, only while tour alerts are on.
create policy push_tokens_select on public.push_tokens for select to authenticated using (user_id = (select auth.uid()));
create policy push_tokens_insert on public.push_tokens for insert to authenticated with check (
  user_id = (select auth.uid())
  and exists (select 1 from public.user_settings s where s.user_id = (select auth.uid()) and s.notify_tour_alerts)
);
create policy push_tokens_update on public.push_tokens for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy push_tokens_delete on public.push_tokens for delete to authenticated using (user_id = (select auth.uid()));

-- notifications_outbox: read own (transparency/export); service role writes.
create policy notifications_outbox_select on public.notifications_outbox for select to authenticated using (user_id = (select auth.uid()));

-- entry_photos: own rows, attached only to your own entries.
create policy entry_photos_select on public.entry_photos for select to authenticated using (user_id = (select auth.uid()));
create policy entry_photos_insert on public.entry_photos for insert to authenticated with check (
  user_id = (select auth.uid())
  and exists (select 1 from public.entries e where e.id = entry_id and e.user_id = (select auth.uid()))
);
create policy entry_photos_update on public.entry_photos for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()) and exists (select 1 from public.entries e where e.id = entry_id and e.user_id = (select auth.uid())));
create policy entry_photos_delete on public.entry_photos for delete to authenticated using (user_id = (select auth.uid()));

-- aggregates: contributions readable by their user; published cells readable by all signed-in users.
create policy aggregate_contributions_select on public.aggregate_contributions for select to authenticated using (user_id = (select auth.uid()));
create policy aggregate_cells_select on public.aggregate_cells for select to authenticated using (true);

-- sync_tombstones: read own (pull_changes); written only by triggers.
create policy sync_tombstones_select on public.sync_tombstones for select to authenticated using (user_id = (select auth.uid()));

-- client_diagnostics: any signed-in client may file one; nobody may read them back.
create policy client_diagnostics_insert on public.client_diagnostics for insert to authenticated with check (true);

-- parse_quota, aggregate_cycles, rate_buckets, upstream_budget: no policies => service role only.

-- ---------------------------------------------------------------------------
-- Analytics: names the ingestion work needs (CAPABILITIES §3). Enum-only, bucketed props.
-- ---------------------------------------------------------------------------
alter table public.analytics_events drop constraint analytics_events_name_check;
alter table public.analytics_events add constraint analytics_events_name_check check (name in (
  'show_added', 'widget_added', 'entry_edited',
  'onboarding_scan_started', 'onboarding_scan_found', 'onboarding_shows_added',
  'permission_photos', 'permission_calendar'
));

-- ---------------------------------------------------------------------------
-- Catalog matching helpers (service role). A match must be unambiguous, else no match:
-- a wrong prefill costs more trust than a duplicate we can merge later.
-- ---------------------------------------------------------------------------
create or replace function public.catalog_match_venue(p_name text, p_city text, p_missing_key text)
returns uuid language sql stable security definer set search_path = '' as $$
  select case when count(*) = 1 then (array_agg(v.id))[1] end
  from public.venues v
  where v.created_by is null
    and lower(v.name) = lower(p_name)
    and lower(coalesce(v.city, '')) = lower(coalesce(p_city, ''))
    and not (v.external_ids ? p_missing_key)
$$;

create or replace function public.catalog_match_event(p_venue uuid, p_day date, p_artist uuid, p_missing_key text)
returns uuid language sql stable security definer set search_path = '' as $$
  select case when count(*) = 1 then (array_agg(e.id))[1] end
  from public.events e
  where e.created_by is null
    and e.venue_id = p_venue
    and e.starts_on = p_day
    and not (e.external_ids ? p_missing_key)
    and exists (select 1 from public.event_artists ea where ea.event_id = e.id and ea.artist_id = p_artist)
$$;

-- ---------------------------------------------------------------------------
-- ingest_setlistfm: same signature and result as Stage 1. Now also: provenance,
-- tour series, cross-source event/venue matching, and external_ids are merged (not
-- overwritten) so a Ticketmaster id on the same event survives a setlist.fm refresh.
-- ---------------------------------------------------------------------------
create or replace function public.ingest_setlistfm(payload jsonb)
returns table (setlistfm_id text, event_id uuid, artist_id uuid, venue_id uuid)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  item jsonb;
  v_artist uuid;
  v_venue uuid;
  v_event uuid;
  v_series uuid;
  v_match uuid;
  v_day date;
begin
  for item in select * from jsonb_array_elements(payload) loop
    v_day := (item->>'event_date')::date;

    insert into public.artists (name, external_ids, source, fetched_at)
    values (item->'artist'->>'name', jsonb_build_object('mbid', item->'artist'->>'mbid'), 'setlistfm', now())
    on conflict ((external_ids->>'mbid')) where created_by is null and external_ids ? 'mbid'
    do update set name = excluded.name, fetched_at = now()
    returning id into v_artist;

    v_venue := null;
    if item->'venue' is not null and item->'venue'->>'setlistfm_id' is not null then
      if not exists (select 1 from public.venues v where v.created_by is null and v.external_ids->>'setlistfm' = item->'venue'->>'setlistfm_id') then
        v_match := public.catalog_match_venue(item->'venue'->>'name', item->'venue'->>'city', 'setlistfm');
        update public.venues v set external_ids = v.external_ids || jsonb_build_object('setlistfm', item->'venue'->>'setlistfm_id')
        where v.id = v_match;
      end if;
      insert into public.venues (name, city, region, country, lat, lng, external_ids, source, fetched_at)
      values (
        item->'venue'->>'name', item->'venue'->>'city', item->'venue'->>'region', item->'venue'->>'country',
        (item->'venue'->>'lat')::double precision, (item->'venue'->>'lng')::double precision,
        jsonb_build_object('setlistfm', item->'venue'->>'setlistfm_id'), 'setlistfm', now()
      )
      on conflict ((external_ids->>'setlistfm')) where created_by is null and external_ids ? 'setlistfm'
      do update set name    = case when venues.source = 'setlistfm' then excluded.name    else venues.name end,
                    city    = coalesce(case when venues.source = 'setlistfm' then excluded.city else venues.city end, venues.city),
                    region  = coalesce(venues.region, excluded.region),
                    country = coalesce(venues.country, excluded.country),
                    lat     = coalesce(excluded.lat, venues.lat),
                    lng     = coalesce(excluded.lng, venues.lng),
                    fetched_at = now()
      returning id into v_venue;
    end if;

    v_series := null;
    if nullif(item->>'tour', '') is not null then
      insert into public.event_series (kind, name, artist_id, source, fetched_at)
      values ('tour', left(item->>'tour', 200), v_artist, 'setlistfm', now())
      on conflict (artist_id, lower(name)) where kind = 'tour' and created_by is null
      do update set fetched_at = now()
      returning id into v_series;
    end if;

    if not exists (select 1 from public.events e where e.created_by is null and e.external_ids->>'setlistfm' = item->>'setlistfm_id')
       and v_venue is not null then
      v_match := public.catalog_match_event(v_venue, v_day, v_artist, 'setlistfm');
      update public.events e set external_ids = e.external_ids || jsonb_build_object('setlistfm', item->>'setlistfm_id')
      where e.id = v_match;
    end if;

    insert into public.events (type, name, venue_id, starts_on, external_ids, series_id, source, fetched_at)
    values (
      coalesce((item->>'type')::public.event_type, 'show'),
      coalesce(nullif(item->>'event_name', ''), item->'artist'->>'name'),
      v_venue, v_day,
      jsonb_strip_nulls(jsonb_build_object('setlistfm', item->>'setlistfm_id', 'tour', item->>'tour')),
      v_series, 'setlistfm', now()
    )
    on conflict ((external_ids->>'setlistfm')) where created_by is null and external_ids ? 'setlistfm'
    do update set name      = case when events.source = 'setlistfm' then excluded.name      else events.name end,
                  venue_id  = case when events.source = 'setlistfm' then excluded.venue_id  else coalesce(events.venue_id, excluded.venue_id) end,
                  starts_on = case when events.source = 'setlistfm' then excluded.starts_on else events.starts_on end,
                  type      = case when events.source = 'setlistfm' then excluded.type      else events.type end,
                  external_ids = events.external_ids || excluded.external_ids,
                  series_id = coalesce(excluded.series_id, events.series_id),
                  fetched_at = now()
    returning id into v_event;

    insert into public.event_artists (event_id, artist_id, billing_order)
    values (v_event, v_artist, 0)
    on conflict (event_id, artist_id) do nothing;

    setlistfm_id := item->>'setlistfm_id';
    event_id := v_event;
    artist_id := v_artist;
    venue_id := v_venue;
    return next;
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- ingest_ticketmaster (service role): the upcoming-catalog path (Decision D3).
-- payload: [{ tm_id, type, name, local_date, end_date, starts_at, doors_at, status,
--             ticket_url, image_url,
--             venue:{tm_id,name,city,region,country,lat,lng,timezone},
--             attractions:[{tm_id, mbid, name}] }]     -- billing order = array order
-- Identity: TM id, then MBID (artists) / unambiguous name+city (venues) /
-- unambiguous venue+day+headliner (events). Otherwise a new row; merge later if needed.
-- ---------------------------------------------------------------------------
create or replace function public.ingest_ticketmaster(payload jsonb)
returns table (ticketmaster_id text, event_id uuid)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  item jsonb;
  att jsonb;
  ord integer;
  v_venue uuid;
  v_event uuid;
  v_artist uuid;
  v_artists uuid[];
  v_day date;
  v_mbid text;
  v_match uuid;
begin
  for item in select * from jsonb_array_elements(payload) loop
    v_day := (item->>'local_date')::date;

    -- venue
    v_venue := null;
    if item->'venue'->>'tm_id' is not null then
      if not exists (select 1 from public.venues v where v.created_by is null and v.external_ids->>'ticketmaster' = item->'venue'->>'tm_id') then
        v_match := public.catalog_match_venue(item->'venue'->>'name', item->'venue'->>'city', 'ticketmaster');
        update public.venues v set external_ids = v.external_ids || jsonb_build_object('ticketmaster', item->'venue'->>'tm_id')
        where v.id = v_match;
      end if;
      insert into public.venues (name, city, region, country, lat, lng, timezone, external_ids, source, fetched_at)
      values (
        item->'venue'->>'name', item->'venue'->>'city', item->'venue'->>'region', item->'venue'->>'country',
        (item->'venue'->>'lat')::double precision, (item->'venue'->>'lng')::double precision,
        nullif(item->'venue'->>'timezone', ''),
        jsonb_build_object('ticketmaster', item->'venue'->>'tm_id'), 'ticketmaster', now()
      )
      on conflict ((external_ids->>'ticketmaster')) where created_by is null and external_ids ? 'ticketmaster'
      do update set timezone = coalesce(excluded.timezone, venues.timezone),
                    lat = coalesce(venues.lat, excluded.lat),
                    lng = coalesce(venues.lng, excluded.lng),
                    fetched_at = now()
      returning id into v_venue;
    end if;

    -- artists, in billing order
    v_artists := '{}';
    for att, ord in select a.value, (a.ordinality - 1)::integer from jsonb_array_elements(coalesce(item->'attractions', '[]'::jsonb)) with ordinality as a loop
      continue when att->>'tm_id' is null;
      v_mbid := nullif(att->>'mbid', '');
      select a.id into v_artist from public.artists a where a.created_by is null and a.external_ids->>'ticketmaster' = att->>'tm_id';
      if v_artist is null and v_mbid is not null then
        update public.artists a set external_ids = a.external_ids || jsonb_build_object('ticketmaster', att->>'tm_id')
        where a.created_by is null and a.external_ids->>'mbid' = v_mbid and not (a.external_ids ? 'ticketmaster')
        returning a.id into v_artist;
        -- that MBID is already bound to a different TM attraction: don't claim it twice
        if v_artist is null and exists (select 1 from public.artists a where a.created_by is null and a.external_ids->>'mbid' = v_mbid) then
          v_mbid := null;
        end if;
      end if;
      insert into public.artists (name, external_ids, source, fetched_at)
      values (att->>'name', jsonb_strip_nulls(jsonb_build_object('ticketmaster', att->>'tm_id', 'mbid', v_mbid)), 'ticketmaster', now())
      on conflict ((external_ids->>'ticketmaster')) where created_by is null and external_ids ? 'ticketmaster'
      do update set fetched_at = now()
      returning id into v_artist;
      v_artists := v_artists || v_artist;
    end loop;

    -- event
    v_event := null;
    if not exists (select 1 from public.events e where e.created_by is null and e.external_ids->>'ticketmaster' = item->>'tm_id')
       and v_venue is not null and cardinality(v_artists) > 0 then
      v_match := public.catalog_match_event(v_venue, v_day, v_artists[1], 'ticketmaster');
      update public.events e set external_ids = e.external_ids || jsonb_build_object('ticketmaster', item->>'tm_id')
      where e.id = v_match;
    end if;

    insert into public.events (type, name, venue_id, starts_on, ends_on, starts_at, doors_at, status,
                               ticket_url, image_url, external_ids, source, fetched_at)
    values (
      coalesce(nullif(item->>'type', '')::public.event_type, 'show'),
      left(item->>'name', 200), v_venue, v_day, nullif(item->>'end_date', '')::date,
      nullif(item->>'starts_at', '')::timestamptz, nullif(item->>'doors_at', '')::timestamptz,
      coalesce(nullif(item->>'status', '')::public.event_status, 'scheduled'),
      nullif(item->>'ticket_url', ''), nullif(item->>'image_url', ''),
      jsonb_build_object('ticketmaster', item->>'tm_id'), 'ticketmaster', now()
    )
    on conflict ((external_ids->>'ticketmaster')) where created_by is null and external_ids ? 'ticketmaster'
    do update set
      -- TM owns the core facts only of rows it originated
      name      = case when events.source = 'ticketmaster' then excluded.name      else events.name end,
      type      = case when events.source = 'ticketmaster' then excluded.type      else events.type end,
      starts_on = case when events.source = 'ticketmaster' then excluded.starts_on else events.starts_on end,
      ends_on   = case when events.source = 'ticketmaster' then excluded.ends_on   else events.ends_on end,
      venue_id  = coalesce(events.venue_id, excluded.venue_id),
      -- TM is authoritative for times, status and the link out
      starts_at = coalesce(excluded.starts_at, events.starts_at),
      doors_at  = coalesce(excluded.doors_at, events.doors_at),
      status    = excluded.status,
      ticket_url = coalesce(excluded.ticket_url, events.ticket_url),
      image_url  = coalesce(excluded.image_url, events.image_url),
      fetched_at = now()
    returning id into v_event;

    insert into public.event_artists (event_id, artist_id, billing_order)
    select v_event, a.id, (a.ord - 1)::smallint from unnest(v_artists) with ordinality as a(id, ord)
    on conflict (event_id, artist_id) do nothing;

    ticketmaster_id := item->>'tm_id';
    event_id := v_event;
    return next;
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- merge_catalog (service role): fold a duplicate shared row into the survivor.
-- Never loses a user's memory: entries on both rows are combined, captions are kept,
-- 'attended' beats 'going', photos move. Leaves a redirect for stale client ids.
-- ---------------------------------------------------------------------------
create or replace function public.merge_catalog(p_kind public.catalog_entity, p_loser uuid, p_winner uuid, p_reason text default 'duplicate')
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_ids jsonb;
  r record;
begin
  if p_loser = p_winner then raise exception 'merge_catalog: cannot merge a row into itself'; end if;

  if p_kind = 'artist' then
    select a.external_ids into v_ids from public.artists a where a.id = p_loser and a.created_by is null;
    if not found or not exists (select 1 from public.artists a where a.id = p_winner and a.created_by is null) then
      raise exception 'merge_catalog: both artists must be shared catalog rows';
    end if;
    -- colliding tours by the same name merge first
    for r in select l.id as loser, w.id as winner from public.event_series l
             join public.event_series w on w.artist_id = p_winner and lower(w.name) = lower(l.name) and w.kind = 'tour' and w.created_by is null
             where l.artist_id = p_loser and l.kind = 'tour' and l.created_by is null loop
      perform public.merge_catalog('series', r.loser, r.winner, p_reason);
    end loop;
    insert into public.event_artists (event_id, artist_id, billing_order)
      select ea.event_id, p_winner, ea.billing_order from public.event_artists ea where ea.artist_id = p_loser
      on conflict (event_id, artist_id) do nothing;
    delete from public.performances p where p.artist_id = p_loser and exists (
      select 1 from public.performances q where q.artist_id = p_winner and q.event_id = p.event_id and q.day = p.day
        and coalesce(q.stage, '') = coalesce(p.stage, '') and q.created_by is not distinct from p.created_by);
    update public.performances set artist_id = p_winner where artist_id = p_loser;
    insert into public.artist_follows (user_id, artist_id, source, alerts, created_at)
      select f.user_id, p_winner, f.source, f.alerts, f.created_at from public.artist_follows f where f.artist_id = p_loser
      on conflict (user_id, artist_id) do nothing;
    update public.event_series set artist_id = p_winner where artist_id = p_loser;
    update public.notifications_outbox set artist_id = p_winner where artist_id = p_loser;
    insert into public.catalog_redirects (kind, from_id, to_id, reason) values ('artist', p_loser, p_winner, p_reason);
    -- entries re-resolve their artist arrays through the redirect trigger
    update public.entries set sets_seen = sets_seen, sets_planned = sets_planned
      where p_loser = any(sets_seen) or p_loser = any(sets_planned);
    delete from public.artists where id = p_loser;
    update public.artists set external_ids = jsonb_strip_nulls(v_ids) || jsonb_strip_nulls(external_ids), fetched_at = now()
      where id = p_winner;

  elsif p_kind = 'venue' then
    select v.external_ids into v_ids from public.venues v where v.id = p_loser and v.created_by is null;
    if not found or not exists (select 1 from public.venues v where v.id = p_winner and v.created_by is null) then
      raise exception 'merge_catalog: both venues must be shared catalog rows';
    end if;
    update public.events set venue_id = p_winner where venue_id = p_loser;
    update public.venues w set city = coalesce(w.city, l.city), region = coalesce(w.region, l.region),
           country = coalesce(w.country, l.country), lat = coalesce(w.lat, l.lat), lng = coalesce(w.lng, l.lng),
           timezone = coalesce(w.timezone, l.timezone)
      from public.venues l where w.id = p_winner and l.id = p_loser;
    insert into public.catalog_redirects (kind, from_id, to_id, reason) values ('venue', p_loser, p_winner, p_reason);
    delete from public.venues where id = p_loser;
    update public.venues set external_ids = jsonb_strip_nulls(v_ids) || jsonb_strip_nulls(external_ids), fetched_at = now()
      where id = p_winner;

  elsif p_kind = 'event' then
    select e.external_ids into v_ids from public.events e where e.id = p_loser and e.created_by is null;
    if not found or not exists (select 1 from public.events e where e.id = p_winner and e.created_by is null) then
      raise exception 'merge_catalog: both events must be shared catalog rows';
    end if;
    -- a user with entries on both: combine into the survivor's entry
    update public.entries w set
      status       = case when w.status = 'attended' or l.status = 'attended' then 'attended'::public.entry_status else w.status end,
      rating       = coalesce(w.rating, l.rating),
      caption      = case when nullif(w.caption, '') is null then l.caption
                          when nullif(l.caption, '') is null or l.caption = w.caption then w.caption
                          else left(w.caption || E'\n\n' || l.caption, 2000) end,
      sets_seen    = array(select distinct unnest(w.sets_seen || l.sets_seen)),
      sets_planned = array(select distinct unnest(w.sets_planned || l.sets_planned)),
      is_private   = w.is_private or l.is_private
      from public.entries l
      where l.event_id = p_loser and w.event_id = p_winner and w.user_id = l.user_id;
    update public.entries w set recapped_at = least(w.recapped_at, l.recapped_at)
      from public.entries l
      where l.event_id = p_loser and w.event_id = p_winner and w.user_id = l.user_id and w.recapped_at is not null;
    delete from public.entry_photos p using public.entries l, public.entries w
      where p.entry_id = l.id and l.event_id = p_loser and w.event_id = p_winner and w.user_id = l.user_id
        and exists (select 1 from public.entry_photos q where q.entry_id = w.id and q.cloud_identifier = p.cloud_identifier);
    update public.entry_photos p set entry_id = w.id from public.entries l, public.entries w
      where p.entry_id = l.id and l.event_id = p_loser and w.event_id = p_winner and w.user_id = l.user_id;
    delete from public.entries l using public.entries w
      where l.event_id = p_loser and w.event_id = p_winner and w.user_id = l.user_id;
    insert into public.catalog_redirects (kind, from_id, to_id, reason) values ('event', p_loser, p_winner, p_reason);
    update public.entries set event_id = p_winner where event_id = p_loser;
    insert into public.event_artists (event_id, artist_id, billing_order)
      select p_winner, ea.artist_id, ea.billing_order from public.event_artists ea where ea.event_id = p_loser
      on conflict (event_id, artist_id) do nothing;
    delete from public.performances p where p.event_id = p_loser and exists (
      select 1 from public.performances q where q.event_id = p_winner and q.artist_id = p.artist_id and q.day = p.day
        and coalesce(q.stage, '') = coalesce(p.stage, '') and q.created_by is not distinct from p.created_by);
    update public.performances set event_id = p_winner where event_id = p_loser;
    delete from public.notifications_outbox n where n.event_id = p_loser and exists (
      select 1 from public.notifications_outbox m where m.event_id = p_winner and m.user_id = n.user_id and m.kind = n.kind);
    update public.notifications_outbox set event_id = p_winner where event_id = p_loser;
    update public.events w set
      venue_id = coalesce(w.venue_id, l.venue_id), series_id = coalesce(w.series_id, l.series_id),
      ends_on = coalesce(w.ends_on, l.ends_on), starts_at = coalesce(w.starts_at, l.starts_at),
      doors_at = coalesce(w.doors_at, l.doors_at), ticket_url = coalesce(w.ticket_url, l.ticket_url),
      image_url = coalesce(w.image_url, l.image_url)
      from public.events l where w.id = p_winner and l.id = p_loser;
    delete from public.events where id = p_loser;
    update public.events set external_ids = jsonb_strip_nulls(v_ids) || jsonb_strip_nulls(external_ids), fetched_at = now()
      where id = p_winner;

  elsif p_kind = 'series' then
    select s.external_ids into v_ids from public.event_series s where s.id = p_loser and s.created_by is null;
    if not found or not exists (select 1 from public.event_series s where s.id = p_winner and s.created_by is null) then
      raise exception 'merge_catalog: both series must be shared catalog rows';
    end if;
    update public.events set series_id = p_winner where series_id = p_loser;
    insert into public.catalog_redirects (kind, from_id, to_id, reason) values ('series', p_loser, p_winner, p_reason);
    delete from public.event_series where id = p_loser;
    update public.event_series set external_ids = jsonb_strip_nulls(v_ids) || jsonb_strip_nulls(external_ids), fetched_at = now()
      where id = p_winner;
  end if;

  -- collapse chains: anything that pointed at the loser now points at the winner
  update public.catalog_redirects set to_id = p_winner where kind = p_kind and to_id = p_loser;
end $$;

-- ---------------------------------------------------------------------------
-- evict_licensed_catalog (service role, daily): Ticketmaster-sourced rows are a cache.
--   * TM-origin shared events ended > p_grace ago with no user entry and no other source id:
--     deleted (with their lineups/performances).
--   * TM events past p_grace that a user references, or another source also knows:
--     TM-only content (ticket link, image) is dropped; the fact tuple + ids stay.
--   * TM-origin upcoming events not refreshed within p_stale and unreferenced: deleted.
--   * TM-origin artists/venues no longer referenced by anything: deleted.
-- ---------------------------------------------------------------------------
create or replace function public.evict_licensed_catalog(p_grace interval default '30 days', p_stale interval default '90 days')
returns table (events_deleted integer, events_minimised integer, artists_deleted integer, venues_deleted integer)
language plpgsql security definer set search_path = '' as $$
declare cutoff date := (now() - p_grace)::date;
begin
  delete from public.events e
  where e.created_by is null and e.source = 'ticketmaster'
    and not (e.external_ids ?| array['setlistfm', 'jambase', 'seatgeek', 'wikidata'])
    and not exists (select 1 from public.entries en where en.event_id = e.id)
    and (coalesce(e.ends_on, e.starts_on) < cutoff or e.fetched_at < now() - p_stale);
  get diagnostics events_deleted = row_count;

  update public.events e set ticket_url = null, image_url = null
  where e.created_by is null and e.external_ids ? 'ticketmaster'
    and coalesce(e.ends_on, e.starts_on) < cutoff
    and (e.ticket_url is not null or e.image_url is not null);
  get diagnostics events_minimised = row_count;

  delete from public.artists a
  where a.created_by is null and a.source = 'ticketmaster'
    and not exists (select 1 from public.event_artists ea where ea.artist_id = a.id)
    and not exists (select 1 from public.performances p where p.artist_id = a.id)
    and not exists (select 1 from public.artist_follows f where f.artist_id = a.id)
    and not exists (select 1 from public.event_series s where s.artist_id = a.id)
    and not exists (select 1 from public.entries en where a.id = any(en.sets_seen) or a.id = any(en.sets_planned));
  get diagnostics artists_deleted = row_count;

  delete from public.venues v
  where v.created_by is null and v.source = 'ticketmaster'
    and not exists (select 1 from public.events e where e.venue_id = v.id);
  get diagnostics venues_deleted = row_count;

  return next;
end $$;

-- ---------------------------------------------------------------------------
-- enqueue_tour_alerts (service role): after a refresh ingests new events, fan out inside
-- Postgres to followers who turned alerts on, have a push token, haven't already added
-- the show, and (if they set a home city) live within p_radius_km of the venue.
-- If the venue has no coordinates and the user set a home, we stay quiet (never nag).
-- ---------------------------------------------------------------------------
create or replace function public.enqueue_tour_alerts(p_event_ids uuid[], p_radius_km integer default 250)
returns integer language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  insert into public.notifications_outbox (user_id, kind, event_id, artist_id)
  select distinct on (f.user_id, e.id) f.user_id, 'tour_alert'::public.notification_kind, e.id, f.artist_id
  from public.events e
  join public.event_artists ea on ea.event_id = e.id
  join public.artist_follows f on f.artist_id = ea.artist_id and f.alerts
  join public.user_settings s on s.user_id = f.user_id and s.notify_tour_alerts
  left join public.venues v on v.id = e.venue_id
  where e.id = any(p_event_ids)
    and e.created_by is null
    and e.status in ('scheduled', 'rescheduled')
    and e.starts_on >= current_date
    and exists (select 1 from public.push_tokens t where t.user_id = f.user_id)
    and not exists (select 1 from public.entries en where en.user_id = f.user_id and en.event_id = e.id)
    and (
      s.home_lat is null
      or (v.lat is not null and v.lng is not null and
          2 * 6371 * asin(sqrt(
              power(sin(radians(v.lat - s.home_lat::double precision) / 2), 2)
            + cos(radians(s.home_lat::double precision)) * cos(radians(v.lat))
              * power(sin(radians(v.lng - s.home_lng::double precision) / 2), 2)
          )) <= p_radius_km)
    )
  order by f.user_id, e.id, ea.billing_order
  on conflict (user_id, kind, event_id) do nothing;
  get diagnostics n = row_count;
  return n;
end $$;

-- ---------------------------------------------------------------------------
-- promote_set_time_consensus (service role): when >= p_min_users distinct OPTED-IN users'
-- (user_settings.aggregate_opt_in) private timetables agree exactly on (event, artist, day, stage, start, end) for a
-- shared event and artist, publish it as a shared 'consensus' performance. The shared row
-- carries no user linkage. Users' private rows are left as they are.
-- ---------------------------------------------------------------------------
create or replace function public.promote_set_time_consensus(p_min_users integer default 3)
returns integer language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  insert into public.performances (event_id, artist_id, day, stage, starts_at, ends_at, source, fetched_at, created_by)
  select p.event_id, p.artist_id, p.day, p.stage, p.starts_at, p.ends_at, 'consensus'::public.catalog_source, now(), null::uuid
  from public.performances p
  join public.events e  on e.id = p.event_id  and e.created_by is null
  join public.artists a on a.id = p.artist_id and a.created_by is null
  join public.user_settings s on s.user_id = p.created_by and s.aggregate_opt_in -- consent gate (lead decision)
  where p.created_by is not null and p.starts_at is not null
  group by p.event_id, p.artist_id, p.day, p.stage, p.starts_at, p.ends_at
  having count(distinct p.created_by) >= greatest(p_min_users, 3)
  on conflict (event_id, artist_id, day, coalesce(stage, '')) where created_by is null do nothing;
  get diagnostics n = row_count;
  return n;
end $$;

-- ---------------------------------------------------------------------------
-- run_aggregate_cycle (service role): recompute every published cell from scratch,
-- from opted-in users' attended entries on shared catalog rows only. Cells under k are
-- never written; counts are bucketed down to 10. Older cycles' cells are deleted, so an
-- opt-out or account deletion leaves the published data at the next cycle.
-- ---------------------------------------------------------------------------
create or replace function public.run_aggregate_cycle(p_k integer default 50)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_cycle uuid;
  v_k integer := greatest(coalesce(p_k, 50), 50);
begin
  insert into public.aggregate_cycles (k_threshold) values (v_k) returning id into v_cycle;

  with base as (
    select en.user_id, en.event_id, en.rating, ev.venue_id, extract(year from ev.starts_on)::smallint as yr
    from public.entries en
    join public.user_settings s on s.user_id = en.user_id and s.aggregate_opt_in
    join public.events ev on ev.id = en.event_id and ev.created_by is null
    where en.status = 'attended'
  ), cells as (
    select 'event_attendance'::public.aggregate_metric as m, b.event_id, null::uuid as artist_id, null::uuid as venue_id,
           null::smallint as yr, count(distinct b.user_id)::numeric as val, count(distinct b.user_id) as n
      from base b group by b.event_id
    union all
    select 'event_avg_rating', b.event_id, null, null, null, round(avg(b.rating), 1), count(distinct b.user_id)
      from base b where b.rating is not null group by b.event_id
    union all
    select 'artist_attendance_year', null, ea.artist_id, null, b.yr, count(distinct b.user_id), count(distinct b.user_id)
      from base b join public.event_artists ea on ea.event_id = b.event_id
      join public.artists a on a.id = ea.artist_id and a.created_by is null
      group by ea.artist_id, b.yr
    union all
    select 'venue_avg_rating_year', null, null, b.venue_id, b.yr, round(avg(b.rating), 1), count(distinct b.user_id)
      from base b where b.rating is not null and b.venue_id is not null group by b.venue_id, b.yr
  )
  insert into public.aggregate_cells (cycle_id, metric, event_id, artist_id, venue_id, year, value, contributors)
  select v_cycle, c.m, c.event_id, c.artist_id, c.venue_id, c.yr,
         case when c.m in ('event_attendance', 'artist_attendance_year') then floor(c.val / 10) * 10 else c.val end,
         (floor(c.n / 10) * 10)::integer
  from cells c where c.n >= v_k;

  insert into public.aggregate_contributions (cycle_id, user_id)
  select distinct v_cycle, en.user_id
  from public.entries en
  join public.user_settings s on s.user_id = en.user_id and s.aggregate_opt_in
  join public.events ev on ev.id = en.event_id and ev.created_by is null
  where en.status = 'attended';

  delete from public.aggregate_cells where cycle_id <> v_cycle;
  update public.aggregate_cycles set completed_at = now() where id = v_cycle;
  return v_cycle;
end $$;

-- ---------------------------------------------------------------------------
-- consume_parse_quota (service role): true if the user may run one more server parse today.
-- ---------------------------------------------------------------------------
create or replace function public.consume_parse_quota(p_user uuid, p_limit integer default 50)
returns boolean language plpgsql security definer set search_path = '' as $$
declare ok boolean;
begin
  insert into public.parse_quota as q (user_id, day, count) values (p_user, current_date, 1)
  on conflict (user_id, day) do update set count = q.count + 1 where q.count < p_limit
  returning true into ok;
  return coalesce(ok, false);
end $$;

-- ---------------------------------------------------------------------------
-- prune_stage2 (service role, daily housekeeping)
-- ---------------------------------------------------------------------------
create or replace function public.prune_stage2() returns void
language sql security definer set search_path = '' as $$
  delete from public.parse_quota where day < current_date - 2;
  delete from public.notifications_outbox where created_at < now() - interval '7 days';
  delete from public.push_tokens where last_seen_at < now() - interval '90 days';
  delete from public.sync_tombstones where deleted_at < now() - interval '90 days';
  delete from public.client_diagnostics where created_at < now() - interval '90 days';
  delete from public.analytics_events where occurred_at < now() - interval '13 months';
  delete from public.aggregate_cycles c where c.completed_at < now() - interval '2 years'
    and not exists (select 1 from public.aggregate_cells a where a.cycle_id = c.id);
$$;

-- ---------------------------------------------------------------------------
-- Function privileges. Supabase grants EXECUTE on new functions to anon/authenticated
-- by default, so every privileged function is locked to the service role explicitly.
-- ---------------------------------------------------------------------------
revoke all on function public.ingest_setlistfm(jsonb)                                    from public, anon, authenticated;
revoke all on function public.ingest_ticketmaster(jsonb)                                 from public, anon, authenticated;
revoke all on function public.merge_catalog(public.catalog_entity, uuid, uuid, text)     from public, anon, authenticated;
revoke all on function public.evict_licensed_catalog(interval, interval)                 from public, anon, authenticated;
revoke all on function public.enqueue_tour_alerts(uuid[], integer)                         from public, anon, authenticated;
revoke all on function public.promote_set_time_consensus(integer)                        from public, anon, authenticated;
revoke all on function public.run_aggregate_cycle(integer)                               from public, anon, authenticated;
revoke all on function public.consume_parse_quota(uuid, integer)                         from public, anon, authenticated;
revoke all on function public.prune_stage2()                                             from public, anon, authenticated;
revoke all on function public.catalog_match_venue(text, text, text)                      from public, anon, authenticated;
revoke all on function public.catalog_match_event(uuid, date, uuid, text)                from public, anon, authenticated;
grant execute on function public.ingest_setlistfm(jsonb)                                 to service_role;
grant execute on function public.ingest_ticketmaster(jsonb)                              to service_role;
grant execute on function public.merge_catalog(public.catalog_entity, uuid, uuid, text)  to service_role;
grant execute on function public.evict_licensed_catalog(interval, interval)              to service_role;
grant execute on function public.enqueue_tour_alerts(uuid[], integer)                      to service_role;
grant execute on function public.promote_set_time_consensus(integer)                     to service_role;
grant execute on function public.run_aggregate_cycle(integer)                            to service_role;
grant execute on function public.consume_parse_quota(uuid, integer)                      to service_role;
grant execute on function public.prune_stage2()                                          to service_role;
grant execute on function public.catalog_match_venue(text, text, text)                   to service_role;
grant execute on function public.catalog_match_event(uuid, date, uuid, text)             to service_role;

-- Callable by signed-in users (they act only on the caller's own rows / public redirects).
revoke all on function public.register_push_token(text, public.push_environment)         from public, anon;
grant execute on function public.register_push_token(text, public.push_environment)      to authenticated;
revoke all on function public.resolve_catalog_id(public.catalog_entity, uuid)            from public, anon;
grant execute on function public.resolve_catalog_id(public.catalog_entity, uuid)         to authenticated, service_role;
revoke all on function public.resolve_artist_ids(uuid[])                                 from public, anon;
grant execute on function public.resolve_artist_ids(uuid[])                              to authenticated, service_role;
