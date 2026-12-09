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


-- ===========================================================================
-- SYNC V2 + EDGE PREFLIGHT (20261209000000_sync_v2.sql)
-- Dana and Finn are fresh users; the shared catalog from above is reused.
-- ===========================================================================
grant usage on schema rls_test to service_role;
grant execute on function rls_test.ok(boolean, text), rls_test.rejects(text, text), rls_test.id(text) to service_role;
grant select on rls_test.ids to service_role;

-- Expect any error at all (used for argument validation, which raises 22023).
create function rls_test.fails(sql text, msg text) returns void language plpgsql as $$
begin
  begin
    execute sql;
  exception when others then
    raise notice 'ok - % (rejected: %)', msg, sqlerrm;
    return;
  end;
  raise exception 'FAIL: % (statement was allowed)', msg;
end $$;
grant execute on function rls_test.fails(text, text) to anon, authenticated, service_role;

-- Results are kept across role switches here.
create table rls_test.scratch (k text primary key, v jsonb not null);
grant all on rls_test.scratch to authenticated, service_role;

-- apply_mutations with :name placeholders for the named ids, run AS THE CALLER (security invoker).
create function rls_test.am(batch text) returns jsonb language plpgsql as $$
declare r record;
begin
  for r in select name, id from rls_test.ids order by length(name) desc loop
    batch := replace(batch, ':' || r.name, r.id::text);
  end loop;
  return public.apply_mutations(batch::jsonb);
end $$;
grant execute on function rls_test.am(text) to anon, authenticated, service_role;

-- per-op outcome: the rejection/conflict code, or 'ok'
create function rls_test.outcomes(res jsonb) returns text[] language sql immutable as $$
  select array(select coalesce(r.value->>'code', r.value->>'status')
               from jsonb_array_elements(res->'results') with ordinality as r(value, n) order by r.n)
$$;
grant execute on function rls_test.outcomes(jsonb) to anon, authenticated, service_role;

-- Pull every page from cursor 0 with a tiny page size; count the distinct live entries seen.
create function rls_test.drain(p_lim integer) returns integer language plpgsql as $$
declare c bigint := 0; r jsonb; ids uuid[] := '{}'; guard integer := 0;
begin
  loop
    r := public.pull_changes(c, p_lim);
    ids := ids || array(select (e->>'id')::uuid from jsonb_array_elements(r->'entries') e);
    c := (r->>'next')::bigint;
    guard := guard + 1;
    exit when not (r->>'more')::boolean or guard > 100;
  end loop;
  return (select count(distinct x) from unnest(ids) x);
end $$;
grant execute on function rls_test.drain(integer) to authenticated;

create function rls_test.s(k text) returns jsonb language sql stable as $$ select v from rls_test.scratch where scratch.k = s.k $$;
grant execute on function rls_test.s(text) to anon, authenticated, service_role;

-- Grants, checked directly: the service-only functions above are ALSO unusable by clients because the
-- tables behind them are revoked, so a call-based test alone would not notice a loosened grant.
select rls_test.ok(not has_function_privilege(r.role, r.fn, 'execute'), r.role || ' has no EXECUTE on ' || r.fn)
from (select role, fn from unnest(array['anon', 'authenticated']) as role,
      unnest(array['public.edge_preflight(uuid, text, text[])', 'public.take_upstream(public.catalog_source, integer)',
                   'public.edge_route_capacity(text)', 'public.upstream_limits(public.catalog_source)',
                   'public.catalog_card(uuid)', 'public.catalog_cards(uuid[])', 'public.catalog_by_external(text, text[])',
                   'public.catalog_candidates(date, text, text, text, integer, integer)', 'public.prune_sync_v2()']) as fn) r;
select rls_test.ok(has_function_privilege('service_role', fn, 'execute'), 'service_role may call ' || fn)
from unnest(array['public.edge_preflight(uuid, text, text[])', 'public.take_upstream(public.catalog_source, integer)',
                  'public.catalog_cards(uuid[])', 'public.catalog_by_external(text, text[])',
                  'public.catalog_candidates(date, text, text, text, integer, integer)', 'public.prune_sync_v2()']) as fn;
select rls_test.ok(not has_function_privilege('anon', fn, 'execute') and has_function_privilege('authenticated', fn, 'execute'),
                   'only signed-in users may call ' || fn)
from unnest(array['public.apply_mutations(jsonb)', 'public.pull_changes(bigint, integer)']) as fn;
select rls_test.ok(not exists (select 1 from pg_proc p where p.oid in ('public.apply_mutations(jsonb)'::regprocedure,
                     'public.pull_changes(bigint, integer)'::regprocedure, 'public.edge_preflight(uuid, text, text[])'::regprocedure,
                     'public.take_upstream(public.catalog_source, integer)'::regprocedure) and p.prosecdef),
  'the sync and preflight RPCs are SECURITY INVOKER (RLS applies to everything they touch)');

insert into auth.users (id) values ('dddddddd-0000-0000-0000-000000000004'), ('ffffffff-0000-0000-0000-000000000006');
insert into rls_test.ids values
  ('dana',        'dddddddd-0000-0000-0000-000000000004'),
  ('finn',        'ffffffff-0000-0000-0000-000000000006'),
  ('dvenue',      'd1000000-0000-0000-0000-000000000001'),
  ('dartist',     'd2000000-0000-0000-0000-000000000001'),
  ('devent',      'd3000000-0000-0000-0000-000000000001'),
  ('dentry_own',  'd4000000-0000-0000-0000-000000000001'),
  ('dentry_coop', 'd4000000-0000-0000-0000-000000000002'),
  ('dentry_la',   'd4000000-0000-0000-0000-000000000003');

-- ---------------------------------------------------------------------------
-- Dana: one batch of every kind of op
-- ---------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims to '{"sub":"dddddddd-0000-0000-0000-000000000004","role":"authenticated"}';

