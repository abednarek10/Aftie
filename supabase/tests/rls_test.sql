-- RLS proof: an authenticated user cannot read or modify another user's data.
-- Runs on any Supabase Postgres (`supabase test db` or psql against local stack),
-- and on bare Postgres via scripts/test-rls.sh (which shims the auth schema).
-- Everything happens inside a transaction that is rolled back.

\set ON_ERROR_STOP 1
begin;

-- Tiny assertion helper, visible to the test roles, rolled back at the end.
create schema rls_test;
grant usage on schema rls_test to anon, authenticated;
create function rls_test.ok(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is distinct from true then raise exception 'FAIL: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
grant execute on function rls_test.ok(boolean, text) to anon, authenticated;

-- Expect a statement to be rejected (by RLS / grants), as the current role.
create function rls_test.rejects(sql text, msg text) returns void language plpgsql as $$
begin
  begin
    execute sql;
  exception when insufficient_privilege or check_violation or raise_exception then
    raise notice 'ok - % (rejected: %)', msg, sqlerrm;
    return;
  end;
  raise exception 'FAIL: % (statement was allowed)', msg;
end $$;
grant execute on function rls_test.rejects(text, text) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- Seed (as superuser / service role)
-- ---------------------------------------------------------------------------
insert into auth.users (id, raw_user_meta_data) values
  ('aaaaaaaa-0000-0000-0000-000000000001', '{"full_name":"Alice"}'),
  ('bbbbbbbb-0000-0000-0000-000000000002', '{}');

-- shared catalog event via the real ingest path
select * from public.ingest_setlistfm('[{
  "setlistfm_id":"63de4613","event_date":"2017-07-01","event_name":"","tour":"A Moon Shaped Pool",
  "artist":{"mbid":"a74b1b7f-71a5-4011-9441-d0b5e4122711","name":"Radiohead"},
  "venue":{"setlistfm_id":"6bd6ca6e","name":"Heaton Park","city":"Manchester","region":"England","country":"United Kingdom","lat":53.5,"lng":-2.2}
}]'::jsonb);

-- Alice's private manual event + entries on both
insert into public.venues  (id, name, city, created_by) values ('11111111-0000-0000-0000-00000000000a', 'Alice''s Barn', 'Nowhere', 'aaaaaaaa-0000-0000-0000-000000000001');
insert into public.artists (id, name, created_by)       values ('22222222-0000-0000-0000-00000000000a', 'Alice''s Cousin''s Band', 'aaaaaaaa-0000-0000-0000-000000000001');
insert into public.events  (id, name, venue_id, starts_on, created_by) values
  ('33333333-0000-0000-0000-00000000000a', 'Barn Night', '11111111-0000-0000-0000-00000000000a', '2026-12-31', 'aaaaaaaa-0000-0000-0000-000000000001');
insert into public.event_artists (event_id, artist_id) values ('33333333-0000-0000-0000-00000000000a', '22222222-0000-0000-0000-00000000000a');

insert into public.entries (id, user_id, event_id, status, caption) values
  ('44444444-0000-0000-0000-00000000000a', 'aaaaaaaa-0000-0000-0000-000000000001', '33333333-0000-0000-0000-00000000000a', 'going', 'secret caption'),
  ('44444444-0000-0000-0000-00000000000b', 'aaaaaaaa-0000-0000-0000-000000000001',
     (select id from public.events where external_ids->>'setlistfm' = '63de4613'), 'attended', 'best night ever');

insert into public.analytics_events (user_id, name, properties, occurred_at)
  values ('aaaaaaaa-0000-0000-0000-000000000001', 'show_added', '{"status":"going","source":"manual"}', now());

select rls_test.ok((select count(*) from public.profiles) = 2, 'signup trigger created a profile per user');
select rls_test.ok((select display_name from public.profiles where id = 'aaaaaaaa-0000-0000-0000-000000000001') = 'Alice', 'display name captured from Apple metadata');
select rls_test.ok((select count(*) from public.events_cache) = 0, 'cache starts empty');

-- ---------------------------------------------------------------------------
-- As Bob (authenticated, not the owner)
-- ---------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims to '{"sub":"bbbbbbbb-0000-0000-0000-000000000002","role":"authenticated"}';

select rls_test.ok(auth.uid() = 'bbbbbbbb-0000-0000-0000-000000000002', 'impersonating Bob');
select rls_test.ok((select count(*) from public.entries) = 0, 'Bob cannot read Alice''s entries');
select rls_test.ok((select count(*) from public.entries where id = '44444444-0000-0000-0000-00000000000a') = 0, 'Bob cannot read Alice''s entry by id');
select rls_test.ok((select count(*) from public.profiles) = 1, 'Bob sees only his own profile');
select rls_test.ok((select count(*) from public.analytics_events) = 0, 'Bob cannot read Alice''s analytics');
select rls_test.ok((select count(*) from public.events where id = '33333333-0000-0000-0000-00000000000a') = 0, 'Bob cannot see Alice''s private manual event');
select rls_test.ok((select count(*) from public.venues  where id = '11111111-0000-0000-0000-00000000000a') = 0, 'Bob cannot see Alice''s private venue');
select rls_test.ok((select count(*) from public.artists where id = '22222222-0000-0000-0000-00000000000a') = 0, 'Bob cannot see Alice''s private artist');
select rls_test.ok((select count(*) from public.event_artists where event_id = '33333333-0000-0000-0000-00000000000a') = 0, 'Bob cannot see the lineup of Alice''s private event');
select rls_test.ok((select count(*) from public.events where external_ids->>'setlistfm' = '63de4613') = 1, 'Bob CAN see the shared catalog event');

-- writes against Alice's rows silently affect nothing (RLS filters them out)
update public.entries set caption = 'pwned' where id = '44444444-0000-0000-0000-00000000000a';
delete from public.entries where id = '44444444-0000-0000-0000-00000000000b';
update public.profiles set display_name = 'pwned' where id = 'aaaaaaaa-0000-0000-0000-000000000001';
update public.events set name = 'pwned' where external_ids->>'setlistfm' = '63de4613';

