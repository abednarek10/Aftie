-- Aftie · Wave B server side.
--   1. Commit-ordered row versions: closes the pull_changes paging gap (ARCHITECTURE §5.2).
--   2. parse quota release (the `parse` Edge Function gives the slot back when the model is unreachable).
--   3. jobs support: tour-refresh round robin, push-send claim/complete (ARCHITECTURE §4.5, §4.7).
--
-- ADDITIVE ONLY. No table, column or function signature from Stage 1/2 or Sync v2 is dropped or retyped.
-- pull_changes and apply_mutations keep their signatures and their JSON shapes; a cursor stays an
-- opaque bigint.

-- ===========================================================================
-- 1. Commit-ordered row versions
-- ===========================================================================
-- The gap. row_version is drawn from row_version_seq by a BEFORE trigger, i.e. when a row is
-- WRITTEN, but other sessions see it only when its transaction COMMITS. Two writers:
--
--     T1: update entry A          -> A.row_version = 10   (T1 still open)
--     T2: update entry B, commit  -> B.row_version = 11
--     device: pull_changes(9)     -> sees B only; next = 11
--     T1: commit                  -> A (10) is now visible ...
--     device: pull_changes(11)    -> ... but 10 <= 11, so A is never delivered.
--
-- Any cursor over a draw-time sequence has this hole (a slow apply_mutations batch, a catalog ingest
-- that runs longer than a user's write, etc.).
--
-- The fix: a row's FINAL version is drawn at COMMIT, and commits that draw versions are serialised.
--   * Every synced table gets a DEFERRABLE INITIALLY DEFERRED constraint trigger. Constraint triggers
--     fire at commit, after every statement of the transaction has run.
--   * The trigger takes one transaction-scoped advisory lock (sync_commit_lock_key()), so only one
--     transaction at a time is in its "stamp and commit" phase. The lock is released only after the
--     commit is visible to other sessions (Postgres releases locks after ProcArrayEndTransaction).
--   * Under that lock it re-stamps each row it wrote with a fresh nextval().
-- So the versions every OTHER session can see always form a prefix of the sequence: a transaction
-- that commits later re-stamps with versions above everything already visible, and a cursor taken
-- from visible rows can never be passed by a row that becomes visible afterwards. In the example,
-- T1 re-stamps A to 12 at commit and the device's pull_changes(11) delivers it.
--
-- Inside its own transaction a writer still sees the provisional (draw-time) version, which is
-- monotonic too, so a pull inside the writing transaction behaves as before. apply_mutations still
-- returns that provisional row_version; the committed version is always >= it.
--
-- Cost: one extra UPDATE per written row at commit, and commits that touch synced tables are serialised
-- (a few ms each at today's volume). If that ever becomes a bottleneck the alternative is an
-- xid8/pg_snapshot watermark with a (xid, version) cursor, which needs a new cursor format.
--
-- Loop guard: the re-stamp UPDATE runs with the transaction-local setting aftie.restamping = 'on';
-- the constraint triggers' WHEN clause is evaluated when a row event is QUEUED, so the re-stamp itself
-- queues nothing. A row written several times re-stamps once: only the event whose NEW.row_version is
-- still the row's current version matches (row_version is unique across every table: one sequence).

create or replace function public.sync_commit_lock_key() returns bigint
language sql immutable set search_path = '' as $$ select 7316028453010001::bigint $$;

-- tg_argv[0] (optional): a uuid column that leads an index with row_version on this table, so the
-- re-stamp is an index lookup ((user_id, row_version) on user tables; (event_id, row_version) on
-- performances). Catalog tables have a plain row_version index.
create or replace function public.sync_commit_order() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock(public.sync_commit_lock_key());
  perform set_config('aftie.restamping', 'on', true);
  if tg_nargs = 0 then
    execute format('update public.%I set row_version = nextval(''public.row_version_seq'') where row_version = $1', tg_table_name)
      using new.row_version;
  else
    execute format('update public.%I set row_version = nextval(''public.row_version_seq'') where row_version = $1 and %I = $2',
                   tg_table_name, tg_argv[0])
      using new.row_version, (to_jsonb(new) ->> tg_argv[0])::uuid;
  end if;
  perform set_config('aftie.restamping', 'off', true);
  return null;
end $$;

do $$
declare r record;
begin
  for r in select * from (values
      ('profiles', 'id'), ('user_settings', 'user_id'), ('entries', 'user_id'), ('artist_follows', 'user_id'),
      ('entry_photos', 'user_id'), ('sync_tombstones', 'user_id'), ('performances', 'event_id'),
      ('venues', null), ('artists', null), ('events', null), ('event_series', null)
    ) as t(tbl, keycol) loop
    execute format(
      'create constraint trigger %I after insert or update on public.%I deferrable initially deferred for each row '
      'when (current_setting(''aftie.restamping'', true) is distinct from ''on'') '
      'execute function public.sync_commit_order(%s)',
      r.tbl || '_commit_order', r.tbl, coalesce(quote_literal(r.keycol), ''));
  end loop;
end $$;

revoke all on function public.sync_commit_order()      from public, anon, authenticated;
revoke all on function public.sync_commit_lock_key()    from public, anon, authenticated;
grant execute on function public.sync_commit_lock_key() to service_role;

-- ===========================================================================
-- 2. parse quota: give a slot back when the model could not be reached
-- ===========================================================================
-- consume_parse_quota (Stage 2) takes one of the 50 daily slots before the call. When the call fails
-- for a reason that is not the user's (no answer, 5xx, timeout) the Edge Function releases it, so an
-- outage never burns a user's day. Never below zero.
create or replace function public.release_parse_quota(p_user uuid) returns void
language sql security definer set search_path = '' as $$
  update public.parse_quota q set count = q.count - 1
  where q.user_id = p_user and q.day = current_date and q.count > 0;
$$;
revoke all on function public.release_parse_quota(uuid) from public, anon, authenticated;
grant execute on function public.release_parse_quota(uuid) to service_role;

-- ===========================================================================
-- 3. jobs: tour-refresh and push-send (service role only)
-- ===========================================================================

-- Tour-refresh round robin. Kept OUT of artists.tour_checked_at on purpose: any UPDATE of an artist
-- bumps its row_version, and stamping every followed artist daily would make every follower's device
-- re-pull those artists every day for nothing. artists.tour_checked_at stays as it is (unused).
create table public.tour_refresh_state (
  artist_id   uuid primary key references public.artists (id) on delete cascade,
  checked_at  timestamptz not null default now()
);
create index tour_refresh_state_checked_idx on public.tour_refresh_state (checked_at);
alter table public.tour_refresh_state enable row level security;
revoke all on public.tour_refresh_state from anon, authenticated;

-- Followed, Ticketmaster-linked shared artists that are due (not checked in 24h), least recently
-- checked first. Only follows with alerts on, of users with tour alerts on, count. At most p_limit
-- per call and p_daily per UTC day (ARCHITECTURE §4.6: tour-refresh gets 1,500 Ticketmaster calls/day).
create or replace function public.tour_refresh_batch(p_limit integer default 60, p_daily integer default 1500)
returns table (artist_id uuid, ticketmaster_id text)
language sql stable security invoker set search_path = '' as $$
  select a.id, a.external_ids ->> 'ticketmaster'
  from public.artists a
  left join public.tour_refresh_state t on t.artist_id = a.id
  where a.created_by is null
    and a.external_ids ? 'ticketmaster'
    and (t.checked_at is null or t.checked_at < now() - interval '24 hours')
    and exists (select 1 from public.artist_follows f
                join public.user_settings s on s.user_id = f.user_id and s.notify_tour_alerts
                where f.artist_id = a.id and f.alerts)
  order by t.checked_at nulls first, a.id
  limit greatest(0, least(coalesce(p_limit, 60), 200,
                          coalesce(p_daily, 1500)
                          - (select count(*) from public.tour_refresh_state c
                             where c.checked_at >= date_trunc('day', now() at time zone 'UTC') at time zone 'UTC')::integer))
$$;

create or replace function public.mark_tour_checked(p_artist_ids uuid[]) returns integer
language plpgsql security invoker set search_path = '' as $$
declare n integer;
begin
  insert into public.tour_refresh_state (artist_id, checked_at)
  select distinct a.id, now() from public.artists a where a.id = any(coalesce(p_artist_ids, '{}'))
  on conflict (artist_id) do update set checked_at = excluded.checked_at;
  get diagnostics n = row_count;
  return n;
end $$;

-- push-send: claim queued tour alerts, one rolled-up notification per user (ARCHITECTURE §4.5:
-- at most one tour alert per user per day). A claim lasts 10 minutes; a sender that dies mid-batch
-- leaves its rows to the next run. Sending is the Edge Function's job; this only reads and marks.
alter table public.notifications_outbox add column claimed_at timestamptz;

-- Returns [{user_id, outbox_ids: [uuid], tokens: [{token, environment}],
--           items: [{event_id, artist, venue, city, starts_on}] (soonest first, at most 3)}]
-- No copy is stored anywhere; the sender renders it from these catalog facts.
create or replace function public.claim_push_batch(p_limit integer default 100) returns jsonb
language plpgsql security invoker set search_path = '' as $$
declare v_out jsonb;
begin
  with due as (
    select o.user_id
    from public.notifications_outbox o
    where o.status = 'queued' and o.kind = 'tour_alert'
      and (o.claimed_at is null or o.claimed_at < now() - interval '10 minutes')
      and not exists (select 1 from public.notifications_outbox s
                      where s.user_id = o.user_id and s.kind = 'tour_alert' and s.status = 'sent'
                        and s.sent_at > now() - interval '20 hours')
    group by o.user_id
    order by min(o.created_at), o.user_id
    limit least(greatest(coalesce(p_limit, 100), 1), 500)
  ), claimed as (
    update public.notifications_outbox o set claimed_at = now()
    from due
    where o.user_id = due.user_id and o.status = 'queued' and o.kind = 'tour_alert'
      and (o.claimed_at is null or o.claimed_at < now() - interval '10 minutes')
    returning o.id, o.user_id, o.event_id, o.artist_id
  )
  select coalesce(jsonb_agg(u.payload order by u.user_id), '[]'::jsonb) into v_out
  from (
    select c.user_id, jsonb_build_object(
      'user_id', c.user_id,
      'outbox_ids', jsonb_agg(c.id order by c.id),
      'tokens', coalesce((select jsonb_agg(jsonb_build_object('token', t.token, 'environment', t.environment) order by t.token)
                          from public.push_tokens t where t.user_id = c.user_id), '[]'::jsonb),
      'items', (select coalesce(jsonb_agg(i.item order by i.starts_on, i.event_id), '[]'::jsonb) from (
                  select e.id as event_id, e.starts_on,
                         jsonb_build_object('event_id', e.id, 'starts_on', e.starts_on,
                                            'artist', coalesce(a.name, (select a2.name from public.event_artists ea
                                                                         join public.artists a2 on a2.id = ea.artist_id
                                                                         where ea.event_id = e.id order by ea.billing_order limit 1)),
                                            'venue', v.name, 'city', v.city) as item
                  from public.events e
                  left join public.venues v on v.id = e.venue_id
                  left join lateral (select c2.artist_id from claimed c2 where c2.user_id = c.user_id and c2.event_id = e.id limit 1) ca on true
                  left join public.artists a on a.id = ca.artist_id
                  where e.id in (select c3.event_id from claimed c3 where c3.user_id = c.user_id)
                  order by e.starts_on, e.id
                  limit 3) i)
    ) as payload
    from claimed c
    group by c.user_id
  ) u;
  return v_out;
end $$;

-- p_results: [{outbox_ids: [uuid], status: 'sent'|'failed'|'retry', dead_tokens?: [text]}]
--   sent  -> status sent, sent_at now     failed -> status failed     retry -> claim released
--   dead_tokens (APNs 410 / BadDeviceToken) are deleted wherever they are registered.
create or replace function public.complete_push(p_results jsonb) returns jsonb
language plpgsql security invoker set search_path = '' as $$
declare r jsonb; ids uuid[]; n_sent integer := 0; n_failed integer := 0; n_retry integer := 0; n_tok integer := 0; k integer;
begin
  if p_results is null or jsonb_typeof(p_results) <> 'array' then
    raise exception 'complete_push: results must be an array' using errcode = '22023';
  end if;
  for r in select x.value from jsonb_array_elements(p_results) x loop
    ids := public.jsonb_uuid_array(r->'outbox_ids');
    case r->>'status'
      when 'sent' then
        update public.notifications_outbox set status = 'sent', sent_at = now(), claimed_at = null
        where id = any(ids) and status = 'queued';
        get diagnostics k = row_count; n_sent := n_sent + k;
      when 'failed' then
        update public.notifications_outbox set status = 'failed', claimed_at = null
        where id = any(ids) and status = 'queued';
        get diagnostics k = row_count; n_failed := n_failed + k;
      when 'retry' then
        update public.notifications_outbox set claimed_at = null where id = any(ids) and status = 'queued';
        get diagnostics k = row_count; n_retry := n_retry + k;
      else
        raise exception 'complete_push: unknown status' using errcode = '22023';
    end case;
    if jsonb_typeof(r->'dead_tokens') = 'array' then
      delete from public.push_tokens t
      where t.token in (select lower(x) from jsonb_array_elements_text(r->'dead_tokens') x);
      get diagnostics k = row_count; n_tok := n_tok + k;
    end if;
  end loop;
  return jsonb_build_object('sent', n_sent, 'failed', n_failed, 'retry', n_retry, 'tokens_deleted', n_tok);
end $$;

revoke all on function public.tour_refresh_batch(integer, integer) from public, anon, authenticated;
revoke all on function public.mark_tour_checked(uuid[])            from public, anon, authenticated;
revoke all on function public.claim_push_batch(integer)            from public, anon, authenticated;
revoke all on function public.complete_push(jsonb)                 from public, anon, authenticated;
grant execute on function public.tour_refresh_batch(integer, integer) to service_role;
grant execute on function public.mark_tour_checked(uuid[])            to service_role;
grant execute on function public.claim_push_batch(integer)            to service_role;
grant execute on function public.complete_push(jsonb)                 to service_role;