insert into rls_test.scratch select 'dana1', rls_test.am($$[
  {"id":"0d000000-0000-0000-0000-000000000001","op":"manual_event.upsert","data":{
     "venue":{"id":":dvenue","name":"Dana's Basement","city":"Leeds","created_by":":finn"},
     "artist":{"id":":dartist","name":"Dana's Friends","created_by":":finn"},
     "event":{"id":":devent","type":"show","name":"Basement Show","venue_id":":dvenue","starts_on":"2026-11-01","ends_on":null,"created_by":":finn"}}},
  {"id":"0d000000-0000-0000-0000-000000000002","op":"entry.insert","data":{"id":":dentry_own","event_id":":devent","status":"attended","caption":"loud","added_via":"manual"}},
  {"id":"0d000000-0000-0000-0000-000000000003","op":"entry.insert","data":{"id":":dentry_coop","event_id":":coop","status":"going","user_id":":finn"}},
  {"id":"0d000000-0000-0000-0000-000000000004","op":"analytics.track","data":{"name":"show_added","properties":{"status":"going","source":"search"},"occurred_at":"2026-12-09T10:00:00Z"}},
  {"id":"0d000000-0000-0000-0000-000000000005","op":"diagnostic.report","data":{"app_version":"1.3.0","os_version":"18.2","device_class":"iphone","kind":"hang","signature":"SyncEngine.apply"}},
  {"id":"0d000000-0000-0000-0000-000000000006","op":"follow.upsert","data":{"artist_id":":radiohead"}},
  {"id":"0d000000-0000-0000-0000-000000000007","op":"settings.patch","data":{"fields":{"home_city":"Leeds","home_lat":53.8,"home_lng":-1.55}}},
  {"id":"0d000000-0000-0000-0000-000000000008","op":"entry_photo.upsert","data":{"entry_id":":dentry_own","cloud_identifier":"DANA-CLOUD-1"}},
  {"id":"0d000000-0000-0000-0000-000000000009","op":"entry.insert","data":{"id":":dentry_la","event_id":":la","status":"going"}},
  {"id":"0d000000-0000-0000-0000-00000000000a","op":"teleport","data":{}},
  {"id":"not-a-uuid","op":"entry.delete","data":{"id":":dentry_own"}}
]$$);
select rls_test.ok(rls_test.outcomes(rls_test.s('dana1')) = array['ok','ok','ok','ok','ok','ok','ok','ok','ok','unknown_op','invalid_mutation_id'],
  'apply_mutations returns one result per op, in order');
select rls_test.ok((select count(*) from public.entries) = 3, 'Dana''s batch created her three entries');
select rls_test.ok((select user_id from public.entries where id = rls_test.id('dentry_coop')) = rls_test.id('dana'),
  'a user_id in the payload is ignored: rows are always the caller''s');
select rls_test.ok((select created_by from public.venues where id = rls_test.id('dvenue')) = rls_test.id('dana')
               and (select created_by from public.events where id = rls_test.id('devent')) = rls_test.id('dana'),
  'a created_by in a manual bundle is ignored: private rows are always the caller''s');
select rls_test.ok((select recapped_at is not null and added_via = 'manual' from public.entries where id = rls_test.id('dentry_own')),
  'entry.insert keeps provenance and the server stamps recapped_at');
select rls_test.ok((select (r->>'row_version')::bigint = (select row_version from public.entries where id = rls_test.id('dentry_own'))
                    from jsonb_array_elements(rls_test.s('dana1')->'results') r where r->>'op' = 'entry.insert' and r->>'row_id' = rls_test.id('dentry_own')::text),
  'ok results carry the row id and the new row_version');
select rls_test.ok((select home_lat = 53.8 and home_lng = -1.6 and home_city = 'Leeds' from public.user_settings), 'settings.patch applies (and stays coarse)');
select rls_test.ok((select count(*) from public.sync_mutation_log) = 9, 'every op except the diagnostic is in the caller''s idempotency log');

-- idempotency: the same batch again (the response was lost) applies nothing twice
insert into rls_test.scratch select 'dana1_replay', rls_test.am($$[
  {"id":"0d000000-0000-0000-0000-000000000004","op":"analytics.track","data":{"name":"show_added","properties":{"status":"going","source":"search"},"occurred_at":"2026-12-09T10:00:00Z"}},
  {"id":"0d000000-0000-0000-0000-000000000002","op":"entry.insert","data":{"id":":dentry_own","event_id":":devent","status":"going","caption":"changed?"}},
  {"id":"0d000000-0000-0000-0000-00000000000a","op":"teleport","data":{}}
]$$);
select rls_test.ok((select bool_and((r->>'replayed')::boolean) from jsonb_array_elements(rls_test.s('dana1_replay')->'results') r),
  'a re-sent mutation id is replayed, not re-applied');
select rls_test.ok(rls_test.outcomes(rls_test.s('dana1_replay')) = array['ok','ok','unknown_op'], 'a replay returns the original outcome, rejections included');
select rls_test.ok((select count(*) from public.analytics_events where name = 'show_added') = 1, 'a replayed analytics event is stored once');
select rls_test.ok((select status = 'attended' and caption = 'loud' from public.entries where id = rls_test.id('dentry_own')), 'a replayed insert does not overwrite');

-- field-level merge: device A rates, device B captions; both survive (ARCHITECTURE §5.3)
insert into rls_test.scratch select 'dana_patches', rls_test.am($$[
  {"id":"0d000000-0000-0000-0000-000000000010","op":"entry.patch","data":{"id":":dentry_own","fields":{"rating":8}}},
  {"id":"0d000000-0000-0000-0000-000000000011","op":"entry.patch","data":{"id":":dentry_own","fields":{"caption":"the encore!"}}},
  {"id":"0d000000-0000-0000-0000-000000000012","op":"entry.patch","data":{"id":":dentry_own","fields":{"user_id":":finn"}}},
  {"id":"0d000000-0000-0000-0000-000000000013","op":"entry.patch","data":{"id":":dentry_own","fields":{"recapped_at":"2000-01-01T00:00:00Z"}}},
  {"id":"0d000000-0000-0000-0000-000000000014","op":"entry.patch","data":{"id":":dentry_own","fields":{"rating":11}}},
  {"id":"0d000000-0000-0000-0000-000000000015","op":"entry.patch","data":{"id":"0e000000-0000-0000-0000-0000000000ff","fields":{"rating":3}}}
]$$);
select rls_test.ok(rls_test.outcomes(rls_test.s('dana_patches')) = array['ok','ok','invalid_field','invalid_field','invalid','gone'],
  'patches: field updates ok; owner/server fields refused; bad values rejected; a missing row is conflict:gone');
select rls_test.ok((select rating = 8 and caption = 'the encore!' and status = 'attended' and user_id = rls_test.id('dana')
                    from public.entries where id = rls_test.id('dentry_own')), 'two patches to different fields both survive');
select rls_test.ok((select rls_test.s('dana_patches')->'results'->5->>'status') = 'conflict', 'a patch to a deleted row reports a conflict, so the client can resurrect it');

