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

\echo 'ALL RLS TESTS PASSED'
rollback;