-- forging ownership / referencing invisible rows is rejected outright
select rls_test.rejects($$insert into public.entries (user_id, event_id) values ('aaaaaaaa-0000-0000-0000-000000000001', (select id from public.events where external_ids->>'setlistfm' = '63de4613'))$$,
  'Bob cannot create an entry owned by Alice');
select rls_test.rejects($$insert into public.entries (event_id) values ('33333333-0000-0000-0000-00000000000a')$$,
  'Bob cannot attach an entry to Alice''s private event');
select rls_test.rejects($$insert into public.events (name, starts_on, created_by) values ('x', '2026-01-01', null)$$,
  'Bob cannot write to the shared catalog');
select rls_test.rejects($$insert into public.events (name, starts_on, created_by, venue_id) values ('x', '2026-01-01', 'bbbbbbbb-0000-0000-0000-000000000002', '11111111-0000-0000-0000-00000000000a')$$,
  'Bob cannot reference Alice''s private venue');
select rls_test.rejects($$select * from public.events_cache$$, 'Bob cannot read the events cache');
select rls_test.rejects($$select public.ingest_setlistfm('[]'::jsonb)$$, 'Bob cannot call the service-role ingest function');
select rls_test.rejects($$insert into public.analytics_events (user_id, name, occurred_at) values ('aaaaaaaa-0000-0000-0000-000000000001', 'show_added', now())$$,
  'Bob cannot write analytics as Alice');

-- Bob's own happy path still works
insert into public.entries (event_id, status) values ((select id from public.events where external_ids->>'setlistfm' = '63de4613'), 'attended');
select rls_test.ok((select count(*) from public.entries) = 1, 'Bob can add and read his own entry');
select rls_test.ok((select user_id from public.entries) = 'bbbbbbbb-0000-0000-0000-000000000002', 'user_id defaults to auth.uid()');
select rls_test.rejects($$update public.entries set user_id = 'aaaaaaaa-0000-0000-0000-000000000001'$$, 'Bob cannot hand his entry to Alice');

-- ---------------------------------------------------------------------------
-- As anon
-- ---------------------------------------------------------------------------
reset role;
set local role anon;
set local request.jwt.claims to '{"role":"anon"}';
select rls_test.rejects($$select * from public.entries$$, 'anon cannot read entries');
select rls_test.rejects($$select * from public.events$$, 'anon cannot read the catalog');
select rls_test.rejects($$select * from public.profiles$$, 'anon cannot read profiles');

-- ---------------------------------------------------------------------------
-- Back as superuser: Alice's data is untouched
-- ---------------------------------------------------------------------------
reset role;
select rls_test.ok((select caption from public.entries where id = '44444444-0000-0000-0000-00000000000a') = 'secret caption', 'Alice''s caption survived Bob''s update');
select rls_test.ok((select count(*) from public.entries where user_id = 'aaaaaaaa-0000-0000-0000-000000000001') = 2, 'Alice''s entries survived Bob''s delete');
select rls_test.ok((select display_name from public.profiles where id = 'aaaaaaaa-0000-0000-0000-000000000001') = 'Alice', 'Alice''s profile survived Bob''s update');
select rls_test.ok((select name from public.events where external_ids->>'setlistfm' = '63de4613') = 'Radiohead', 'shared catalog survived Bob''s update');

-- ingest is idempotent: same setlist twice -> same ids
select rls_test.ok(
  (select event_id from public.ingest_setlistfm('[{"setlistfm_id":"63de4613","event_date":"2017-07-01","artist":{"mbid":"a74b1b7f-71a5-4011-9441-d0b5e4122711","name":"Radiohead"},"venue":{"setlistfm_id":"6bd6ca6e","name":"Heaton Park"}}]'::jsonb))
  = (select id from public.events where external_ids->>'setlistfm' = '63de4613'),
  'ingest_setlistfm is idempotent');
select rls_test.ok((select count(*) from public.artists where created_by is null) = 1, 'no duplicate catalog artists');