-- the same show added on two devices offline: the second insert folds into the first row
insert into rls_test.scratch select 'dana_fold', rls_test.am($$[
  {"id":"0d000000-0000-0000-0000-000000000020","op":"entry.insert","data":{"id":"0e000000-0000-0000-0000-000000000001","event_id":":coop","status":"attended","rating":7,"is_private":false}},
  {"id":"0d000000-0000-0000-0000-000000000021","op":"entry.insert","data":{"id":":dentry_own","event_id":":devent","rating":9}}
]$$);
select rls_test.ok((select rls_test.s('dana_fold')->'results'->0->>'row_id') = rls_test.id('dentry_coop')::text,
  'a duplicate insert for the same show returns the existing row id');
select rls_test.ok((select count(*) = 1 and bool_and(status = 'attended' and rating = 7 and is_private) from public.entries where event_id = rls_test.id('coop')),
  'folded insert: attended beats going, non-null fields fill in, more private wins');
select rls_test.ok((select rating from public.entries where id = rls_test.id('dentry_own')) = 9, 'an insert for an existing id becomes a patch');

-- batch limits
select rls_test.fails($$select public.apply_mutations((select jsonb_agg(jsonb_build_object('id', gen_random_uuid(), 'op', 'teleport')) from generate_series(1, 101)))$$,
  'more than 100 mutations in one batch is refused');
select rls_test.fails($$select public.apply_mutations('{"id":"x"}'::jsonb)$$, 'a batch must be an array');
select rls_test.ok(rls_test.outcomes(public.apply_mutations((select jsonb_agg(jsonb_build_object('id', gen_random_uuid(), 'op', 'teleport')) from generate_series(1, 100))))
                   = array_fill('unknown_op'::text, array[100]), 'exactly 100 mutations is accepted');

-- pull: full, then incremental
insert into rls_test.scratch select 'dana_pull0', public.pull_changes(0);
select rls_test.ok((select jsonb_array_length(rls_test.s('dana_pull0')->'entries')) = 3, 'full pull returns all of Dana''s entries');
select rls_test.ok((select count(*) from jsonb_array_elements(rls_test.s('dana_pull0')->'events') e
                    where (e->>'id')::uuid in (rls_test.id('devent'), rls_test.id('coop'), rls_test.id('la'))) = 3,
  'full pull includes the events her entries reference (private and shared)');
select rls_test.ok((select jsonb_array_length(e->'lineup') = 2 from jsonb_array_elements(rls_test.s('dana_pull0')->'events') e
                    where (e->>'id')::uuid = rls_test.id('coop')), 'events carry their lineup');
select rls_test.ok((select count(*) from jsonb_array_elements(rls_test.s('dana_pull0')->'venues') v
                    where (v->>'id')::uuid = rls_test.id('dvenue') or v->>'name' = 'Co-op Live') = 2, 'full pull includes the venues');
select rls_test.ok((select count(*) from jsonb_array_elements(rls_test.s('dana_pull0')->'artists') a
                    where (a->>'id')::uuid in (rls_test.id('dartist'), rls_test.id('radiohead'), rls_test.id('opener'))) = 3
               and not exists (select 1 from jsonb_array_elements(rls_test.s('dana_pull0')->'artists') a where a ? 'tour_checked_at'),
  'full pull includes lineup and followed artists, without service-only columns');
select rls_test.ok(jsonb_array_length(rls_test.s('dana_pull0')->'follows') = 1 and jsonb_array_length(rls_test.s('dana_pull0')->'photos') = 1
               and rls_test.s('dana_pull0')->'settings'->>'home_city' = 'Leeds' and rls_test.s('dana_pull0')->'profile' is not null,
  'full pull includes follows, photo references, settings and profile');
select rls_test.ok((rls_test.s('dana_pull0')->>'more')::boolean = false and (rls_test.s('dana_pull0')->>'resync')::boolean = false,
  'a small archive fits in one page');

insert into rls_test.scratch select 'dana_pull1', public.pull_changes((rls_test.s('dana_pull0')->>'next')::bigint);
select rls_test.ok(jsonb_array_length(rls_test.s('dana_pull1')->'entries') = 0 and jsonb_array_length(rls_test.s('dana_pull1')->'events') = 0
               and (rls_test.s('dana_pull1')->>'next') = (rls_test.s('dana_pull0')->>'next'), 'pulling again with the cursor returns nothing new');

insert into rls_test.scratch select 'dana_patch_coop', rls_test.am($$[{"id":"0d000000-0000-0000-0000-000000000030","op":"entry.patch","data":{"id":":dentry_coop","fields":{"caption":"front row"}}}]$$);
insert into rls_test.scratch select 'dana_pull2', public.pull_changes((rls_test.s('dana_pull0')->>'next')::bigint);
select rls_test.ok(jsonb_array_length(rls_test.s('dana_pull2')->'entries') = 1
               and (rls_test.s('dana_pull2')->'entries'->0->>'id')::uuid = rls_test.id('dentry_coop')
               and jsonb_array_length(rls_test.s('dana_pull2')->'follows') = 0,
  'an incremental pull after one change transfers exactly that entry');
select rls_test.ok((select count(*) from jsonb_array_elements(rls_test.s('dana_pull2')->'events') e where (e->>'id')::uuid = rls_test.id('coop')) = 1,
  'a changed entry brings its event along');

-- a delete propagates as a tombstone
insert into rls_test.scratch select 'dana_delete_la', rls_test.am($$[{"id":"0d000000-0000-0000-0000-000000000031","op":"entry.delete","data":{"id":":dentry_la"}}]$$);
insert into rls_test.scratch select 'dana_pull3', public.pull_changes((rls_test.s('dana_pull2')->>'next')::bigint);
select rls_test.ok((select count(*) from jsonb_array_elements(rls_test.s('dana_pull3')->'tombstones') t
                    where t->>'entity' = 'entry' and (t->>'row_id')::uuid = rls_test.id('dentry_la')) = 1,
  'deleting an entry reaches other devices as a tombstone');

-- paging: a tiny page size still delivers everything, in order, without gaps
insert into rls_test.scratch select 'dana_page1', public.pull_changes(0, 2);
select rls_test.ok((rls_test.s('dana_page1')->>'more')::boolean and (rls_test.s('dana_page1')->>'next')::bigint < (rls_test.s('dana_pull3')->>'next')::bigint,
  'a page smaller than the change set says more = true');
select rls_test.ok(rls_test.drain(1) = 2, 'draining one row at a time collects every live entry');

-- ---------------------------------------------------------------------------
-- Finn: cannot read or write Dana's rows through the sync RPCs
-- ---------------------------------------------------------------------------
set local request.jwt.claims to '{"sub":"ffffffff-0000-0000-0000-000000000006","role":"authenticated"}';
select rls_test.ok(auth.uid() = rls_test.id('finn'), 'impersonating Finn');

