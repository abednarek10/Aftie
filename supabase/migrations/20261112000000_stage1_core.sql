-- Aftie · Stage 1 core schema
-- Principles encoded here:
--   * RLS on every table. Users read/write only their own rows.
--   * Shared catalog rows (venues/artists/events sourced from setlist.fm) have created_by = NULL
--     and are written only by the service role (via ingest_setlistfm, called from the Edge Function).
--   * Manually-entered catalog rows are PRIVATE to their creator (created_by = auth.uid()).
--   * Nothing is public by default. anon has no access to anything.

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------------
-- Types
-- ---------------------------------------------------------------------------
create type public.event_type   as enum ('show', 'festival');
create type public.entry_status as enum ('going', 'attended');

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------
create table public.profiles (
  id            uuid primary key references auth.users (id) on delete cascade,
  display_name  text check (char_length(display_name) <= 80),
  created_at    timestamptz not null default now()
);

create table public.venues (
  id            uuid primary key default gen_random_uuid(),
  name          text not null check (char_length(name) between 1 and 200),
  city          text check (char_length(city) <= 120),
  region        text check (char_length(region) <= 120),
  country       text check (char_length(country) <= 120),
  lat           double precision,
  lng           double precision,
  external_ids  jsonb not null default '{}'::jsonb,
  created_by    uuid references auth.users (id) on delete cascade, -- NULL = shared catalog
  created_at    timestamptz not null default now()
);

create table public.artists (
  id            uuid primary key default gen_random_uuid(),
  name          text not null check (char_length(name) between 1 and 200),
  external_ids  jsonb not null default '{}'::jsonb,
  created_by    uuid references auth.users (id) on delete cascade,
  created_at    timestamptz not null default now()
);

create table public.events (
  id            uuid primary key default gen_random_uuid(),
  type          public.event_type not null default 'show',
  name          text not null check (char_length(name) between 1 and 200),
  venue_id      uuid references public.venues (id) on delete set null,
  starts_on     date not null,
  ends_on       date,
  external_ids  jsonb not null default '{}'::jsonb,
  created_by    uuid references auth.users (id) on delete cascade,
  created_at    timestamptz not null default now(),
  constraint events_dates_ordered check (ends_on is null or ends_on >= starts_on)
);

create table public.event_artists (
  event_id       uuid not null references public.events (id) on delete cascade,
  artist_id      uuid not null references public.artists (id) on delete cascade,
  billing_order  smallint not null default 0,
  primary key (event_id, artist_id)
);

create table public.entries (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  event_id    uuid not null references public.events (id) on delete cascade,
  status      public.entry_status not null default 'going',
  rating      smallint check (rating between 1 and 10),
  caption     text check (char_length(caption) <= 2000),
  sets_seen   uuid[] not null default '{}',
  is_private  boolean not null default true,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  constraint entries_user_event_unique unique (user_id, event_id)
);

-- Server-side cache for the setlist.fm proxy. Service role only (RLS on, no policies).
create table public.events_cache (
  cache_key   text primary key,
  payload     jsonb not null,
  fetched_at  timestamptz not null default now(),
  expires_at  timestamptz not null
);