-- ===========================================================================
-- STAGE 2 (20261208000000_stage2_catalog_and_ingest.sql)
-- ===========================================================================
-- Named ids for readability inside dynamic SQL (psql variables don't interpolate there).
create table rls_test.ids (name text primary key, id uuid not null);
grant select on rls_test.ids to anon, authenticated;
create function rls_test.id(n text) returns uuid language sql stable as $$ select id from rls_test.ids where name = n $$;
grant execute on function rls_test.id(text) to anon, authenticated;

insert into auth.users (id) values ('cccccccc-0000-0000-0000-000000000003'); -- Carol
insert into rls_test.ids values
  ('alice', 'aaaaaaaa-0000-0000-0000-000000000001'),
  ('bob',   'bbbbbbbb-0000-0000-0000-000000000002'),
  ('carol', 'cccccccc-0000-0000-0000-000000000003');

select rls_test.ok((select count(*) from public.user_settings) = 3, 'every profile gets a settings row');
select rls_test.ok((select not aggregate_opt_in and not notify_tour_alerts and aggregate_opt_in_at is null
                    from public.user_settings where user_id = rls_test.id('alice')), 'aggregate opt-in and tour alerts are OFF by default');
select rls_test.ok((select source from public.events where external_ids->>'setlistfm' = '63de4613') = 'setlistfm', 'setlist.fm rows carry provenance');
select rls_test.ok((select source from public.events where id = '33333333-0000-0000-0000-00000000000a') = 'user', 'manual rows are user-sourced');
select rls_test.ok(exists (select 1 from public.events e join public.event_series s on s.id = e.series_id
                           where e.external_ids->>'setlistfm' = '63de4613' and s.kind = 'tour' and s.name = 'A Moon Shaped Pool' and s.created_by is null),
  'setlist.fm tour name becomes a shared tour series');
select rls_test.ok((select recapped_at is not null from public.entries where id = '44444444-0000-0000-0000-00000000000a'), 'recapped_at stamped when a caption exists');
select rls_test.rejects($$update public.events set external_ids = '{"setlistfm": 42}' where id = '33333333-0000-0000-0000-00000000000a'$$,
  'external_ids values must stay strings (Stage 1 clients decode [String: String?])');
select rls_test.rejects($$update public.events set external_ids = '{"spotify_popularity": "9"}' where id = '33333333-0000-0000-0000-00000000000a'$$,
  'external_ids keys come from the registry only');

-- Ticketmaster ingest, including cross-source dedupe against the setlist.fm rows above
select from public.ingest_ticketmaster('[
  {"tm_id":"TM-HEATON-2017","name":"Radiohead: A Moon Shaped Pool","local_date":"2017-07-01",
   "starts_at":"2017-07-01T19:30:00+01:00","doors_at":"2017-07-01T16:00:00+01:00",
   "ticket_url":"https://www.ticketmaster.co.uk/event/heaton","image_url":"https://s1.ticketm.net/heaton.jpg",
   "venue":{"tm_id":"TMV-HEATON","name":"Heaton Park","city":"Manchester","country":"United Kingdom","lat":53.53,"lng":-2.25,"timezone":"Europe/London"},
   "attractions":[{"tm_id":"TMA-RADIOHEAD","mbid":"a74b1b7f-71a5-4011-9441-d0b5e4122711","name":"Radiohead"}]},
  {"tm_id":"TM-COOP-2027","name":"Radiohead","local_date":"2027-06-01","starts_at":"2027-06-01T20:00:00+01:00",
   "venue":{"tm_id":"TMV-COOP","name":"Co-op Live","city":"Manchester","country":"United Kingdom","lat":53.48,"lng":-2.20,"timezone":"Europe/London"},
   "attractions":[{"tm_id":"TMA-RADIOHEAD","name":"Radiohead"},{"tm_id":"TMA-OPENER","name":"Opener Band"}]},
  {"tm_id":"TM-LA-2027","name":"Radiohead","local_date":"2027-06-20",
   "venue":{"tm_id":"TMV-BOWL","name":"Hollywood Bowl","city":"Los Angeles","country":"United States","lat":34.11,"lng":-118.34,"timezone":"America/Los_Angeles"},
   "attractions":[{"tm_id":"TMA-RADIOHEAD","name":"Radiohead"}]},
  {"tm_id":"TM-FEST-2027","type":"festival","name":"Aftie Fest 2027","local_date":"2027-07-09","end_date":"2027-07-11",
   "venue":{"tm_id":"TMV-FIELD","name":"Worthy Farm","city":"Pilton","country":"United Kingdom","lat":51.15,"lng":-2.58,"timezone":"Europe/London"},
   "attractions":[{"tm_id":"TMA-RADIOHEAD","name":"Radiohead"},{"tm_id":"TMA-OPENER","name":"Opener Band"}]},
  {"tm_id":"TM-OLD-ORPHAN","name":"Forgotten Night","local_date":"2020-02-01",
   "venue":{"tm_id":"TMV-ORPHAN","name":"Orphan Hall","city":"Leeds"},
   "attractions":[{"tm_id":"TMA-ORPHAN","name":"Orphan Act"}]},
  {"tm_id":"TM-OLD-KEPT","name":"Kept Night","local_date":"2020-03-01",
   "ticket_url":"https://www.ticketmaster.com/kept","image_url":"https://s1.ticketm.net/kept.jpg",
   "venue":{"tm_id":"TMV-KEPT","name":"Kept Hall","city":"Leeds"},
   "attractions":[{"tm_id":"TMA-KEPT","name":"Kept Act"}]}
]'::jsonb);

insert into rls_test.ids
  select 'radiohead', id from public.artists where external_ids->>'mbid' = 'a74b1b7f-71a5-4011-9441-d0b5e4122711' union all
  select 'opener',    id from public.artists where external_ids->>'ticketmaster' = 'TMA-OPENER' union all
  select 'heaton',    id from public.events  where external_ids->>'setlistfm' = '63de4613' union all
  select 'coop',      id from public.events  where external_ids->>'ticketmaster' = 'TM-COOP-2027' union all
  select 'la',        id from public.events  where external_ids->>'ticketmaster' = 'TM-LA-2027' union all
  select 'fest',      id from public.events  where external_ids->>'ticketmaster' = 'TM-FEST-2027' union all
  select 'kept',      id from public.events  where external_ids->>'ticketmaster' = 'TM-OLD-KEPT';

select rls_test.ok((select external_ids->>'ticketmaster' from public.events where id = rls_test.id('heaton')) = 'TM-HEATON-2017',
  'TM ingest merges into the existing setlist.fm event (same venue, day, headliner)');
select rls_test.ok((select count(*) from public.venues where lower(name) = 'heaton park') = 1, 'TM venue merged with the setlist.fm venue (no duplicate)');
select rls_test.ok((select external_ids->>'ticketmaster' from public.artists where id = rls_test.id('radiohead')) = 'TMA-RADIOHEAD', 'TM attraction joined to the artist by MBID');
select rls_test.ok((select count(*) from public.artists where created_by is null and lower(name) = 'radiohead') = 1, 'no duplicate Radiohead after TM ingest');
select rls_test.ok((select name = 'Radiohead' and starts_at = '2017-07-01T18:30:00Z' and doors_at is not null
                    from public.events where id = rls_test.id('heaton')), 'TM adds times but setlist.fm keeps ownership of its facts');
select rls_test.ok((select type = 'festival' and ends_on = '2027-07-11' from public.events where id = rls_test.id('fest')), 'festival ingested as a multi-day event');
select rls_test.ok((select array_agg(artist_id order by billing_order) from public.event_artists where event_id = rls_test.id('coop'))
                   = array[rls_test.id('radiohead'), rls_test.id('opener')], 'TM lineup keeps billing order');
select from public.ingest_ticketmaster('[{"tm_id":"TM-COOP-2027","name":"Radiohead","local_date":"2027-06-01","status":"rescheduled","venue":{"tm_id":"TMV-COOP","name":"Co-op Live","city":"Manchester"},"attractions":[{"tm_id":"TMA-RADIOHEAD","name":"Radiohead"}]}]'::jsonb);
select rls_test.ok((select count(*) from public.events where external_ids ? 'ticketmaster') = 6, 'ingest_ticketmaster is idempotent');
select rls_test.ok((select status from public.events where id = rls_test.id('coop')) = 'rescheduled', 'TM refresh updates status');
select from public.ingest_setlistfm('[{"setlistfm_id":"63de4613","event_date":"2017-07-01","artist":{"mbid":"a74b1b7f-71a5-4011-9441-d0b5e4122711","name":"Radiohead"},"venue":{"setlistfm_id":"6bd6ca6e","name":"Heaton Park"}}]'::jsonb);
select rls_test.ok((select external_ids ? 'ticketmaster' from public.events where id = rls_test.id('heaton')), 'setlist.fm refresh no longer wipes other sources'' ids');
select rls_test.rejects($$update public.events set starts_at = '2017-09-01T20:00:00Z' where id = rls_test.id('heaton')$$, 'a start instant far from the show day is rejected');

-- Alice: settings, alerts, follow, photo, private timetable, private series
update public.user_settings set notify_tour_alerts = true, home_city = 'Manchester', home_lat = 53.48, home_lng = -2.24, aggregate_opt_in = true
  where user_id = rls_test.id('alice');
insert into public.push_tokens (user_id, token) values (rls_test.id('alice'), repeat('ab', 32));
insert into public.artist_follows (user_id, artist_id, source) values (rls_test.id('alice'), rls_test.id('radiohead'), 'seen');
insert into public.entry_photos (user_id, entry_id, cloud_identifier) values (rls_test.id('alice'), '44444444-0000-0000-0000-00000000000a', 'ALICE-CLOUD-ID-1');
insert into public.performances (event_id, artist_id, day, stage, starts_at, ends_at, created_by)
  values (rls_test.id('fest'), rls_test.id('radiohead'), '2027-07-10', 'Pyramid', '2027-07-10T20:00:00Z', '2027-07-10T22:00:00Z', rls_test.id('alice'));
insert into public.performances (event_id, artist_id, day, stage, source, fetched_at)
  values (rls_test.id('fest'), rls_test.id('opener'), '2027-07-09', 'Other', 'ticketmaster', now()); -- shared per-day lineup, time unknown
insert into public.event_series (id, kind, name, created_by) values ('55555555-0000-0000-0000-00000000000a', 'residency', 'Barn residency', rls_test.id('alice'));
insert into public.artist_follows (user_id, artist_id, source) values (rls_test.id('alice'), rls_test.id('opener'), 'manual');
delete from public.artist_follows where user_id = rls_test.id('alice') and artist_id = rls_test.id('opener');
select rls_test.ok((select count(*) from public.sync_tombstones where user_id = rls_test.id('alice') and entity = 'artist_follow' and row_id = rls_test.id('opener')) = 1,
  'deleting a user-owned row writes a tombstone for sync');

select rls_test.ok((select home_lat = 53.5 and home_lng = -2.2 from public.user_settings where user_id = rls_test.id('alice')), 'home location is stored coarse (~11 km)');
select rls_test.ok((select aggregate_opt_in_at is not null from public.user_settings where user_id = rls_test.id('alice')), 'opt-in is timestamped');
select rls_test.ok(public.enqueue_tour_alerts(array[rls_test.id('coop'), rls_test.id('la'), rls_test.id('fest')]) = 1, 'tour alert queued only for the nearby show');
select rls_test.ok((select event_id from public.notifications_outbox where user_id = rls_test.id('alice')) = rls_test.id('coop'), 'Alice is alerted about Co-op Live, not LA or a field 260 km away');
select rls_test.ok((select status from public.notifications_outbox where user_id = rls_test.id('alice')) = 'queued', 'queued alerts start as queued');
select rls_test.ok(public.enqueue_tour_alerts(array[rls_test.id('coop')]) = 0, 'tour alerts are queued once per user and show');
select rls_test.rejects($$insert into public.performances (event_id, artist_id, day, created_by) values (rls_test.id('fest'), rls_test.id('opener'), '2027-08-01', rls_test.id('alice'))$$,
  'a set outside the festival''s days is rejected');

-- ---------------------------------------------------------------------------
-- Stage 2 as Bob
-- ---------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims to '{"sub":"bbbbbbbb-0000-0000-0000-000000000002","role":"authenticated"}';

select rls_test.ok((select count(*) from public.user_settings) = 1 and (select user_id from public.user_settings) = rls_test.id('bob'), 'Bob sees only his own settings');
select rls_test.ok((select count(*) from public.artist_follows) = 0, 'Bob cannot read Alice''s follows');
select rls_test.ok((select count(*) from public.push_tokens) = 0, 'Bob cannot read Alice''s push tokens');
select rls_test.ok((select count(*) from public.entry_photos) = 0, 'Bob cannot read Alice''s photo references');
select rls_test.ok((select count(*) from public.notifications_outbox) = 0, 'Bob cannot read Alice''s notifications');
select rls_test.ok((select count(*) from public.performances where created_by is not null) = 0, 'Bob cannot see Alice''s private timetable');
select rls_test.ok((select count(*) from public.performances where created_by is null) = 1, 'Bob CAN see the shared festival lineup');
select rls_test.ok((select count(*) from public.event_series where kind = 'tour') = 1, 'Bob CAN see shared tour series');
select rls_test.ok((select count(*) from public.event_series where id = '55555555-0000-0000-0000-00000000000a') = 0, 'Bob cannot see Alice''s private series');
select rls_test.ok((select count(*) from public.catalog_redirects) >= 0, 'Bob can read catalog redirects (public facts)');
select rls_test.ok((select count(*) from public.aggregate_contributions) = 0, 'Bob cannot read others'' aggregate contributions');
select rls_test.ok((select count(*) from public.sync_tombstones) = 0, 'Bob cannot read Alice''s tombstones');

-- silent no-ops against Alice's rows
update public.user_settings set aggregate_opt_in = false, notify_tour_alerts = false where user_id = rls_test.id('alice');
delete from public.artist_follows where user_id = rls_test.id('alice');
delete from public.push_tokens;
delete from public.entry_photos;
update public.performances set stage = 'pwned' where event_id = rls_test.id('fest');
delete from public.event_series where id = '55555555-0000-0000-0000-00000000000a';

-- forged ownership / shared writes / service-only surfaces
select rls_test.rejects($$insert into public.user_settings (user_id) values ('aaaaaaaa-0000-0000-0000-000000000001')$$, 'Bob cannot create settings as Alice');
select rls_test.rejects($$insert into public.artist_follows (user_id, artist_id) values ('aaaaaaaa-0000-0000-0000-000000000001', rls_test.id('radiohead'))$$, 'Bob cannot follow as Alice');
select rls_test.rejects($$insert into public.artist_follows (artist_id) values ('22222222-0000-0000-0000-00000000000a')$$, 'Bob cannot follow Alice''s private artist');
select rls_test.rejects($$insert into public.artist_follows (artist_id, source) values (rls_test.id('radiohead'), 'seen')$$, 'derived follows need tour alerts on');
select rls_test.rejects($$insert into public.push_tokens (token) values (repeat('cd', 32))$$, 'no push token is stored while tour alerts are off');
select rls_test.rejects($$select public.register_push_token(repeat('cd', 32))$$, 'register_push_token refuses while tour alerts are off');
select rls_test.rejects($$insert into public.push_tokens (user_id, token) values ('aaaaaaaa-0000-0000-0000-000000000001', repeat('cd', 32))$$, 'Bob cannot store a token for Alice');
select rls_test.rejects($$insert into public.entry_photos (entry_id, cloud_identifier) values ('44444444-0000-0000-0000-00000000000a', 'x')$$, 'Bob cannot attach a photo to Alice''s entry');
select rls_test.rejects($$insert into public.performances (event_id, artist_id, day, source) values (rls_test.id('fest'), rls_test.id('radiohead'), '2027-07-11', 'consensus')$$, 'Bob cannot write shared set times');
select rls_test.rejects($$insert into public.performances (event_id, artist_id, day, created_by) values ('33333333-0000-0000-0000-00000000000a', '22222222-0000-0000-0000-00000000000a', '2026-12-31', 'bbbbbbbb-0000-0000-0000-000000000002')$$,
  'Bob cannot add set times to Alice''s private event');
select rls_test.rejects($$insert into public.event_series (kind, name, source) values ('tour', 'Fake Tour', 'setlistfm')$$, 'Bob cannot write shared series');
select rls_test.rejects($$insert into public.events (name, starts_on, created_by, series_id) values ('x', '2026-01-01', 'bbbbbbbb-0000-0000-0000-000000000002', '55555555-0000-0000-0000-00000000000a')$$,
  'Bob cannot point his event at Alice''s private series');
select rls_test.rejects($$insert into public.events (name, starts_on, created_by, source) values ('x', '2026-01-01', 'bbbbbbbb-0000-0000-0000-000000000002', 'ticketmaster')$$, 'a private row cannot claim a licensed source');
select rls_test.rejects($$insert into public.catalog_redirects (kind, from_id, to_id) values ('event', gen_random_uuid(), gen_random_uuid())$$, 'Bob cannot write catalog redirects');
select rls_test.rejects($$insert into public.aggregate_cells (cycle_id, metric, event_id, value, contributors) values (gen_random_uuid(), 'event_attendance', rls_test.id('heaton'), 1, 50)$$, 'Bob cannot write aggregates');
select rls_test.rejects($$insert into public.aggregate_contributions (cycle_id, user_id) values (gen_random_uuid(), 'bbbbbbbb-0000-0000-0000-000000000002')$$, 'Bob cannot forge aggregate contributions');
select rls_test.rejects($$insert into public.notifications_outbox (user_id, kind, event_id) values ('bbbbbbbb-0000-0000-0000-000000000002', 'tour_alert', rls_test.id('coop'))$$, 'Bob cannot write the notification outbox');
select rls_test.rejects($$select * from public.parse_quota$$, 'parse_quota is service-role only');
select rls_test.rejects($$select * from public.aggregate_cycles$$, 'aggregate_cycles is service-role only');
select rls_test.rejects($$select * from public.rate_buckets$$, 'rate_buckets is service-role only');
select rls_test.rejects($$select * from public.upstream_budget$$, 'upstream_budget is service-role only');
select rls_test.rejects($$select * from public.client_diagnostics$$, 'nobody can read diagnostics back, not even their sender');
select rls_test.rejects($$insert into public.sync_tombstones (user_id, entity, row_id, row_version) values ('bbbbbbbb-0000-0000-0000-000000000002', 'entry', gen_random_uuid(), 1)$$, 'Bob cannot forge tombstones');
select rls_test.rejects($$select nextval('public.row_version_seq')$$, 'clients cannot draw from the row_version sequence');
select rls_test.rejects($$select from public.ingest_ticketmaster('[]'::jsonb)$$, 'Bob cannot call ingest_ticketmaster');
select rls_test.rejects($$select public.merge_catalog('event', gen_random_uuid(), gen_random_uuid())$$, 'Bob cannot call merge_catalog');
select rls_test.rejects($$select public.evict_licensed_catalog()$$, 'Bob cannot call evict_licensed_catalog');
select rls_test.rejects($$select public.enqueue_tour_alerts('{}'::uuid[])$$, 'Bob cannot call enqueue_tour_alerts');
select rls_test.rejects($$select public.promote_set_time_consensus()$$, 'Bob cannot call promote_set_time_consensus');
select rls_test.rejects($$select public.run_aggregate_cycle()$$, 'Bob cannot call run_aggregate_cycle');
select rls_test.rejects($$select public.consume_parse_quota('bbbbbbbb-0000-0000-0000-000000000002')$$, 'Bob cannot call consume_parse_quota');
select rls_test.rejects($$select public.prune_stage2()$$, 'Bob cannot call prune_stage2');
select rls_test.rejects($$select public.catalog_match_venue('Heaton Park', 'Manchester', 'jambase')$$, 'Bob cannot call catalog matching helpers');

-- Bob's own happy paths
update public.user_settings set aggregate_opt_in = true, aggregate_opt_in_at = '2000-01-01', home_lat = 40.7128, home_lng = -74.0060
  where user_id = rls_test.id('bob');
select rls_test.ok((select aggregate_opt_in_at > now() - interval '1 minute' from public.user_settings), 'opt-in time is stamped by the server, not the client');
select rls_test.ok((select home_lat = 40.7 and home_lng = -74.0 from public.user_settings), 'precise coordinates are rounded to city level');
select rls_test.rejects($$update public.user_settings set user_id = 'aaaaaaaa-0000-0000-0000-000000000001'$$, 'Bob cannot hand his settings to Alice');
insert into public.artist_follows (artist_id) values (rls_test.id('radiohead'));
select rls_test.ok((select count(*) from public.artist_follows) = 1, 'Bob can follow a shared artist manually');
update public.user_settings set notify_tour_alerts = true;
select public.register_push_token(repeat('AB', 32));
select rls_test.ok((select count(*) from public.push_tokens) = 1, 'Bob can register a push token once alerts are on');
insert into public.artist_follows (artist_id, source) values (rls_test.id('opener'), 'seen');
insert into public.entry_photos (entry_id, cloud_identifier) values ((select id from public.entries), 'BOB-CLOUD-ID-1');
select rls_test.ok((select count(*) from public.entry_photos) = 1, 'Bob can attach a photo reference to his own entry');
insert into public.entry_photos (entry_id, cloud_identifier) values ((select id from public.entries), 'BOB-TEMP');
delete from public.entry_photos where cloud_identifier = 'BOB-TEMP';
select rls_test.ok((select count(*) from public.sync_tombstones where entity = 'entry_photo') = 1, 'Bob reads his own tombstone after a delete');
update public.user_settings set row_version = 1;
select rls_test.ok((select row_version > 1 from public.user_settings), 'clients cannot set row_version');
insert into public.client_diagnostics (app_version, os_version, device_class, kind, signature) values ('1.2.0 (45)', '17.5', 'iphone', 'hang', 'MainThread:ShowStore.save');
insert into public.performances (event_id, artist_id, day, stage, starts_at, ends_at, created_by)
  values (rls_test.id('fest'), rls_test.id('radiohead'), '2027-07-10', 'Pyramid', '2027-07-10T20:00:00Z', '2027-07-10T22:00:00Z', rls_test.id('bob'));
select rls_test.ok((select count(*) from public.performances where created_by = rls_test.id('bob')) = 1, 'Bob can save his own parsed timetable');
update public.entries set sets_planned = array[rls_test.id('radiohead')], rating = 9;
select rls_test.ok((select recapped_at is not null from public.entries), 'rating stamps recapped_at');
update public.entries set recapped_at = '2000-01-01';
select rls_test.ok((select recapped_at > now() - interval '1 minute' from public.entries), 'clients cannot backdate recapped_at');
update public.user_settings set notify_tour_alerts = false;
select rls_test.ok((select count(*) from public.push_tokens) = 0, 'turning tour alerts off deletes push tokens');
select rls_test.ok((select array_agg(source) from public.artist_follows) = array['manual'::public.follow_source], 'turning alerts off drops derived follows, keeps manual ones');

-- ---------------------------------------------------------------------------
-- Stage 2 as anon
-- ---------------------------------------------------------------------------
reset role;
set local role anon;
set local request.jwt.claims to '{"role":"anon"}';
select rls_test.rejects($$select * from public.user_settings$$,           'anon cannot read user_settings');
select rls_test.rejects($$select * from public.artist_follows$$,          'anon cannot read artist_follows');
select rls_test.rejects($$select * from public.push_tokens$$,             'anon cannot read push_tokens');
select rls_test.rejects($$select * from public.notifications_outbox$$,    'anon cannot read notifications_outbox');
select rls_test.rejects($$select * from public.entry_photos$$,            'anon cannot read entry_photos');
select rls_test.rejects($$select * from public.performances$$,            'anon cannot read performances');
select rls_test.rejects($$select * from public.event_series$$,            'anon cannot read event_series');
select rls_test.rejects($$select * from public.catalog_redirects$$,       'anon cannot read catalog_redirects');
select rls_test.rejects($$select * from public.parse_quota$$,             'anon cannot read parse_quota');
select rls_test.rejects($$select * from public.aggregate_cycles$$,        'anon cannot read aggregate_cycles');
select rls_test.rejects($$select * from public.aggregate_contributions$$, 'anon cannot read aggregate_contributions');
select rls_test.rejects($$select * from public.aggregate_cells$$,         'anon cannot read aggregate_cells');
select rls_test.rejects($$insert into public.user_settings (user_id) values (gen_random_uuid())$$, 'anon cannot write settings');
select rls_test.rejects($$select public.register_push_token(repeat('ab', 32))$$, 'anon cannot register a push token');
select rls_test.rejects($$select * from public.sync_tombstones$$,         'anon cannot read sync_tombstones');
select rls_test.rejects($$select * from public.rate_buckets$$,            'anon cannot read rate_buckets');
select rls_test.rejects($$select * from public.upstream_budget$$,         'anon cannot read upstream_budget');
select rls_test.rejects($$insert into public.client_diagnostics (app_version, os_version, device_class, kind) values ('1.0', '17.0', 'iphone', 'crash')$$, 'anon cannot file diagnostics');

-- ---------------------------------------------------------------------------
-- Stage 2, back as superuser / service role
-- ---------------------------------------------------------------------------
reset role;
select rls_test.ok((select aggregate_opt_in and notify_tour_alerts from public.user_settings where user_id = rls_test.id('alice')), 'Alice''s settings survived Bob''s update');
select rls_test.ok((select count(*) from public.artist_follows where user_id = rls_test.id('alice')) = 1, 'Alice''s follow survived Bob''s delete');
select rls_test.ok((select count(*) from public.entry_photos where user_id = rls_test.id('alice')) = 1, 'Alice''s photo reference survived Bob''s delete');
select rls_test.ok((select stage from public.performances where created_by = rls_test.id('alice')) = 'Pyramid', 'Alice''s timetable survived Bob''s update');
select rls_test.ok((select count(*) from public.event_series where id = '55555555-0000-0000-0000-00000000000a') = 1, 'Alice''s private series survived Bob''s delete');
select rls_test.ok((select count(*) from public.push_tokens where user_id = rls_test.id('alice')) = 0,
  'a device re-registered by Bob stops receiving Alice''s alerts');

select rls_test.ok((select count(*) from public.client_diagnostics) = 1, 'Bob''s diagnostic arrived (with no user id)');
select rls_test.ok(not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'client_diagnostics' and column_name like '%user%'),
  'client_diagnostics has no user column');