insert into rls_test.scratch select 'finn1', rls_test.am($$[
  {"id":"0f000000-0000-0000-0000-000000000001","op":"entry.patch","data":{"id":":dentry_own","fields":{"caption":"pwned","rating":1}}},
  {"id":"0f000000-0000-0000-0000-000000000002","op":"entry.delete","data":{"id":":dentry_coop"}},
  {"id":"0f000000-0000-0000-0000-000000000003","op":"manual_event.upsert","data":{"venue":{"id":":dvenue","name":"pwned"},"artist":{"id":"0f100000-0000-0000-0000-000000000001","name":"x"},"event":{"id":"0f200000-0000-0000-0000-000000000001","name":"x","starts_on":"2026-01-01"}}},
  {"id":"0f000000-0000-0000-0000-000000000004","op":"manual_event.upsert","data":{"artist":{"id":":dartist","name":"pwned"},"event":{"id":"0f200000-0000-0000-0000-000000000002","name":"x","starts_on":"2026-01-01"}}},
  {"id":"0f000000-0000-0000-0000-000000000005","op":"manual_event.upsert","data":{"artist":{"id":"0f100000-0000-0000-0000-000000000003","name":"x"},"event":{"id":":devent","name":"pwned","starts_on":"2026-01-01"}}},
  {"id":"0f000000-0000-0000-0000-000000000006","op":"manual_event.delete","data":{"event_id":":devent"}},
  {"id":"0f000000-0000-0000-0000-000000000007","op":"entry.insert","data":{"event_id":":devent","status":"attended"}},
  {"id":"0f000000-0000-0000-0000-000000000008","op":"entry_photo.upsert","data":{"entry_id":":dentry_own","cloud_identifier":"FINN-CLOUD"}},
  {"id":"0f000000-0000-0000-0000-000000000009","op":"follow.delete","data":{"artist_id":":radiohead"}},
  {"id":"0f000000-0000-0000-0000-00000000000a","op":"entry.insert","data":{"id":":dentry_own","event_id":":coop"}},
  {"id":"0f000000-0000-0000-0000-00000000000b","op":"follow.upsert","data":{"artist_id":":dartist"}},
  {"id":"0d000000-0000-0000-0000-000000000004","op":"analytics.track","data":{"name":"widget_added","occurred_at":"2026-12-09T11:00:00Z"}},
  {"id":"0f000000-0000-0000-0000-00000000000c","op":"push_token.upsert","data":{"token":"abababababababababababababababababababababababababababababababab"}}
]$$);
select rls_test.ok(rls_test.outcomes(rls_test.s('finn1')) =
  array['gone','ok','forbidden','forbidden','forbidden','ok','forbidden','forbidden','ok','duplicate','forbidden','ok','forbidden'],
  'Finn''s attempts on Dana''s rows: gone / no-op / forbidden, never applied');
select rls_test.ok((select bool_and(coalesce((r->>'deleted')::boolean, false) = false) from jsonb_array_elements(rls_test.s('finn1')->'results') r
                    where r->>'op' in ('entry.delete', 'manual_event.delete', 'follow.delete')), 'Finn''s deletes of Dana''s rows delete nothing');
select rls_test.ok(not ((rls_test.s('finn1')->'results'->11) ? 'replayed'),
  'reusing Dana''s mutation id does not replay Dana''s result to Finn (the log is per user)');
select rls_test.ok((select count(*) from public.sync_mutation_log) = 13 and (select bool_and(user_id = rls_test.id('finn')) from public.sync_mutation_log),
  'Finn sees only his own idempotency log');
select rls_test.rejects($$insert into public.sync_mutation_log (user_id, mutation_id, op) values (rls_test.id('dana'), gen_random_uuid(), 'entry.insert')$$,
  'Finn cannot write into Dana''s idempotency log');
update public.sync_mutation_log set result = '{"status":"ok"}' where user_id = rls_test.id('dana');
select rls_test.rejects($$update public.sync_mutation_log set user_id = rls_test.id('dana')$$, 'Finn cannot hand his log rows to Dana');

insert into rls_test.scratch select 'finn_pull', public.pull_changes(0);
select rls_test.ok(jsonb_array_length(rls_test.s('finn_pull')->'entries') = 0 and jsonb_array_length(rls_test.s('finn_pull')->'follows') = 0
               and jsonb_array_length(rls_test.s('finn_pull')->'photos') = 0 and jsonb_array_length(rls_test.s('finn_pull')->'tombstones') = 0,
  'pull_changes returns none of Dana''s entries, follows, photos or tombstones to Finn');
select rls_test.ok(not exists (select 1 from jsonb_array_elements(rls_test.s('finn_pull')->'events') e where (e->>'id')::uuid = rls_test.id('devent'))
               and not exists (select 1 from jsonb_array_elements(rls_test.s('finn_pull')->'venues') v where (v->>'id')::uuid = rls_test.id('dvenue'))
               and not exists (select 1 from jsonb_array_elements(rls_test.s('finn_pull')->'artists') a where (a->>'id')::uuid = rls_test.id('dartist')),
  'pull_changes never returns Dana''s private catalog rows to Finn');
select rls_test.ok((rls_test.s('finn_pull')->'settings'->>'user_id')::uuid = rls_test.id('finn'), 'Finn''s pull carries only his own settings');
select rls_test.ok((select tombstone_floor from public.sync_state) >= 0, 'signed-in users can read the global tombstone floor');
select rls_test.rejects($q$update public.sync_state set tombstone_floor = 999999999$q$, 'clients cannot move the tombstone floor');

-- Edge Function helpers are service-role only
select rls_test.rejects($$select public.edge_preflight(rls_test.id('finn'), 'search')$$, 'Finn cannot call edge_preflight');
select rls_test.rejects($$select public.take_upstream('ticketmaster')$$, 'Finn cannot spend the upstream budget');
select rls_test.rejects($$select public.catalog_cards(array[rls_test.id('coop')])$$, 'Finn cannot call catalog_cards');
select rls_test.rejects($$select public.catalog_by_external('ticketmaster', array['TM-COOP-2027'])$$, 'Finn cannot call catalog_by_external');
select rls_test.rejects($$select public.catalog_candidates('2027-06-01', 'Radiohead', null)$$, 'Finn cannot call catalog_candidates');
select rls_test.rejects($$select public.prune_sync_v2()$$, 'Finn cannot call prune_sync_v2');
select rls_test.rejects($$select public.edge_route_capacity('search')$$, 'Finn cannot call edge_route_capacity');
select rls_test.rejects($$select public.upstream_limits('ticketmaster')$$, 'Finn cannot call upstream_limits');