-- First-party, privacy-friendly instrumentation. No device ids, no IPs, no third parties.
create table public.analytics_events (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  name        text not null check (name in ('show_added', 'widget_added', 'entry_edited')),
  properties  jsonb not null default '{}'::jsonb check (pg_column_size(properties) <= 2048),
  occurred_at timestamptz not null,
  created_at  timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Indexes
-- ---------------------------------------------------------------------------
create unique index artists_mbid_key      on public.artists ((external_ids->>'mbid'))      where created_by is null and external_ids ? 'mbid';
create unique index venues_setlistfm_key  on public.venues  ((external_ids->>'setlistfm')) where created_by is null and external_ids ? 'setlistfm';
create unique index events_setlistfm_key  on public.events  ((external_ids->>'setlistfm')) where created_by is null and external_ids ? 'setlistfm';
create index entries_user_status_idx      on public.entries (user_id, status);
create index entries_event_idx            on public.entries (event_id);
create index events_starts_on_idx         on public.events (starts_on);
create index events_created_by_idx        on public.events (created_by);
create index venues_created_by_idx        on public.venues (created_by);
create index artists_created_by_idx       on public.artists (created_by);
create index event_artists_artist_idx     on public.event_artists (artist_id);
create index analytics_user_idx           on public.analytics_events (user_id, occurred_at);
create index events_cache_expires_idx     on public.events_cache (expires_at);

-- ---------------------------------------------------------------------------
-- Triggers
-- ---------------------------------------------------------------------------
create or replace function public.touch_updated_at() returns trigger
language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

create trigger entries_touch before update on public.entries
  for each row execute function public.touch_updated_at();

-- Users may never reassign an entry to someone else.
create or replace function public.entries_pin_owner() returns trigger
language plpgsql as $$
begin
  if new.user_id <> old.user_id then
    raise exception 'user_id is immutable';
  end if;
  return new;
end $$;

create trigger entries_pin_owner before update on public.entries
  for each row execute function public.entries_pin_owner();

-- Profile is created on sign-up. We store nothing from the identity provider
-- except an optional display name (Apple shares it once, on first sign-in).
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, display_name)
  values (
    new.id,
    nullif(left(coalesce(new.raw_user_meta_data->>'full_name', new.raw_user_meta_data->>'name', ''), 80), '')
  )
  on conflict (id) do nothing;
  return new;
end $$;

create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------------------------------------------------------------------------
-- Row Level Security
-- ---------------------------------------------------------------------------
alter table public.profiles         enable row level security;
alter table public.venues           enable row level security;
alter table public.artists          enable row level security;
alter table public.events           enable row level security;
alter table public.event_artists    enable row level security;
alter table public.entries          enable row level security;
alter table public.events_cache     enable row level security;
alter table public.analytics_events enable row level security;

-- Belt and braces: anon gets nothing at the grant level either.
revoke all on all tables in schema public from anon;

-- profiles: own row only. Insert happens via trigger.
create policy profiles_select_own on public.profiles for select to authenticated using (id = (select auth.uid()));
create policy profiles_update_own on public.profiles for update to authenticated using (id = (select auth.uid())) with check (id = (select auth.uid()));
create policy profiles_insert_own on public.profiles for insert to authenticated with check (id = (select auth.uid()));

-- catalog: shared rows (created_by is null) readable by any signed-in user; private rows only by creator.
-- Writes: only your own private rows. Shared rows are written by the service role only.
create policy venues_select  on public.venues  for select to authenticated using (created_by is null or created_by = (select auth.uid()));
create policy venues_insert  on public.venues  for insert to authenticated with check (created_by = (select auth.uid()));
create policy venues_update  on public.venues  for update to authenticated using (created_by = (select auth.uid())) with check (created_by = (select auth.uid()));
create policy venues_delete  on public.venues  for delete to authenticated using (created_by = (select auth.uid()));

create policy artists_select on public.artists for select to authenticated using (created_by is null or created_by = (select auth.uid()));
create policy artists_insert on public.artists for insert to authenticated with check (created_by = (select auth.uid()));
create policy artists_update on public.artists for update to authenticated using (created_by = (select auth.uid())) with check (created_by = (select auth.uid()));
create policy artists_delete on public.artists for delete to authenticated using (created_by = (select auth.uid()));

create policy events_select  on public.events  for select to authenticated using (created_by is null or created_by = (select auth.uid()));
create policy events_insert  on public.events  for insert to authenticated with check (
  created_by = (select auth.uid())
  and (venue_id is null or exists (select 1 from public.venues v where v.id = venue_id)) -- venue must be visible to you
);
create policy events_update  on public.events  for update to authenticated using (created_by = (select auth.uid())) with check (
  created_by = (select auth.uid())
  and (venue_id is null or exists (select 1 from public.venues v where v.id = venue_id))
);
create policy events_delete  on public.events  for delete to authenticated using (created_by = (select auth.uid()));

create policy event_artists_select on public.event_artists for select to authenticated using (
  exists (select 1 from public.events e where e.id = event_id) -- inherits events RLS
);
create policy event_artists_write on public.event_artists for all to authenticated
  using (exists (select 1 from public.events e where e.id = event_id and e.created_by = (select auth.uid())))
  with check (
    exists (select 1 from public.events e where e.id = event_id and e.created_by = (select auth.uid()))
    and exists (select 1 from public.artists a where a.id = artist_id)
  );