create temp table v as select row_version from public.events where id = rls_test.id('heaton');
insert into public.event_artists (event_id, artist_id, billing_order) values (rls_test.id('heaton'), rls_test.id('opener'), 1);
select rls_test.ok((select row_version from public.events where id = rls_test.id('heaton')) > (select row_version from v), 'a lineup change bumps its event''s row_version');
delete from public.event_artists where event_id = rls_test.id('heaton') and artist_id = rls_test.id('opener');

-- set-time consensus: 2 users is not enough, 3 is
select rls_test.ok(public.promote_set_time_consensus() = 0, 'two agreeing timetables are not promoted');
insert into public.performances (event_id, artist_id, day, stage, starts_at, ends_at, created_by)
  values (rls_test.id('fest'), rls_test.id('radiohead'), '2027-07-10', 'Pyramid', '2027-07-10T20:00:00Z', '2027-07-10T22:00:00Z', rls_test.id('carol'));
select rls_test.ok((select not aggregate_opt_in from public.user_settings where user_id = rls_test.id('carol')), 'Carol has not opted in');
select rls_test.ok(public.promote_set_time_consensus() = 0, 'a non-opted-in user''s private timetable never counts toward consensus');
select rls_test.ok(not exists (select 1 from public.performances where created_by is null and source = 'consensus'), 'nothing was promoted from Carol''s timetable');
update public.user_settings set aggregate_opt_in = true where user_id = rls_test.id('carol');
select rls_test.ok(public.promote_set_time_consensus() = 1, 'three agreeing OPTED-IN timetables are promoted');
update public.user_settings set aggregate_opt_in = false where user_id = rls_test.id('carol');
select rls_test.ok((select count(*) from public.performances where created_by is null and source = 'consensus' and artist_id = rls_test.id('radiohead')) = 1,
  'the promoted set time is a shared row with no user linkage');