-- ---------------------------------------------------------------------------
-- anon: nothing
-- ---------------------------------------------------------------------------
reset role;
set local role anon;
set local request.jwt.claims to '{"role":"anon"}';
select rls_test.rejects($$select public.apply_mutations('[]'::jsonb)$$, 'anon cannot call apply_mutations');
select rls_test.rejects($$select public.pull_changes(0)$$, 'anon cannot call pull_changes');
select rls_test.rejects($$select public.edge_preflight(rls_test.id('finn'), 'search')$$, 'anon cannot call edge_preflight');
select rls_test.rejects($$select public.take_upstream('ticketmaster')$$, 'anon cannot call take_upstream');
select rls_test.rejects($$select public.catalog_cards(array[rls_test.id('coop')])$$, 'anon cannot call catalog_cards');
select rls_test.rejects($$select * from public.sync_mutation_log$$, 'anon cannot read sync_mutation_log');
select rls_test.rejects($$select * from public.sync_state$$, 'anon cannot read sync_state');

-- ---------------------------------------------------------------------------
-- service role: preflight, budgets, catalog cards; and no user context for sync
-- ---------------------------------------------------------------------------
reset role;
set local role service_role;
set local request.jwt.claims to '{"role":"service_role"}';
select rls_test.fails($$select public.apply_mutations('[]'::jsonb)$$, 'apply_mutations refuses to run without a signed-in user');
select rls_test.fails($$select public.pull_changes(0)$$, 'pull_changes refuses to run without a signed-in user');

-- rate limit: 'parse' allows 10 per minute per user (now() is fixed inside this transaction, so no refill)
select rls_test.ok((select count(*) from generate_series(1, 10) g
                    where (public.edge_preflight(rls_test.id('dana'), 'parse')->>'allowed')::boolean) = 10, 'edge_preflight allows a full bucket');
insert into rls_test.scratch select 'pf_denied', public.edge_preflight(rls_test.id('dana'), 'parse', array['tm:search:v1:fresh']);
select rls_test.ok(not (rls_test.s('pf_denied')->>'allowed')::boolean and (rls_test.s('pf_denied')->>'retry_after')::integer >= 1
               and rls_test.s('pf_denied')->'cached' = '{}'::jsonb, 'the 11th call is refused with a retry_after and no cache read');
select rls_test.ok((public.edge_preflight(rls_test.id('finn'), 'parse')->>'allowed')::boolean, 'buckets are per user');
update public.rate_buckets set refilled_at = now() - interval '30 seconds' where user_id = rls_test.id('dana') and route = 'parse';
select rls_test.ok((public.edge_preflight(rls_test.id('dana'), 'parse')->>'allowed')::boolean, 'the bucket refills over time');
select rls_test.fails($$select public.edge_preflight(rls_test.id('dana'), 'admin')$$, 'an unknown route is refused');
select rls_test.fails($$select public.edge_preflight(null, 'search')$$, 'a user id is required');

-- cache read in the same round trip; expired rows are never served
insert into public.events_cache (cache_key, payload, expires_at) values
  ('tm:search:v1:fresh', '[{"event_id":"x"}]', now() + interval '1 hour'),
  ('sf:search:v2:stale', '[{"event_id":"y"}]', now() - interval '1 second');
insert into rls_test.scratch select 'pf_cache', public.edge_preflight(rls_test.id('finn'), 'search', array['tm:search:v1:fresh', 'sf:search:v2:stale', 'nope']);
select rls_test.ok((rls_test.s('pf_cache')->>'allowed')::boolean and rls_test.s('pf_cache')->'cached' = '{"tm:search:v1:fresh":[{"event_id":"x"}]}'::jsonb
               and rls_test.s('pf_cache')->'cached_payload' = '[{"event_id":"x"}]'::jsonb, 'edge_preflight returns only unexpired cache rows');

-- upstream budget: Ticketmaster 120/minute, 5,000/day
select rls_test.ok((public.take_upstream('ticketmaster', 50)->>'allowed')::boolean and (public.take_upstream('ticketmaster', 50)->>'allowed')::boolean
               and (public.take_upstream('ticketmaster', 20)->>'allowed')::boolean, 'take_upstream spends the minute budget');
insert into rls_test.scratch select 'tm_min', public.take_upstream('ticketmaster');
select rls_test.ok(not (rls_test.s('tm_min')->>'allowed')::boolean and rls_test.s('tm_min')->>'scope' = 'minute'
               and (rls_test.s('tm_min')->>'retry_after')::integer between 1 and 60, 'the 121st call in a minute is refused');
select rls_test.ok((public.take_upstream('setlistfm', 2)->>'allowed')::boolean, 'budgets are per source');
update public.upstream_budget set window_start = window_start - interval '2 minutes' where source = 'ticketmaster' and window_kind = 'minute';
update public.upstream_budget set used = 4999 where source = 'ticketmaster' and window_kind = 'day';
select rls_test.ok((public.take_upstream('ticketmaster')->>'remaining_day')::integer = 0, 'a new minute window opens; the last call of the day is allowed');
insert into rls_test.scratch select 'tm_day', public.take_upstream('ticketmaster');
select rls_test.ok(not (rls_test.s('tm_day')->>'allowed')::boolean and rls_test.s('tm_day')->>'scope' = 'day', 'the daily budget is enforced');
update public.upstream_budget set window_start = window_start - interval '1 day' where source = 'ticketmaster';
select rls_test.ok((public.take_upstream('ticketmaster')->>'remaining_day')::integer = 4999, 'a new UTC day resets the daily budget');
select rls_test.fails($$select public.take_upstream('jambase')$$, 'a source without a budget is refused');
select rls_test.fails($$select public.take_upstream('ticketmaster', 0)$$, 'n must be positive');

-- catalog cards: shared rows only
insert into rls_test.scratch select 'cards', public.catalog_cards(array[rls_test.id('coop'), rls_test.id('devent')]);
select rls_test.ok(jsonb_array_length(rls_test.s('cards')) = 1 and (rls_test.s('cards')->0->>'event_id')::uuid = rls_test.id('coop')
               and rls_test.s('cards')->0->'venue'->>'name' = 'Co-op Live'
               and rls_test.s('cards')->0->'lineup'->0->>'name' = 'Radiohead' and rls_test.s('cards')->0->'lineup'->1->>'name' = 'Opener Band',
  'catalog_cards returns shared events with venue and billed lineup, never a private event');