-- entries: strictly own rows. You may only point an entry at an event you can see.
create policy entries_select on public.entries for select to authenticated using (user_id = (select auth.uid()));
create policy entries_insert on public.entries for insert to authenticated with check (
  user_id = (select auth.uid())
  and exists (select 1 from public.events e where e.id = event_id)
);
create policy entries_update on public.entries for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()) and exists (select 1 from public.events e where e.id = event_id));
create policy entries_delete on public.entries for delete to authenticated using (user_id = (select auth.uid()));

-- analytics: write-own, read-own (so a user can export/inspect what we know). No updates.
create policy analytics_insert on public.analytics_events for insert to authenticated with check (user_id = (select auth.uid()));
create policy analytics_select on public.analytics_events for select to authenticated using (user_id = (select auth.uid()));
create policy analytics_delete on public.analytics_events for delete to authenticated using (user_id = (select auth.uid()));

-- events_cache: no policies => only service_role (which bypasses RLS) can touch it.
revoke all on public.events_cache from authenticated;

-- ---------------------------------------------------------------------------
-- Catalog ingest (service role only) — called by the `events` Edge Function.
-- Upserts setlist.fm results into the shared catalog and returns canonical ids,
-- so the client only ever needs to insert an `entries` row.
--
-- payload: [{ setlistfm_id, event_date, event_name, tour, artist:{mbid,name},
--             venue:{setlistfm_id,name,city,region,country,lat,lng} }]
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
begin
  for item in select * from jsonb_array_elements(payload) loop
    -- artist (by MusicBrainz id)
    insert into public.artists (name, external_ids)
    values (item->'artist'->>'name', jsonb_build_object('mbid', item->'artist'->>'mbid'))
    on conflict ((external_ids->>'mbid')) where created_by is null and external_ids ? 'mbid'
    do update set name = excluded.name
    returning id into v_artist;

    -- venue
    v_venue := null;
    if item->'venue' is not null and item->'venue'->>'setlistfm_id' is not null then
      insert into public.venues (name, city, region, country, lat, lng, external_ids)
      values (
        item->'venue'->>'name',
        item->'venue'->>'city',
        item->'venue'->>'region',
        item->'venue'->>'country',
        (item->'venue'->>'lat')::double precision,
        (item->'venue'->>'lng')::double precision,
        jsonb_build_object('setlistfm', item->'venue'->>'setlistfm_id')
      )
      on conflict ((external_ids->>'setlistfm')) where created_by is null and external_ids ? 'setlistfm'
      do update set name = excluded.name, city = excluded.city, region = excluded.region,
                    country = excluded.country, lat = excluded.lat, lng = excluded.lng
      returning id into v_venue;
    end if;

    -- event
    insert into public.events (type, name, venue_id, starts_on, external_ids)
    values (
      coalesce((item->>'type')::public.event_type, 'show'),
      coalesce(nullif(item->>'event_name', ''), item->'artist'->>'name'),
      v_venue,
      (item->>'event_date')::date,
      jsonb_strip_nulls(jsonb_build_object('setlistfm', item->>'setlistfm_id', 'tour', item->>'tour'))
    )
    on conflict ((external_ids->>'setlistfm')) where created_by is null and external_ids ? 'setlistfm'
    do update set name = excluded.name, venue_id = excluded.venue_id, starts_on = excluded.starts_on,
                  type = excluded.type, external_ids = excluded.external_ids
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

revoke all on function public.ingest_setlistfm(jsonb) from public, anon, authenticated;
grant execute on function public.ingest_setlistfm(jsonb) to service_role;

-- Housekeeping for the cache (call from a scheduled job; harmless if never called).
create or replace function public.prune_events_cache() returns void
language sql security definer set search_path = '' as $$
  delete from public.events_cache where expires_at < now() - interval '7 days';
$$;
revoke all on function public.prune_events_cache() from public, anon, authenticated;
grant execute on function public.prune_events_cache() to service_role;