select rls_test.ok(public.promote_set_time_consensus() = 0, 'consensus promotion is idempotent');

-- licensing eviction
insert into public.entries (user_id, event_id, status) values (rls_test.id('carol'), rls_test.id('kept'), 'attended');
select rls_test.ok((select (events_deleted, events_minimised, artists_deleted, venues_deleted) = (1, 2, 1, 1) from public.evict_licensed_catalog()),
  'eviction: 1 unreferenced TM event deleted, 2 referenced past events minimised, orphans removed');
select rls_test.ok(not exists (select 1 from public.events where external_ids->>'ticketmaster' = 'TM-OLD-ORPHAN'), 'unreferenced past TM event is gone');
select rls_test.ok(not exists (select 1 from public.artists where external_ids->>'ticketmaster' = 'TMA-ORPHAN'), 'its TM-only artist is gone');
select rls_test.ok((select ticket_url is null and image_url is null and external_ids->>'ticketmaster' = 'TM-OLD-KEPT' and name = 'Kept Night'
                    from public.events where id = rls_test.id('kept')), 'a past TM event a user logged keeps only the fact tuple and ids');
select rls_test.ok((select ticket_url is null from public.events where id = rls_test.id('heaton')), 'TM content dropped from a past multi-source event');
select rls_test.ok(exists (select 1 from public.events where id = rls_test.id('coop')), 'upcoming TM events are kept');
select rls_test.ok(not exists (select 1 from public.sync_tombstones where entity in ('event', 'artist', 'venue')), 'catalog eviction writes no user tombstones');