select rls_test.ok(jsonb_array_length(public.catalog_by_external('ticketmaster', array['TM-COOP-2027', 'nope'])) = 1
               and jsonb_array_length(public.catalog_by_external('user', array['TM-COOP-2027'])) = 0, 'catalog_by_external looks up by a known source key only');
select rls_test.ok((select count(*) from jsonb_array_elements(public.catalog_candidates('2027-06-01', 'radiohed', null)) c
                    where (c->>'event_id')::uuid = rls_test.id('coop')) = 1, 'catalog_candidates finds a misspelt artist on the right day');
select rls_test.ok(jsonb_array_length(public.catalog_candidates('2026-11-01', 'Dana''s Friends', 'Dana''s Basement')) = 0,
  'catalog_candidates never surfaces a private manual event');

-- ---------------------------------------------------------------------------
-- back as superuser: Dana's rows are intact; privacy of diagnostics; resync; deletion
-- ---------------------------------------------------------------------------
reset role;
select rls_test.ok((select caption = 'the encore!' and rating = 9 from public.entries where id = rls_test.id('dentry_own')), 'Dana''s entry survived Finn''s patch');
select rls_test.ok(exists (select 1 from public.entries where id = rls_test.id('dentry_coop')), 'Dana''s entry survived Finn''s delete');
select rls_test.ok((select name from public.venues where id = rls_test.id('dvenue')) = 'Dana''s Basement'
               and (select name from public.artists where id = rls_test.id('dartist')) = 'Dana''s Friends'
               and (select name from public.events where id = rls_test.id('devent')) = 'Basement Show', 'Dana''s private catalog rows survived Finn''s upserts');
select rls_test.ok((select count(*) from public.entry_photos where user_id = rls_test.id('dana')) = 1
               and exists (select 1 from public.artist_follows where user_id = rls_test.id('dana')), 'Dana''s photo and follow survived');
select rls_test.ok(not exists (select 1 from public.sync_mutation_log where user_id = rls_test.id('dana') and result = '{"status":"ok"}'::jsonb),
  'Finn''s update of Dana''s log changed nothing');
select rls_test.ok((select count(*) from public.client_diagnostics where app_version = '1.3.0' and created_at = date_trunc('day', now())) = 1
               and not exists (select 1 from public.sync_mutation_log where op = 'diagnostic.report'),
  'a diagnostic arrives with a day-coarse time and leaves no trace in the per-user log');
select rls_test.ok((select bool_and(applied_at = date_trunc('hour', now())) from public.sync_mutation_log), 'the idempotency log keeps only hour-coarse times');

-- resync: once tombstones older than a cursor are pruned, the cursor cannot be served incrementally
update public.sync_tombstones set deleted_at = now() - interval '91 days' where user_id = rls_test.id('dana') and row_id = rls_test.id('dentry_la');
select public.prune_stage2();
select rls_test.ok(not exists (select 1 from public.sync_tombstones where row_id = rls_test.id('dentry_la'))
               and (select tombstone_floor from public.sync_state) > (rls_test.s('dana_pull2')->>'next')::bigint,
  'pruning old tombstones raises the floor (also via prune_stage2)');
set local role authenticated;
set local request.jwt.claims to '{"sub":"dddddddd-0000-0000-0000-000000000004","role":"authenticated"}';
select rls_test.ok((public.pull_changes((rls_test.s('dana_pull2')->>'next')::bigint)->>'resync')::boolean, 'a cursor below the floor gets resync: true');
select rls_test.ok(not (public.pull_changes(0)->>'resync')::boolean, 'a full pull (since = 0) is always served');
reset role;

-- licensed cache: expired Ticketmaster responses go at once, other expired rows keep their grace
insert into public.events_cache (cache_key, payload, expires_at) values ('tm:search:v1:old', '[]', now() - interval '1 minute');
select public.prune_sync_v2();
select rls_test.ok(not exists (select 1 from public.events_cache where cache_key = 'tm:search:v1:old')
               and exists (select 1 from public.events_cache where cache_key = 'sf:search:v2:stale'), 'expired Ticketmaster cache rows are deleted at once');

-- ===========================================================================
-- WAVE B (20261210000000_wave_b.sql)
-- ===========================================================================

-- Grants, checked directly (the tables behind these are revoked too, so a call test alone would not
-- notice a loosened grant).
select rls_test.ok(not has_function_privilege(r.role, r.fn, 'execute'), r.role || ' has no EXECUTE on ' || r.fn)
from (select role, fn from unnest(array['anon', 'authenticated']) as role,
      unnest(array['public.release_parse_quota(uuid)', 'public.tour_refresh_batch(integer, integer)',
                   'public.mark_tour_checked(uuid[])', 'public.claim_push_batch(integer)', 'public.complete_push(jsonb)',
                   'public.sync_commit_order()', 'public.sync_commit_lock_key()']) as fn) r;
select rls_test.ok(has_function_privilege('service_role', fn, 'execute'), 'service_role may call ' || fn)
from unnest(array['public.release_parse_quota(uuid)', 'public.tour_refresh_batch(integer, integer)',
                  'public.mark_tour_checked(uuid[])', 'public.claim_push_batch(integer)', 'public.complete_push(jsonb)']) as fn;

-- ---------------------------------------------------------------------------
-- 1. pull_changes paging gap: versions are drawn again at commit, in commit order
-- ---------------------------------------------------------------------------
-- This file runs as ONE transaction (rolled back at the end), so two writers cannot really
-- interleave here. Deferred constraint triggers fire at COMMIT, and SET CONSTRAINTS ... IMMEDIATE
-- fires the pending ones on demand, so "commit" is simulated per writer:
--   T1 (slow device):  patches Dana's entry A          -> provisional version vA, not committed
--   T2 (other device): follows an artist, COMMITS      -> fire only artist_follows' trigger: vB
--   another device pulls: under the old scheme it saw B (vB > vA) but not A, kept cursor vB, and A
--   (vA < vB) was never delivered once T1 committed.
--   T1 COMMITS                                         -> fire the rest: A is re-stamped above vB
-- The test asserts the hazard exists before T1's commit (vA < vB) and is gone after it
-- (A > vB, and pull_changes(vB) delivers A). scripts/test-rls.sh additionally runs
-- supabase/tests/sync_interleave_test.sql, which does the same with three real sessions (dblink).
select rls_test.ok((select count(*) from pg_trigger t
                    where t.tgname like '%\_commit\_order' and t.tgdeferrable and t.tginitdeferred and t.tgconstraint <> 0
                      and t.tgrelid in ('public.profiles'::regclass, 'public.user_settings'::regclass, 'public.entries'::regclass,
                                        'public.artist_follows'::regclass, 'public.entry_photos'::regclass, 'public.sync_tombstones'::regclass,
                                        'public.performances'::regclass, 'public.venues'::regclass, 'public.artists'::regclass,
                                        'public.events'::regclass, 'public.event_series'::regclass)) = 11,
  'every synced table re-stamps its rows at commit (deferred constraint trigger)');

