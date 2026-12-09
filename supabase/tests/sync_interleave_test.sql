-- pull_changes paging gap, with REAL concurrent sessions (20261210000000_wave_b.sql §1).
-- Run by scripts/test-rls.sh after rls_test.sql, against the throwaway cluster only (it COMMITS data,
-- then deletes it). Needs the dblink extension (shipped with the PostgreSQL server packages) and
-- psql -v conninfo=... pointing at the same database.
--
--   writer T1 (slow): begins, patches Ivy's entry A          -> provisional version, not committed
--   writer T2 (fast): patches Ivy's settings and COMMITS    -> visible
--   reader:           pulls from Ivy's cursor                -> sees T2's row only, gets cursor c1
--   writer T1:        COMMITS
--   reader:           pulls from c1                          -> MUST contain A
-- Under a draw-time version A's version is below c1, so the second pull skipped it.

\set ON_ERROR_STOP 1
create extension if not exists dblink;

create schema itest;
create function itest.ok(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is distinct from true then raise exception 'FAIL: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;

-- run one statement in a named session as Ivy and return its jsonb result
create function itest.as_ivy(conn text, q text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  select x.v into r from dblink(conn, q) as x(v jsonb);
  return r;
end $$;

-- committed setup
insert into auth.users (id) values ('99999999-0000-0000-0000-000000000009');
set role authenticated;
set request.jwt.claims to '{"sub":"99999999-0000-0000-0000-000000000009","role":"authenticated"}';
select public.apply_mutations($$[
  {"id":"09000000-0000-0000-0000-000000000001","op":"manual_event.upsert","data":{
     "artist":{"id":"09100000-0000-0000-0000-000000000001","name":"Ivy's Band"},
     "lineup":[{"id":"09100000-0000-0000-0000-000000000002","name":"Ivy's Opener"}],
     "event":{"id":"09200000-0000-0000-0000-000000000001","name":"Ivy Night","starts_on":"2026-10-01"}}},
  {"id":"09000000-0000-0000-0000-000000000002","op":"entry.insert","data":{"id":"09300000-0000-0000-0000-000000000001","event_id":"09200000-0000-0000-0000-000000000001","status":"attended"}}
]$$::jsonb);
reset role;
reset request.jwt.claims;

\o /dev/null
select dblink_connect('t1', :'conninfo');
select dblink_connect('t2', :'conninfo');
select dblink_connect('reader', :'conninfo');
select dblink_exec(c, $$set role authenticated$$) from unnest(array['t1', 't2', 'reader']) c;
select dblink_exec(c, $$set request.jwt.claims to '{"sub":"99999999-0000-0000-0000-000000000009","role":"authenticated"}'$$)
from unnest(array['t1', 't2', 'reader']) c;

\o
create temp table r (k text primary key, v jsonb);
insert into r select 'c0', itest.as_ivy('reader', $$select public.pull_changes(0)$$);
select itest.ok((select jsonb_array_length(v->'entries') = 1 and not (v->>'more')::boolean from r where k = 'c0'), 'reader starts from a full pull');

-- T1: slow writer, left open
\o /dev/null
select dblink_exec('t1', 'begin');
\o
insert into r select 't1', itest.as_ivy('t1', $$select public.apply_mutations('[{"id":"09000000-0000-0000-0000-000000000010","op":"entry.patch","data":{"id":"09300000-0000-0000-0000-000000000001","fields":{"caption":"slow"}}}]'::jsonb)$$);
-- T2: later writer, commits at once (autocommit)
insert into r select 't2', itest.as_ivy('t2', $$select public.apply_mutations('[{"id":"09000000-0000-0000-0000-000000000011","op":"settings.patch","data":{"fields":{"home_city":"York"}}}]'::jsonb)$$);
-- reader pulls between T2's and T1's commits
insert into r select 'p1', itest.as_ivy('reader', format('select public.pull_changes(%s)', (select v->>'next' from r where k = 'c0')));
select itest.ok((select v->'settings'->>'home_city' = 'York' and jsonb_array_length(v->'entries') = 0 from r where k = 'p1'),
  'between the commits the reader sees T2''s settings change but not T1''s uncommitted patch');
select itest.ok((select (t1.v->'results'->0->>'row_version')::bigint < (p1.v->>'next')::bigint from r t1, r p1 where t1.k = 't1' and p1.k = 'p1'),
  'T1''s draw-time version is below the reader''s new cursor (the old scheme would skip it)');

\o /dev/null
select dblink_exec('t1', 'commit');
\o
insert into r select 'p2', itest.as_ivy('reader', format('select public.pull_changes(%s)', (select v->>'next' from r where k = 'p1')));
select itest.ok((select exists (select 1 from jsonb_array_elements(v->'entries') e where e->>'caption' = 'slow')
                        and v->'settings' = 'null'::jsonb from r where k = 'p2'),
  'after T1 commits, a pull from the reader''s cursor delivers T1''s patch: no gap');

\o /dev/null
select dblink_disconnect(c) from unnest(array['t1', 't2', 'reader']) c;
delete from auth.users where id = '99999999-0000-0000-0000-000000000009';
delete from public.events where id = '09200000-0000-0000-0000-000000000001';
drop function itest.ok(boolean, text), itest.as_ivy(text, text);
drop schema itest;
\o
\echo 'SYNC INTERLEAVE TEST PASSED'