-- event merge: Bob and Carol logged a duplicate of the Heaton Park night
insert into public.events (id, name, venue_id, starts_on, external_ids, source, fetched_at)
  select '66666666-0000-0000-0000-00000000000a', 'Radiohead dup', venue_id, starts_on, '{"setlistfm":"dup-1"}', 'setlistfm', now()
  from public.events where id = rls_test.id('heaton');
insert into public.entries (user_id, event_id, status, caption) values
  (rls_test.id('bob'),   '66666666-0000-0000-0000-00000000000a', 'going', 'bob remembers the rain'),
  (rls_test.id('carol'), '66666666-0000-0000-0000-00000000000a', 'attended', 'carol was there');
insert into public.entry_photos (user_id, entry_id, cloud_identifier)
  select rls_test.id('bob'), id, 'BOB-CLOUD-ID-2' from public.entries where event_id = '66666666-0000-0000-0000-00000000000a' and user_id = rls_test.id('bob');
select public.merge_catalog('event', '66666666-0000-0000-0000-00000000000a', rls_test.id('heaton'));
select rls_test.ok(not exists (select 1 from public.events where id = '66666666-0000-0000-0000-00000000000a'), 'duplicate event merged away');
select rls_test.ok((select count(*) = 1 and bool_and(status = 'attended' and rating = 9 and caption = 'bob remembers the rain')
                    from public.entries where user_id = rls_test.id('bob') and event_id = rls_test.id('heaton')),
  'Bob''s two entries combine: attended wins, rating and caption both kept');