-- everything written so far "commits"
set constraints all immediate;
set constraints all deferred;
select rls_test.ok(current_setting('aftie.restamping', true) is distinct from 'on', 'the re-stamp guard is switched off again after a commit');

set local role authenticated;
set local request.jwt.claims to '{"sub":"dddddddd-0000-0000-0000-000000000004","role":"authenticated"}';
insert into rls_test.scratch select 'gap_base', public.pull_changes(0);
-- T1: slow write, not committed yet
insert into rls_test.scratch select 'gap_t1', rls_test.am($$[{"id":"0d000000-0000-0000-0000-000000000040","op":"entry.patch","data":{"id":":dentry_own","fields":{"caption":"written first, committed last"}}}]$$);
-- T2: a later write that commits first
insert into rls_test.scratch select 'gap_t2', rls_test.am($$[{"id":"0d000000-0000-0000-0000-000000000041","op":"follow.upsert","data":{"artist_id":":opener"}}]$$);
set constraints public.artist_follows_commit_order immediate;
set constraints all deferred;
insert into rls_test.scratch select 'gap_vb', to_jsonb((select row_version from public.artist_follows where artist_id = rls_test.id('opener')));
select rls_test.ok((rls_test.s('gap_t1')->'results'->0->>'row_version')::bigint < (rls_test.s('gap_vb'))::text::bigint
               and (select row_version from public.entries where id = rls_test.id('dentry_own')) < (rls_test.s('gap_vb'))::text::bigint,
  'before T1 commits, its row holds a version below one another device can already see (the old paging gap)');
-- T1 commits
set constraints all immediate;
set constraints all deferred;
select rls_test.ok((select row_version from public.entries where id = rls_test.id('dentry_own')) > (rls_test.s('gap_vb'))::text::bigint,
  'at commit the slow writer''s row is re-stamped above every version visible before it');
insert into rls_test.scratch select 'gap_pull', public.pull_changes((rls_test.s('gap_vb'))::text::bigint);
select rls_test.ok(exists (select 1 from jsonb_array_elements(rls_test.s('gap_pull')->'entries') e
                           where (e->>'id')::uuid = rls_test.id('dentry_own') and e->>'caption' = 'written first, committed last')
               and not exists (select 1 from jsonb_array_elements(rls_test.s('gap_pull')->'follows') f
                               where (f->>'artist_id')::uuid = rls_test.id('opener')),
  'a device holding the cursor from T2''s commit still receives T1''s change (and not T2''s again)');
select rls_test.ok(rls_test.drain(1) = 2, 'after re-stamping, paging one row at a time still collects every live entry');
-- deletes: the tombstone is re-stamped at commit too
insert into rls_test.scratch select 'gap_before_delete', public.pull_changes((rls_test.s('gap_pull')->>'next')::bigint);
select from rls_test.am($$[{"id":"0d000000-0000-0000-0000-000000000042","op":"follow.delete","data":{"artist_id":":opener"}}]$$);
set constraints all immediate;
set constraints all deferred;
select rls_test.ok((select count(*) from jsonb_array_elements(public.pull_changes((rls_test.s('gap_before_delete')->>'next')::bigint)->'tombstones') t
                    where t->>'entity' = 'artist_follow') = 1, 'a re-stamped tombstone is delivered past the previous cursor');
update public.entries set rating = 4 where id = rls_test.id('dentry_own');
update public.entries set rating = 5 where id = rls_test.id('dentry_own');
reset role;
insert into rls_test.scratch select 'gap_twice', to_jsonb((select last_value from pg_sequences where schemaname = 'public' and sequencename = 'row_version_seq'));
set constraints all immediate;
set constraints all deferred;
-- one re-stamp UPDATE: the bump trigger draws a value and the SET expression draws one, i.e. 2 draws
select rls_test.ok((select last_value from pg_sequences where schemaname = 'public' and sequencename = 'row_version_seq')
                   - (rls_test.s('gap_twice'))::text::bigint = 2,
  'a row written twice in one transaction is re-stamped once, and the re-stamp does not re-trigger itself');

-- ---------------------------------------------------------------------------
-- 2. parse quota release
-- ---------------------------------------------------------------------------
set local role service_role;
set local request.jwt.claims to '{"role":"service_role"}';
select rls_test.ok(public.consume_parse_quota(rls_test.id('dana'), 1) and not public.consume_parse_quota(rls_test.id('dana'), 1),
  'Dana uses her only slot');
select public.release_parse_quota(rls_test.id('dana'));
select rls_test.ok(public.consume_parse_quota(rls_test.id('dana'), 1), 'a released slot can be used again');
select public.release_parse_quota(rls_test.id('dana'));
select public.release_parse_quota(rls_test.id('dana'));
select rls_test.ok((select count from public.parse_quota where user_id = rls_test.id('dana') and day = current_date) = 0,
  'releasing never takes the count below zero');
reset role;
set local role authenticated;
set local request.jwt.claims to '{"sub":"ffffffff-0000-0000-0000-000000000006","role":"authenticated"}';
select rls_test.rejects($$select public.release_parse_quota(rls_test.id('finn'))$$, 'Finn cannot refill his own parse quota');
select rls_test.rejects($$select * from public.tour_refresh_batch()$$, 'Finn cannot call tour_refresh_batch');
select rls_test.rejects($$select public.mark_tour_checked(array[rls_test.id('radiohead')])$$, 'Finn cannot call mark_tour_checked');
select rls_test.rejects($$select public.claim_push_batch()$$, 'Finn cannot claim push notifications');
select rls_test.rejects($$select public.complete_push('[]'::jsonb)$$, 'Finn cannot mark push notifications');
select rls_test.rejects($$select * from public.tour_refresh_state$$, 'Finn cannot read tour_refresh_state');
reset role;
set local role anon;
set local request.jwt.claims to '{"role":"anon"}';
select rls_test.rejects($$select * from public.tour_refresh_state$$, 'anon cannot read tour_refresh_state');
select rls_test.rejects($$select public.claim_push_batch()$$, 'anon cannot claim push notifications');
reset role;