select rls_test.ok((select count(*) from public.entry_photos where user_id = rls_test.id('bob')) = 2, 'Bob''s photo references follow the merge');
select rls_test.ok((select caption from public.entries where user_id = rls_test.id('carol') and event_id = rls_test.id('heaton')) = 'carol was there', 'Carol''s entry moved to the survivor');
select rls_test.ok((select to_id from public.catalog_redirects where kind = 'event' and from_id = '66666666-0000-0000-0000-00000000000a') = rls_test.id('heaton'), 'merge leaves a redirect');
select rls_test.ok((select count(*) from public.sync_tombstones where user_id = rls_test.id('bob') and entity = 'entry') = 1,
  'Bob''s folded duplicate entry leaves a tombstone, so his other devices drop it');

-- artist merge
insert into public.artists (id, name, external_ids, source, fetched_at) values ('77777777-0000-0000-0000-00000000000a', 'Radiohead.', '{"wikidata":"Q44190"}', 'setlistfm', now());
insert into public.entries (user_id, event_id, status, sets_seen) values (rls_test.id('carol'), rls_test.id('fest'), 'going', array['77777777-0000-0000-0000-00000000000a'::uuid]);
insert into public.artist_follows (user_id, artist_id) values (rls_test.id('carol'), '77777777-0000-0000-0000-00000000000a');
select public.merge_catalog('artist', '77777777-0000-0000-0000-00000000000a', rls_test.id('radiohead'));
select rls_test.ok((select sets_seen from public.entries where user_id = rls_test.id('carol') and event_id = rls_test.id('fest')) = array[rls_test.id('radiohead')],
  'sets_seen re-pointed to the surviving artist');