-- ---------------------------------------------------------------------------
-- 3. jobs: tour-refresh round robin and push-send claim/complete
-- ---------------------------------------------------------------------------
update public.user_settings set notify_tour_alerts = true where user_id = rls_test.id('dana');
insert into public.push_tokens (user_id, token, environment) values
  (rls_test.id('dana'), repeat('d1', 32), 'production'), (rls_test.id('dana'), repeat('d2', 32), 'sandbox');
insert into public.notifications_outbox (user_id, kind, event_id, artist_id) values
  (rls_test.id('dana'), 'tour_alert', rls_test.id('la'), rls_test.id('radiohead')),
  (rls_test.id('dana'), 'tour_alert', rls_test.id('coop'), rls_test.id('radiohead'));
insert into rls_test.scratch select 'artist_v0', to_jsonb((select row_version from public.artists where id = rls_test.id('radiohead')));

set local role service_role;
set local request.jwt.claims to '{"role":"service_role"}';
insert into rls_test.scratch select 'tr1', (select jsonb_agg(to_jsonb(b)) from public.tour_refresh_batch() b);
select rls_test.ok((select count(*) from jsonb_array_elements(rls_test.s('tr1')) b
                    where (b->>'artist_id')::uuid = rls_test.id('radiohead') and b->>'ticketmaster_id' = 'TMA-RADIOHEAD') = 1,
  'tour_refresh_batch picks a followed, Ticketmaster-linked artist of a user with tour alerts on');
select rls_test.ok(not exists (select 1 from jsonb_array_elements(coalesce(rls_test.s('tr1'), '[]')) b where b->>'ticketmaster_id' is null),
  'tour_refresh_batch never returns an artist without a Ticketmaster id');
select rls_test.ok(public.mark_tour_checked(array[rls_test.id('radiohead')]) = 1, 'mark_tour_checked stamps the artist');
select rls_test.ok(not exists (select 1 from public.tour_refresh_batch() b where b.artist_id = rls_test.id('radiohead')),
  'a checked artist is not due again within 24 hours');
select rls_test.ok((select row_version from public.artists where id = rls_test.id('radiohead')) = (rls_test.s('artist_v0'))::text::bigint,
  'stamping a tour check does not bump the artist''s row_version (no daily re-pull for followers)');
update public.tour_refresh_state set checked_at = now() - interval '25 hours';
select rls_test.ok(exists (select 1 from public.tour_refresh_batch() b where b.artist_id = rls_test.id('radiohead')), 'after 24 hours it is due again');
select rls_test.ok(not exists (select 1 from public.tour_refresh_batch(60, 0)), 'the daily allocation caps the batch');

insert into rls_test.scratch select 'push1', public.claim_push_batch();
select rls_test.ok(jsonb_array_length(rls_test.s('push1')) = 1
               and (rls_test.s('push1')->0->>'user_id')::uuid = rls_test.id('dana')
               and jsonb_array_length(rls_test.s('push1')->0->'outbox_ids') = 2
               and jsonb_array_length(rls_test.s('push1')->0->'tokens') = 2,
  'claim_push_batch rolls a user''s queued alerts into one notification with all of her tokens');
select rls_test.ok((select bool_and(i->>'artist' = 'Radiohead' and i ? 'venue' and i ? 'starts_on')
                    from jsonb_array_elements(rls_test.s('push1')->0->'items') i)
               and (rls_test.s('push1')->0->'items'->0->>'starts_on') <= (rls_test.s('push1')->0->'items'->1->>'starts_on'),
  'claimed items carry the catalog facts to render copy, soonest first');
select rls_test.ok(jsonb_array_length(public.claim_push_batch()) = 0, 'claimed rows are not handed out twice');
select rls_test.ok((select complete_push->>'retry' = '2' from public.complete_push(jsonb_build_array(jsonb_build_object(
                     'outbox_ids', rls_test.s('push1')->0->'outbox_ids', 'status', 'retry')))),
  'a retry releases the claim');
insert into rls_test.scratch select 'push2', public.claim_push_batch();
select rls_test.ok(jsonb_array_length(rls_test.s('push2')) = 1, 'released rows can be claimed again');
select rls_test.ok((select complete_push = '{"sent": 2, "retry": 0, "failed": 0, "tokens_deleted": 1}'::jsonb
                    from public.complete_push(jsonb_build_array(jsonb_build_object(
                      'outbox_ids', rls_test.s('push2')->0->'outbox_ids', 'status', 'sent', 'dead_tokens', jsonb_build_array(upper(repeat('d2', 32))))))),
  'complete_push marks sent and deletes a dead token');
select rls_test.ok((select count(*) from public.notifications_outbox where user_id = rls_test.id('dana') and status = 'sent' and sent_at is not null and claimed_at is null) = 2
               and (select count(*) from public.push_tokens where user_id = rls_test.id('dana')) = 1, 'outbox and tokens reflect the send');
reset role;
insert into public.notifications_outbox (user_id, kind, event_id, artist_id)
  select rls_test.id('dana'), 'tour_alert', id, null from public.events where id = rls_test.id('fest');
set local role service_role;
set local request.jwt.claims to '{"role":"service_role"}';
select rls_test.ok(jsonb_array_length(public.claim_push_batch()) = 0, 'at most one tour alert per user per day: a new alert waits');
select rls_test.fails($$select public.complete_push('[{"outbox_ids":[],"status":"bogus"}]'::jsonb)$$, 'complete_push refuses an unknown status');
reset role;

-- schedules (20261210000001_wave_b_cron.sql): no pg_cron/pg_net here, so the migration skipped them;
-- the invoker exists, is service-role only, and does nothing without its Vault secrets
select rls_test.ok(not has_function_privilege(r, 'public.jobs_invoke(text)', 'execute'), r || ' has no EXECUTE on public.jobs_invoke(text)')
from unnest(array['anon', 'authenticated']) r;
set local role service_role;
set local request.jwt.claims to '{"role":"service_role"}';
select rls_test.ok(public.jobs_invoke('push-send') is null, 'jobs_invoke is a no-op without pg_net and the Vault secrets');
select rls_test.fails($$select public.jobs_invoke('nonsense')$$, 'jobs_invoke refuses an unknown job');
reset role;

delete from auth.users where id = rls_test.id('dana');
select rls_test.ok(not exists (select 1 from public.sync_mutation_log where user_id = rls_test.id('dana'))
               and not exists (select 1 from public.rate_buckets where user_id = rls_test.id('dana')),
  'deleting an account deletes its idempotency log and rate buckets');

\echo 'ALL RLS TESTS PASSED'
rollback;