select rls_test.ok(exists (select 1 from public.artist_follows where user_id = rls_test.id('carol') and artist_id = rls_test.id('radiohead')), 'follows re-pointed to the surviving artist');
select rls_test.ok((select external_ids->>'wikidata' from public.artists where id = rls_test.id('radiohead')) = 'Q44190', 'survivor gains the duplicate''s external ids');
select rls_test.rejects($$select public.merge_catalog('artist', '22222222-0000-0000-0000-00000000000a', rls_test.id('radiohead'))$$, 'private rows are never merged into the catalog');

-- a Stage 1 client's offline outbox still holds the merged-away ids
set local role authenticated;
set local request.jwt.claims to '{"sub":"cccccccc-0000-0000-0000-000000000003","role":"authenticated"}';
insert into public.entries (event_id, status, caption) values ('66666666-0000-0000-0000-00000000000a', 'attended', 'offline edit')
  on conflict (user_id, event_id) do update set caption = excluded.caption, status = excluded.status;
select rls_test.ok((select caption from public.entries where event_id = rls_test.id('heaton')) = 'offline edit', 'stale event id in a Stage 1 upsert lands on the survivor');
insert into public.performances (event_id, artist_id, day, created_by) values (rls_test.id('fest'), '77777777-0000-0000-0000-00000000000a', '2027-07-11', rls_test.id('carol'));
select rls_test.ok((select artist_id from public.performances where created_by = rls_test.id('carol') and day = '2027-07-11') = rls_test.id('radiohead'),
  'stale artist id resolves through the redirect');
reset role;

-- aggregates: k >= 50, opt-in only, recomputed from scratch
insert into auth.users (id) select ('eeeeeeee-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid from generate_series(1, 47) g;
update public.user_settings set aggregate_opt_in = true where user_id::text like 'eeeeeeee-%';
insert into public.entries (user_id, event_id, status, rating)
  select ('eeeeeeee-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, rls_test.id('heaton'), 'attended', 8 from generate_series(1, 47) g;
-- opted in and attended Heaton: Alice + Bob + 47 = 49. Carol attended but never opted in.
select from public.run_aggregate_cycle();
select rls_test.ok((select count(*) from public.aggregate_cells) = 0, 'no cell is published below k = 50');
select rls_test.ok(public.run_aggregate_cycle(5) is not null and (select count(*) from public.aggregate_cells) = 0, 'k cannot be lowered below 50');
insert into auth.users (id) values ('eeeeeeee-0000-0000-0000-000000000048');
update public.user_settings set aggregate_opt_in = true where user_id = 'eeeeeeee-0000-0000-0000-000000000048';
insert into public.entries (user_id, event_id, status) values ('eeeeeeee-0000-0000-0000-000000000048', rls_test.id('heaton'), 'attended');
select from public.run_aggregate_cycle();
select rls_test.ok((select value = 50 and contributors = 50 from public.aggregate_cells where metric = 'event_attendance' and event_id = rls_test.id('heaton')),
  'at 50 opted-in attendees the attendance cell is published (bucketed)');
select rls_test.ok(not exists (select 1 from public.aggregate_cells where metric = 'event_avg_rating'), 'the rating cell needs 50 raters, not 50 attendees');
select rls_test.ok((select count(distinct cycle_id) from public.aggregate_cells) = 1, 'only the latest cycle is published');
select rls_test.ok(exists (select 1 from public.aggregate_contributions c join public.aggregate_cycles y on y.id = c.cycle_id
                           where c.user_id = rls_test.id('alice') and y.id = (select cycle_id from public.aggregate_cells limit 1)), 'Alice''s contribution is logged');
select rls_test.ok(not exists (select 1 from public.aggregate_contributions where user_id = rls_test.id('carol')), 'Carol never opted in, so she never contributes');
select rls_test.ok(not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'aggregate_cells' and column_name like '%user%'),
  'aggregate_cells has no user column at all');
set local role authenticated;
set local request.jwt.claims to '{"sub":"bbbbbbbb-0000-0000-0000-000000000002","role":"authenticated"}';
select rls_test.ok((select count(*) from public.aggregate_cells) > 0, 'signed-in users can read published aggregates');
select rls_test.ok((select count(*) >= 1 and bool_and(user_id = rls_test.id('bob')) from public.aggregate_contributions), 'Bob sees only his own contribution log');
reset role;
update public.user_settings set aggregate_opt_in = false where user_id = rls_test.id('alice');
select rls_test.ok((select aggregate_opt_in_at is null from public.user_settings where user_id = rls_test.id('alice')), 'opt-out clears the consent timestamp');
select from public.run_aggregate_cycle();
select rls_test.ok((select count(*) from public.aggregate_cells) = 0, 'Alice''s opt-out drops the cell below k at the next cycle');
select rls_test.rejects($$insert into public.aggregate_cells (cycle_id, metric, event_id, value, contributors) values ((select id from public.aggregate_cycles limit 1), 'event_attendance', rls_test.id('heaton'), 49, 49)$$,
  'a cell with fewer than 50 contributors cannot exist, even for the service role');

-- parse quota
select rls_test.ok(public.consume_parse_quota(rls_test.id('bob'), 2) and public.consume_parse_quota(rls_test.id('bob'), 2)
                   and not public.consume_parse_quota(rls_test.id('bob'), 2), 'parse quota allows exactly the daily limit');

-- account deletion cascades through every Stage 2 table
delete from auth.users where id = rls_test.id('alice');
select rls_test.ok(not exists (select 1 from public.user_settings where user_id = rls_test.id('alice'))
               and not exists (select 1 from public.artist_follows where user_id = rls_test.id('alice'))
               and not exists (select 1 from public.entry_photos where user_id = rls_test.id('alice'))
               and not exists (select 1 from public.notifications_outbox where user_id = rls_test.id('alice'))
               and not exists (select 1 from public.aggregate_contributions where user_id = rls_test.id('alice'))
               and not exists (select 1 from public.performances where created_by = rls_test.id('alice'))
               and not exists (select 1 from public.event_series where created_by = rls_test.id('alice'))
               and not exists (select 1 from public.sync_tombstones where user_id = rls_test.id('alice')),
  'deleting an account deletes all of its Stage 2 rows');

\echo 'ALL RLS TESTS PASSED'
rollback;
