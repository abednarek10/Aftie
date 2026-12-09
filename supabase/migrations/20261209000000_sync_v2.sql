-- Aftie · Sync v2 server side + Edge Function preflight and upstream budgets.
-- Spec: docs/architecture/ARCHITECTURE.md §4.4 (edge_preflight), §4.6 (take_upstream), §5.2–5.3 (Sync v2);
-- data: docs/architecture/DATA_MODEL.md §6 (rate_buckets, upstream_budget), §17 (row_version, tombstones).
--
-- ADDITIVE ONLY. Nothing from Stage 1 or Stage 2 is dropped, renamed or retyped. Stage 1 clients keep
-- writing through PostgREST exactly as before; Sync v2 clients use the two RPCs below instead.
--
-- Security shape:
--   * apply_mutations / pull_changes are SECURITY INVOKER: they run as the signed-in caller, so every
--     read and write goes through the same RLS policies as a direct PostgREST call. They ALSO filter
--     by auth.uid() explicitly (belt and braces), and refuse to run without a signed-in user.
--   * edge_preflight / take_upstream / catalog_* are for the Edge Functions only (service role).
--     EXECUTE is revoked from public, anon and authenticated. They are SECURITY INVOKER too: the
--     service role already bypasses RLS, so SECURITY DEFINER would add nothing but risk.
--   * No function here is SECURITY DEFINER. The only definer code on these paths is Stage 2's
--     (register_push_token, redirect resolution, tombstone triggers), unchanged.

-- ---------------------------------------------------------------------------
-- Idempotency ledger: one row per applied client mutation id, per user.
-- A batch that is re-sent (the response was lost) gets the stored result back instead of being
-- applied twice. Own rows only; a user tampering with their own ledger can only confuse themselves.
-- Diagnostics are deliberately NOT logged here: client_diagnostics has no user id, and a ledger row
-- would re-link a crash report to a person. applied_at is coarse (hour) for the same reason.
-- ---------------------------------------------------------------------------
create table public.sync_mutation_log (
  user_id      uuid not null default auth.uid() references auth.users (id) on delete cascade,
  mutation_id  uuid not null,
  op           text not null check (char_length(op) between 1 and 40),
  result       jsonb not null default '{}'::jsonb check (pg_column_size(result) <= 2048),
  applied_at   timestamptz not null default date_trunc('hour', now()),
  primary key (user_id, mutation_id)
);
create index sync_mutation_log_applied_idx on public.sync_mutation_log (applied_at);

alter table public.sync_mutation_log enable row level security;
revoke all on public.sync_mutation_log from anon, authenticated;
grant select, insert, update on public.sync_mutation_log to authenticated;
create policy sync_mutation_log_select on public.sync_mutation_log for select to authenticated using (user_id = (select auth.uid()));
create policy sync_mutation_log_insert on public.sync_mutation_log for insert to authenticated with check (user_id = (select auth.uid()));
create policy sync_mutation_log_update on public.sync_mutation_log for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

create trigger sync_mutation_log_pin_owner before update on public.sync_mutation_log
  for each row execute function public.user_settings_pin_owner();

-- ---------------------------------------------------------------------------
-- sync_state: the tombstone floor. Tombstones live 90 days; once any are pruned, a cursor older
-- than the newest pruned tombstone cannot be served incrementally, so pull_changes answers
-- {resync: true} and the client falls back to a full pull + mark-and-sweep (ARCHITECTURE §5.2).
-- A single global number; readable by signed-in users (it reveals nothing about anyone).
-- ---------------------------------------------------------------------------
create table public.sync_state (
  id               boolean primary key default true check (id),
  tombstone_floor  bigint not null default 0
);
insert into public.sync_state default values;

alter table public.sync_state enable row level security;
revoke all on public.sync_state from anon, authenticated;
grant select on public.sync_state to authenticated;
create policy sync_state_select on public.sync_state for select to authenticated using (true);

-- Tombstone pruning now raises the floor first. prune_stage2() keeps its signature and grants and
-- delegates its tombstone line here, so either entry point is safe.
create or replace function public.prune_sync_v2() returns void
language plpgsql set search_path = '' as $$
declare v_max bigint;
begin
  select max(t.row_version) into v_max from public.sync_tombstones t where t.deleted_at < now() - interval '90 days';
  if v_max is not null then
    update public.sync_state set tombstone_floor = greatest(tombstone_floor, v_max);
    delete from public.sync_tombstones where deleted_at < now() - interval '90 days';
  end if;
  delete from public.sync_mutation_log where applied_at < now() - interval '30 days';
  -- Licensed upstream content (Ticketmaster) in the response cache goes as soon as it expires,
  -- not after prune_events_cache()'s 7-day grace (DATA_MODEL §14: TM data is a cache).
  delete from public.events_cache where expires_at < now() and cache_key like 'tm:%';
end $$;

create or replace function public.prune_stage2() returns void
language sql security definer set search_path = '' as $$
  delete from public.parse_quota where day < current_date - 2;
  delete from public.notifications_outbox where created_at < now() - interval '7 days';
  delete from public.push_tokens where last_seen_at < now() - interval '90 days';
  select public.prune_sync_v2();
  delete from public.client_diagnostics where created_at < now() - interval '90 days';
  delete from public.analytics_events where occurred_at < now() - interval '13 months';
  delete from public.aggregate_cycles c where c.completed_at < now() - interval '2 years'
    and not exists (select 1 from public.aggregate_cells a where a.cycle_id = c.id);
$$;

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------
-- JSON array of uuid strings -> uuid[] (order kept). Anything else -> '{}'.
create or replace function public.jsonb_uuid_array(j jsonb) returns uuid[]
language sql immutable set search_path = '' as $$
  select case when jsonb_typeof(j) = 'array'
              then array(select t.x::uuid from jsonb_array_elements_text(j) with ordinality as t(x, n) order by t.n)
              else '{}'::uuid[] end
$$;

-- SQLSTATE -> the short rejection code the client sees. Error messages are never returned: they can
-- echo values, and the client only needs to know whether retrying could help (it can't).
create or replace function public.sync_error_code(p_state text) returns text
language sql immutable set search_path = '' as $$
  select case
    when p_state = '42501' then 'forbidden'                   -- RLS / grants
    when p_state = '23505' then 'duplicate'                   -- unique
    when p_state = '23503' then 'not_found'                   -- FK target missing
    when p_state like '22%' or p_state like '23%' or p_state = 'P0001' then 'invalid'
    else 'error'
  end
$$;

-- ---------------------------------------------------------------------------
-- apply_mutations(batch): Sync v2 push (ARCHITECTURE §5.2, §5.3).
--
-- batch: JSON array (<= 100) of { "id": <client mutation uuid>, "op": <op>, "data": {...} }
-- Ops (data fields):
--   entry.insert        {id, event_id, status?, rating?, caption?, sets_seen?, sets_planned?, is_private?, added_via?}
--                       Another device already logged this show -> folds into that row (non-null fields
--                       only; attended beats going; more private wins) and returns its row_id.
--                       The id already exists for this user -> treated as entry.patch of the given fields.
--   entry.patch         {id, fields: {event_id?, status?, rating?, caption?, sets_seen?, sets_planned?,
--                       is_private?, added_via?}}  only the given columns change (field-level merge).
--                       Missing row -> {status: conflict, code: gone}; the client resurrects with entry.insert.
--   entry.delete        {id}
--   manual_event.upsert {venue?: {id,name,city?,region?,country?,lat?,lng?}, artist: {id,name},
--                        lineup?: [{id,name}], event: {id,type?,name,starts_on,ends_on?,venue_id?}}
--                       (the Stage 1 ManualEventBundle; created_by is always the caller)
--   manual_event.delete {event_id}
--   follow.upsert       {artist_id, source?, alerts?}      follow.delete {artist_id}
--   settings.patch      {fields: {aggregate_opt_in?, home_city?, home_lat?, home_lng?, notify_tour_alerts?,
--                        notify_recap_prompt?, notify_on_this_day?, notify_set_times?}}
--   profile.patch       {fields: {display_name?}}
--   push_token.upsert   {token, environment?}              push_token.delete {token}
--   entry_photo.upsert  {id?, entry_id, cloud_identifier, position?}   entry_photo.delete {id}
--   analytics.track     {name, properties?, occurred_at}
--   diagnostic.report   {app_version, os_version, device_class, kind, signature?, payload?}
--
-- Returns {"results": [{id, op, status: ok|rejected|conflict, code?, row_id?, row_version?, replayed?}]}
-- in batch order. Each op runs in its own savepoint inside one transaction, so a rejected op does not
-- undo the others. Transient failures (serialization, deadlock, resources) abort the whole call, so the
-- client keeps the batch and retries it; already-applied ops then come back as replays.
-- ---------------------------------------------------------------------------
create or replace function public.apply_mutations(batch jsonb)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  uid      uuid := auth.uid();
  m        jsonb;
  d        jsonb;
  f        jsonb;
  mid      uuid;
  v_op     text;
  res      jsonb;
  results  jsonb := '[]'::jsonb;
  st       text;
  v_row    uuid;
  v_ver    bigint;
  v_event  uuid;
  v_n      integer;
  v_claimed boolean;
begin
  if uid is null then
    raise exception 'apply_mutations: not signed in' using errcode = '42501';
  end if;
  if batch is null or jsonb_typeof(batch) <> 'array' then
    raise exception 'apply_mutations: batch must be a JSON array' using errcode = '22023';
  end if;
  if jsonb_array_length(batch) > 100 then
    raise exception 'apply_mutations: at most 100 mutations per batch' using errcode = '22023';
  end if;

  for m in select b.value from jsonb_array_elements(batch) with ordinality as b(value, n) order by b.n loop
    v_op := m->>'op';
    d := coalesce(m->'data', '{}'::jsonb);
    mid := null;
    res := null;
    if (m->>'id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      mid := (m->>'id')::uuid;
    end if;

    if mid is null then
      res := jsonb_build_object('status', 'rejected', 'code', 'invalid_mutation_id');
    elsif jsonb_typeof(d) <> 'object' then
      res := jsonb_build_object('status', 'rejected', 'code', 'invalid');
    end if;

    if res is null then
      begin
        -- Claim the mutation id first. A concurrent call with the same id blocks here until the
        -- first commits, then sees the claim and replays its result: an op is never applied twice.
        v_claimed := true;
        if v_op is distinct from 'diagnostic.report' then
          insert into public.sync_mutation_log (user_id, mutation_id, op, result)
          values (uid, mid, left(coalesce(v_op, '?'), 40), '{"status":"pending"}')
          on conflict (user_id, mutation_id) do nothing;
          v_claimed := found;
        end if;

        if not v_claimed then
          select l.result || jsonb_build_object('replayed', true) into res
          from public.sync_mutation_log l where l.user_id = uid and l.mutation_id = mid;
        else
          v_row := null; v_ver := null;
          case v_op

          -- ---- entries ------------------------------------------------------------
          when 'entry.insert' then
            v_row := (d->>'id')::uuid;
            if v_row is not null and exists (select 1 from public.entries e where e.id = v_row and e.user_id = uid) then
              d := jsonb_build_object('id', v_row, 'fields', d - 'id' - 'user_id');
              v_op := 'entry.patch';  -- fall through below
            else
              insert into public.entries as e (id, user_id, event_id, status, rating, caption, sets_seen, sets_planned, is_private, added_via)
              values (
                coalesce(v_row, gen_random_uuid()), uid, (d->>'event_id')::uuid,
                coalesce((d->>'status')::public.entry_status, 'going'),
                (d->>'rating')::smallint, d->>'caption',
                public.jsonb_uuid_array(d->'sets_seen'), public.jsonb_uuid_array(d->'sets_planned'),
                coalesce((d->>'is_private')::boolean, true), (d->>'added_via')::public.entry_origin
              )
              on conflict (user_id, event_id) do update set
                status       = case when e.status = 'attended' or excluded.status = 'attended'
                                    then 'attended'::public.entry_status else excluded.status end,
                rating       = coalesce(excluded.rating, e.rating),
                caption      = coalesce(nullif(excluded.caption, ''), e.caption),
                sets_seen    = case when cardinality(excluded.sets_seen) > 0 then excluded.sets_seen else e.sets_seen end,
                sets_planned = case when cardinality(excluded.sets_planned) > 0 then excluded.sets_planned else e.sets_planned end,
                is_private   = e.is_private or excluded.is_private,
                added_via    = coalesce(e.added_via, excluded.added_via)
              returning e.id, e.row_version into v_row, v_ver;
              res := jsonb_build_object('status', 'ok', 'row_id', v_row, 'row_version', v_ver);
            end if;

          when 'entry.delete' then
            delete from public.entries e where e.id = (d->>'id')::uuid and e.user_id = uid;
            get diagnostics v_n = row_count;
            res := jsonb_build_object('status', 'ok', 'deleted', v_n > 0);

          -- ---- private (manual) catalog rows ---------------------------------------
          when 'manual_event.upsert' then
            if jsonb_typeof(d->'venue') = 'object' then
              insert into public.venues as v (id, name, city, region, country, lat, lng, created_by)
              values ((d->'venue'->>'id')::uuid, d->'venue'->>'name', d->'venue'->>'city', d->'venue'->>'region',
                      d->'venue'->>'country', (d->'venue'->>'lat')::double precision, (d->'venue'->>'lng')::double precision, uid)
              on conflict (id) do update set name = excluded.name, city = excluded.city,
                region = coalesce(excluded.region, v.region), country = coalesce(excluded.country, v.country),
                lat = coalesce(excluded.lat, v.lat), lng = coalesce(excluded.lng, v.lng);
            end if;
            -- the headliner plus any extra billed artists, in billing order
            for f in select x.value from jsonb_array_elements(
                       jsonb_build_array(d->'artist') || case when jsonb_typeof(d->'lineup') = 'array' then d->'lineup' else '[]'::jsonb end
                     ) as x(value) where jsonb_typeof(x.value) = 'object' loop
              insert into public.artists as a (id, name, created_by) values ((f->>'id')::uuid, f->>'name', uid)
              on conflict (id) do update set name = excluded.name;
            end loop;
            v_event := (d->'event'->>'id')::uuid;
            insert into public.events as ev (id, type, name, venue_id, starts_on, ends_on, created_by)
            values (v_event, coalesce((d->'event'->>'type')::public.event_type, 'show'), d->'event'->>'name',
                    coalesce((d->'event'->>'venue_id')::uuid, (d->'venue'->>'id')::uuid),
                    (d->'event'->>'starts_on')::date, (d->'event'->>'ends_on')::date, uid)
            on conflict (id) do update set type = excluded.type, name = excluded.name, venue_id = excluded.venue_id,
              starts_on = excluded.starts_on, ends_on = excluded.ends_on;
            -- replace the lineup (as the Stage 1 client does)
            delete from public.event_artists ea where ea.event_id = v_event
              and ea.artist_id <> all (array(
                select (x.value->>'id')::uuid from jsonb_array_elements(
                  jsonb_build_array(d->'artist') || case when jsonb_typeof(d->'lineup') = 'array' then d->'lineup' else '[]'::jsonb end
                ) as x(value) where jsonb_typeof(x.value) = 'object'));
            insert into public.event_artists as ea (event_id, artist_id, billing_order)
            select v_event, (x.value->>'id')::uuid, (x.n - 1)::smallint
            from jsonb_array_elements(
              jsonb_build_array(d->'artist') || case when jsonb_typeof(d->'lineup') = 'array' then d->'lineup' else '[]'::jsonb end
            ) with ordinality as x(value, n)
            where jsonb_typeof(x.value) = 'object'
            on conflict (event_id, artist_id) do update set billing_order = excluded.billing_order;
            select ev.row_version into v_ver from public.events ev where ev.id = v_event and ev.created_by = uid;
            res := jsonb_build_object('status', 'ok', 'row_id', v_event, 'row_version', v_ver);

          when 'manual_event.delete' then
            delete from public.events ev where ev.id = (d->>'event_id')::uuid and ev.created_by = uid;
            get diagnostics v_n = row_count;
            res := jsonb_build_object('status', 'ok', 'deleted', v_n > 0);

          -- ---- follows, settings, profile ------------------------------------------
          when 'follow.upsert' then
            insert into public.artist_follows as af (user_id, artist_id, source, alerts)
            values (uid, (d->>'artist_id')::uuid, coalesce((d->>'source')::public.follow_source, 'manual'),
                    coalesce((d->>'alerts')::boolean, true))
            on conflict (user_id, artist_id) do update set
              source = case when d ? 'source' then excluded.source else af.source end,
              alerts = case when d ? 'alerts' then excluded.alerts else af.alerts end
            returning af.row_version into v_ver;
            res := jsonb_build_object('status', 'ok', 'row_version', v_ver);

          when 'follow.delete' then
            delete from public.artist_follows af where af.user_id = uid and af.artist_id = (d->>'artist_id')::uuid;
            get diagnostics v_n = row_count;
            res := jsonb_build_object('status', 'ok', 'deleted', v_n > 0);

          when 'settings.patch' then
            f := coalesce(d->'fields', '{}'::jsonb);
            if jsonb_typeof(f) <> 'object' or exists (select 1 from jsonb_object_keys(f) k where k not in (
                 'aggregate_opt_in', 'home_city', 'home_lat', 'home_lng', 'notify_tour_alerts',
                 'notify_recap_prompt', 'notify_on_this_day', 'notify_set_times')) then
              res := jsonb_build_object('status', 'rejected', 'code', 'invalid_field');
            else
              insert into public.user_settings (user_id) values (uid) on conflict (user_id) do nothing;
              update public.user_settings s set
                aggregate_opt_in    = case when f ? 'aggregate_opt_in'    then (f->>'aggregate_opt_in')::boolean    else s.aggregate_opt_in end,
                home_city           = case when f ? 'home_city'           then f->>'home_city'                      else s.home_city end,
                home_lat            = case when f ? 'home_lat'            then (f->>'home_lat')::numeric            else s.home_lat end,
                home_lng            = case when f ? 'home_lng'            then (f->>'home_lng')::numeric            else s.home_lng end,
                notify_tour_alerts  = case when f ? 'notify_tour_alerts'  then (f->>'notify_tour_alerts')::boolean  else s.notify_tour_alerts end,
                notify_recap_prompt = case when f ? 'notify_recap_prompt' then (f->>'notify_recap_prompt')::boolean else s.notify_recap_prompt end,
                notify_on_this_day  = case when f ? 'notify_on_this_day'  then (f->>'notify_on_this_day')::boolean  else s.notify_on_this_day end,
                notify_set_times    = case when f ? 'notify_set_times'    then (f->>'notify_set_times')::boolean    else s.notify_set_times end
              where s.user_id = uid
              returning s.row_version into v_ver;
              res := jsonb_build_object('status', 'ok', 'row_version', v_ver);
            end if;

          when 'profile.patch' then
            f := coalesce(d->'fields', '{}'::jsonb);
            if jsonb_typeof(f) <> 'object' or exists (select 1 from jsonb_object_keys(f) k where k <> 'display_name') then
              res := jsonb_build_object('status', 'rejected', 'code', 'invalid_field');
            else
              update public.profiles p set
                display_name = case when f ? 'display_name' then f->>'display_name' else p.display_name end
              where p.id = uid
              returning p.row_version into v_ver;
              res := case when v_ver is null then jsonb_build_object('status', 'conflict', 'code', 'gone')
                          else jsonb_build_object('status', 'ok', 'row_version', v_ver) end;
            end if;

          -- ---- push tokens (only while tour alerts are on; enforced by register_push_token) ----
          when 'push_token.upsert' then
            perform public.register_push_token(d->>'token', coalesce((d->>'environment')::public.push_environment, 'production'));
            res := jsonb_build_object('status', 'ok');

          when 'push_token.delete' then
            delete from public.push_tokens t where t.user_id = uid and t.token = lower(d->>'token');
            get diagnostics v_n = row_count;
            res := jsonb_build_object('status', 'ok', 'deleted', v_n > 0);

          -- ---- photo references (opaque PHCloudIdentifier only) ---------------------
          when 'entry_photo.upsert' then
            insert into public.entry_photos as p (id, user_id, entry_id, cloud_identifier, position)
            values (coalesce((d->>'id')::uuid, gen_random_uuid()), uid, (d->>'entry_id')::uuid, d->>'cloud_identifier',
                    coalesce((d->>'position')::smallint, 0))
            on conflict (entry_id, cloud_identifier) do update set position = excluded.position
            returning p.id, p.row_version into v_row, v_ver;
            res := jsonb_build_object('status', 'ok', 'row_id', v_row, 'row_version', v_ver);

          when 'entry_photo.delete' then
            delete from public.entry_photos p where p.id = (d->>'id')::uuid and p.user_id = uid;
            get diagnostics v_n = row_count;
            res := jsonb_build_object('status', 'ok', 'deleted', v_n > 0);

          -- ---- first-party analytics and diagnostics --------------------------------
          when 'analytics.track' then
            insert into public.analytics_events (user_id, name, properties, occurred_at)
            values (uid, d->>'name', coalesce(d->'properties', '{}'::jsonb), (d->>'occurred_at')::timestamptz);
            res := jsonb_build_object('status', 'ok');

          when 'diagnostic.report' then
            -- No user id is stored, and the time is coarsened to the day so it cannot be joined
            -- back to the caller's other writes in this transaction.
            insert into public.client_diagnostics (app_version, os_version, device_class, kind, signature, payload, created_at)
            values (d->>'app_version', d->>'os_version', d->>'device_class', d->>'kind', d->>'signature',
                    coalesce(d->'payload', '{}'::jsonb), date_trunc('day', now()));
            res := jsonb_build_object('status', 'ok');

          else
            if v_op is distinct from 'entry.patch' then
              res := jsonb_build_object('status', 'rejected', 'code', 'unknown_op');
            end if;
          end case;

          -- entry.patch (also reached from an entry.insert whose id already exists)
          if v_op = 'entry.patch' and res is null then
            f := coalesce(d->'fields', '{}'::jsonb);
            if jsonb_typeof(f) <> 'object' or exists (select 1 from jsonb_object_keys(f) k where k not in (
                 'event_id', 'status', 'rating', 'caption', 'sets_seen', 'sets_planned', 'is_private', 'added_via')) then
              res := jsonb_build_object('status', 'rejected', 'code', 'invalid_field');
            else
              update public.entries e set
                event_id     = case when f ? 'event_id'     then (f->>'event_id')::uuid                    else e.event_id end,
                status       = case when f ? 'status'       then (f->>'status')::public.entry_status       else e.status end,
                rating       = case when f ? 'rating'       then (f->>'rating')::smallint                  else e.rating end,
                caption      = case when f ? 'caption'      then f->>'caption'                             else e.caption end,
                sets_seen    = case when f ? 'sets_seen'    then public.jsonb_uuid_array(f->'sets_seen')    else e.sets_seen end,
                sets_planned = case when f ? 'sets_planned' then public.jsonb_uuid_array(f->'sets_planned') else e.sets_planned end,
                is_private   = case when f ? 'is_private'   then (f->>'is_private')::boolean               else e.is_private end,
                added_via    = case when f ? 'added_via'    then (f->>'added_via')::public.entry_origin    else e.added_via end
              where e.id = (d->>'id')::uuid and e.user_id = uid
              returning e.id, e.row_version into v_row, v_ver;
              res := case when v_row is null then jsonb_build_object('status', 'conflict', 'code', 'gone')
                          else jsonb_build_object('status', 'ok', 'row_id', v_row, 'row_version', v_ver) end;
            end if;
          end if;

          res := jsonb_build_object('id', mid, 'op', v_op) || res;
          if v_op is distinct from 'diagnostic.report' then
            update public.sync_mutation_log l set result = res where l.user_id = uid and l.mutation_id = mid;
          end if;
        end if;
      exception when others then
        get stacked diagnostics st = returned_sqlstate;
        -- transient: abort the whole call so the client retries the batch
        if st like '40%' or st like '53%' or st like '57%' or st = '55P03' then
          raise;
        end if;
        res := jsonb_build_object('id', mid, 'op', m->>'op', 'status', 'rejected', 'code', public.sync_error_code(st));
        if (m->>'op') is distinct from 'diagnostic.report' then
          insert into public.sync_mutation_log (user_id, mutation_id, op, result)
          values (uid, mid, left(coalesce(m->>'op', '?'), 40), res)
          on conflict (user_id, mutation_id) do nothing;
        end if;
      end;
    else
      res := jsonb_build_object('id', m->'id', 'op', v_op) || res;
    end if;

    results := results || jsonb_build_array(res);
  end loop;

  return jsonb_build_object('results', results);
end $$;

-- ---------------------------------------------------------------------------
-- pull_changes(since, lim): Sync v2 incremental pull (ARCHITECTURE §5.2).
--
-- Returns everything of the caller's that changed after `since` (a row_version cursor), page by page:
-- {
--   entries, follows, photos, tombstones: [{entity, row_id, row_version}],
--   settings: {...}|null, profile: {...}|null,
--   events (with lineup: [{artist_id, billing_order}]), venues, artists, series, performances:
--       catalog rows (shared, or the caller's private ones) that the caller's entries reference and
--       that changed, plus everything an entry in this page needs to render,
--   next: <cursor for the next call>, more: bool, resync: bool
-- }
-- The page boundary `next` is the lim-th smallest changed row_version; every change with
-- since < row_version <= next is in the page. Rows pulled in only as dependencies may be newer than
-- `next`; upserting them twice is harmless. since = 0 is a full pull (same code path).
-- ---------------------------------------------------------------------------
create or replace function public.pull_changes(since bigint default 0, lim integer default 500)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  uid      uuid := auth.uid();
  v_since  bigint := greatest(coalesce(since, 0), 0);
  v_lim    integer := least(greatest(coalesce(lim, 500), 1), 1000);
  v_floor  bigint;
  v_hi     bigint;
  v_more   boolean;
  v_out    jsonb;
begin
  if uid is null then
    raise exception 'pull_changes: not signed in' using errcode = '42501';
  end if;

  select s.tombstone_floor into v_floor from public.sync_state s;
  if v_since > 0 and v_since < coalesce(v_floor, 0) then
    return jsonb_build_object('resync', true, 'next', 0, 'more', false);
  end if;

  -- 1. find the page boundary over every change stream relevant to this user
  with ref as (
    select distinct en.event_id as id from public.entries en where en.user_id = uid
  ), ref_events as (
    select ev.* from public.events ev join ref on ref.id = ev.id
  ), v as (
    select en.row_version as rv from public.entries en where en.user_id = uid and en.row_version > v_since
    union all select af.row_version from public.artist_follows af where af.user_id = uid and af.row_version > v_since
    union all select ph.row_version from public.entry_photos ph where ph.user_id = uid and ph.row_version > v_since
    union all select us.row_version from public.user_settings us where us.user_id = uid and us.row_version > v_since
    union all select pr.row_version from public.profiles pr where pr.id = uid and pr.row_version > v_since
    union all select tb.row_version from public.sync_tombstones tb where tb.user_id = uid and tb.row_version > v_since
    union all select re.row_version from ref_events re where re.row_version > v_since
    union all select vn.row_version from public.venues vn
              where vn.row_version > v_since and vn.id in (select re.venue_id from ref_events re)
    union all select ar.row_version from public.artists ar
              where ar.row_version > v_since
                and (ar.id in (select ea.artist_id from public.event_artists ea join ref on ref.id = ea.event_id)
                     or ar.id in (select af.artist_id from public.artist_follows af where af.user_id = uid))
    union all select se.row_version from public.event_series se
              where se.row_version > v_since and se.id in (select re.series_id from ref_events re)
    union all select pf.row_version from public.performances pf join ref on ref.id = pf.event_id
              where pf.row_version > v_since
  )
  select (select max(p.rv) from (select v.rv from v order by v.rv limit v_lim) p),
         (select count(*) from v) > v_lim
  into v_hi, v_more;

  if v_hi is null then
    return jsonb_build_object(
      'entries', '[]'::jsonb, 'follows', '[]'::jsonb, 'photos', '[]'::jsonb, 'tombstones', '[]'::jsonb,
      'settings', null, 'profile', null, 'events', '[]'::jsonb, 'venues', '[]'::jsonb, 'artists', '[]'::jsonb,
      'series', '[]'::jsonb, 'performances', '[]'::jsonb, 'next', v_since, 'more', false, 'resync', false);
  end if;

  -- 2. materialise the page
  with ref as (
    select distinct en.event_id as id from public.entries en where en.user_id = uid
  ),
  page_entries as (
    select en.* from public.entries en
    where en.user_id = uid and en.row_version > v_since and en.row_version <= v_hi
  ),
  page_follows as (
    select af.* from public.artist_follows af
    where af.user_id = uid and af.row_version > v_since and af.row_version <= v_hi
  ),
  -- events: changed ones the user references, plus every event an entry in this page points at
  page_events as (
    select ev.* from public.events ev
    where ev.id in (select ref.id from ref) and ev.row_version > v_since and ev.row_version <= v_hi
    union
    select ev.* from public.events ev where ev.id in (select pe.event_id from page_entries pe)
  ),
  page_performances as (
    select pf.* from public.performances pf
    where pf.event_id in (select ref.id from ref) and pf.row_version > v_since and pf.row_version <= v_hi
    union
    select pf.* from public.performances pf where pf.event_id in (select pe.event_id from page_entries pe)
  ),
  page_venues as (
    select vn.* from public.venues vn
    where (vn.row_version > v_since and vn.row_version <= v_hi
           and vn.id in (select ev.venue_id from public.events ev where ev.id in (select ref.id from ref)))
       or vn.id in (select pe.venue_id from page_events pe)
  ),
  page_series as (
    select se.* from public.event_series se
    where (se.row_version > v_since and se.row_version <= v_hi
           and se.id in (select ev.series_id from public.events ev where ev.id in (select ref.id from ref)))
       or se.id in (select pe.series_id from page_events pe)
  ),
  page_artists as (
    select ar.* from public.artists ar
    where (ar.row_version > v_since and ar.row_version <= v_hi
           and (ar.id in (select ea.artist_id from public.event_artists ea join ref on ref.id = ea.event_id)
                or ar.id in (select af.artist_id from public.artist_follows af where af.user_id = uid)))
       or ar.id in (select ea.artist_id from public.event_artists ea where ea.event_id in (select pe.id from page_events pe))
       or ar.id in (select pp.artist_id from page_performances pp)
       or ar.id in (select pf.artist_id from page_follows pf)
  )
  select jsonb_build_object(
    'entries',      coalesce((select jsonb_agg(to_jsonb(x) order by x.row_version) from page_entries x), '[]'::jsonb),
    'follows',      coalesce((select jsonb_agg(to_jsonb(x) order by x.row_version) from page_follows x), '[]'::jsonb),
    'photos',       coalesce((select jsonb_agg(to_jsonb(x) order by x.row_version) from public.entry_photos x
                              where x.user_id = uid and x.row_version > v_since and x.row_version <= v_hi), '[]'::jsonb),
    'tombstones',   coalesce((select jsonb_agg(jsonb_build_object('entity', x.entity, 'row_id', x.row_id, 'row_version', x.row_version)
                                               order by x.row_version)
                              from public.sync_tombstones x
                              where x.user_id = uid and x.row_version > v_since and x.row_version <= v_hi), '[]'::jsonb),
    'settings',     (select to_jsonb(x) from public.user_settings x
                     where x.user_id = uid and x.row_version > v_since and x.row_version <= v_hi),
    'profile',      (select to_jsonb(x) from public.profiles x
                     where x.id = uid and x.row_version > v_since and x.row_version <= v_hi),
    'events',       coalesce((select jsonb_agg(to_jsonb(x) || jsonb_build_object('lineup', coalesce((
                                 select jsonb_agg(jsonb_build_object('artist_id', ea.artist_id, 'billing_order', ea.billing_order)
                                                  order by ea.billing_order, ea.artist_id)
                                 from public.event_artists ea where ea.event_id = x.id), '[]'::jsonb))
                               order by x.row_version) from page_events x), '[]'::jsonb),
    'venues',       coalesce((select jsonb_agg(to_jsonb(x) order by x.row_version) from page_venues x), '[]'::jsonb),
    'artists',      coalesce((select jsonb_agg(to_jsonb(x) - 'tour_checked_at' order by x.row_version) from page_artists x), '[]'::jsonb),
    'series',       coalesce((select jsonb_agg(to_jsonb(x) order by x.row_version) from page_series x), '[]'::jsonb),
    'performances', coalesce((select jsonb_agg(to_jsonb(x) order by x.row_version) from page_performances x), '[]'::jsonb),
    'next', v_hi,
    'more', v_more,
    'resync', false
  ) into v_out;

  return v_out;
end $$;

-- ---------------------------------------------------------------------------
-- edge_preflight(user, route, cache_keys): one round trip before any upstream call (ARCHITECTURE §4.1/§4.4).
--   1. takes one token from the caller's per-route bucket (rate_buckets, unlogged);
--   2. if allowed, reads the given cache keys (unexpired only).
-- Returns {allowed, retry_after (s), cached: {key: payload}, cached_payload: payload of the first key | null}.
-- The Edge Function passes the user id it decoded from the gateway-verified JWT.
-- ---------------------------------------------------------------------------
create or replace function public.edge_route_capacity(p_route text) returns integer
language sql immutable set search_path = '' as $$
  -- tokens per minute; the bucket holds one minute's worth (ARCHITECTURE §4.4)
  select case p_route
    when 'search'           then 120
    when 'resolve'          then 60
    when 'resolve-url'      then 20
    when 'import/setlistfm' then 60
    when 'parse'            then 10
    when 'artist-upcoming'  then 30
  end
$$;

create or replace function public.edge_preflight(p_user uuid, p_route text, p_cache_keys text[] default '{}')
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_cap    integer := public.edge_route_capacity(p_route);
  v_rate   double precision;
  v_tokens real;
  v_now    timestamptz := now();
  v_cur    double precision;
  v_retry  integer := 0;
  v_cached jsonb := '{}'::jsonb;
  v_allowed boolean;
begin
  if p_user is null then raise exception 'edge_preflight: user required' using errcode = '22023'; end if;
  if v_cap is null then raise exception 'edge_preflight: unknown route' using errcode = '22023'; end if;
  if cardinality(coalesce(p_cache_keys, '{}')) > 10 then
    raise exception 'edge_preflight: at most 10 cache keys' using errcode = '22023';
  end if;
  v_rate := v_cap / 60.0;

  insert into public.rate_buckets as b (user_id, route, tokens, refilled_at)
  values (p_user, p_route, v_cap - 1, v_now)
  on conflict (user_id, route) do update
    set tokens = least(v_cap, b.tokens + v_rate * greatest(extract(epoch from v_now - b.refilled_at), 0)) - 1,
        refilled_at = v_now
    where least(v_cap, b.tokens + v_rate * greatest(extract(epoch from v_now - b.refilled_at), 0)) >= 1
  returning b.tokens into v_tokens;
  v_allowed := found;

  if not v_allowed then
    select least(v_cap, b.tokens + v_rate * greatest(extract(epoch from v_now - b.refilled_at), 0)) into v_cur
    from public.rate_buckets b where b.user_id = p_user and b.route = p_route;
    v_retry := greatest(1, ceil((1 - coalesce(v_cur, 0)) / v_rate))::integer;
  elsif cardinality(coalesce(p_cache_keys, '{}')) > 0 then
    select coalesce(jsonb_object_agg(c.cache_key, c.payload), '{}'::jsonb) into v_cached
    from public.events_cache c where c.cache_key = any(p_cache_keys) and c.expires_at > v_now;
  end if;

  return jsonb_build_object(
    'allowed', v_allowed,
    'retry_after', v_retry,
    'cached', v_cached,
    'cached_payload', case when cardinality(coalesce(p_cache_keys, '{}')) > 0 then v_cached -> p_cache_keys[1] end);
end $$;

-- ---------------------------------------------------------------------------
-- take_upstream(source, n): global per-source budget (ARCHITECTURE §4.6), per minute and per UTC day.
-- Returns {allowed, retry_after (s), scope: 'minute'|'day'|null, remaining_day}. When it says no, the
-- Edge Function serves what it has with partial = true, never an error.
-- Limits are conservative published/assumed numbers; [verify] setlist.fm's daily cap on our key.
-- ---------------------------------------------------------------------------
create or replace function public.upstream_limits(p_source public.catalog_source, out per_minute integer, out per_day integer)
language sql immutable set search_path = '' as $$
  select v.m, v.d from (values
    ('ticketmaster'::public.catalog_source, 120, 5000),  -- 5k/day, plan for 2 req/s
    ('setlistfm',                           120, 1440),  -- ~2 req/s; daily cap assumed [verify]
    ('musicbrainz',                          60, 50000)  -- 1 req/s
  ) as v(s, m, d) where v.s = p_source
$$;

create or replace function public.take_upstream(p_source public.catalog_source, p_n integer default 1)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_lim     record;
  v_now     timestamptz := now();
  v_min     timestamptz := date_trunc('minute', now());
  v_day     timestamptz := date_trunc('day', now() at time zone 'UTC') at time zone 'UTC';
  v_m       public.upstream_budget;
  v_d       public.upstream_budget;
  v_m_used  integer;
  v_d_used  integer;
begin
  select * into v_lim from public.upstream_limits(p_source);
  if v_lim.per_minute is null then raise exception 'take_upstream: no budget for source %', p_source using errcode = '22023'; end if;
  if p_n is null or p_n < 1 or p_n > 50 then raise exception 'take_upstream: n must be 1..50' using errcode = '22023'; end if;

  insert into public.upstream_budget (source, window_kind, window_start, used)
  values (p_source, 'minute', v_min, 0), (p_source, 'day', v_day, 0)
  on conflict (source, window_kind) do nothing;
  -- fixed lock order (minute, then day) so concurrent callers cannot deadlock
  select * into v_m from public.upstream_budget b where b.source = p_source and b.window_kind = 'minute' for update;
  select * into v_d from public.upstream_budget b where b.source = p_source and b.window_kind = 'day' for update;

  v_m_used := case when v_m.window_start < v_min then 0 else v_m.used end;
  v_d_used := case when v_d.window_start < v_day then 0 else v_d.used end;

  if v_d_used + p_n > v_lim.per_day then
    return jsonb_build_object('allowed', false, 'scope', 'day', 'remaining_day', greatest(v_lim.per_day - v_d_used, 0),
      'retry_after', greatest(1, ceil(extract(epoch from v_day + interval '1 day' - v_now)))::integer);
  end if;
  if v_m_used + p_n > v_lim.per_minute then
    return jsonb_build_object('allowed', false, 'scope', 'minute', 'remaining_day', greatest(v_lim.per_day - v_d_used, 0),
      'retry_after', greatest(1, ceil(extract(epoch from v_min + interval '1 minute' - v_now)))::integer);
  end if;

  update public.upstream_budget b set window_start = v_min, used = v_m_used + p_n where b.source = p_source and b.window_kind = 'minute';
  update public.upstream_budget b set window_start = v_day, used = v_d_used + p_n where b.source = p_source and b.window_kind = 'day';
  return jsonb_build_object('allowed', true, 'scope', null, 'retry_after', 0, 'remaining_day', v_lim.per_day - v_d_used - p_n);
end $$;

-- ---------------------------------------------------------------------------
-- Catalog read helpers for the `events` Edge Function (service role). SHARED rows only:
-- a private manual event can never surface through search or resolve.
-- A card is the server half of CatalogEventDTO; the Edge Function adds song_count etc.
-- ---------------------------------------------------------------------------
create or replace function public.catalog_card(p_event_id uuid) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'event_id', e.id, 'type', e.type, 'name', e.name, 'starts_on', e.starts_on, 'ends_on', e.ends_on,
    'starts_at', e.starts_at, 'doors_at', e.doors_at, 'status', e.status, 'source', e.source,
    'fetched_at', e.fetched_at, 'external_ids', e.external_ids, 'ticket_url', e.ticket_url, 'image_url', e.image_url,
    'venue', (select jsonb_build_object('id', v.id, 'name', v.name, 'city', v.city, 'region', v.region,
                                        'country', v.country, 'lat', v.lat, 'lng', v.lng, 'timezone', v.timezone,
                                        'external_ids', v.external_ids)
              from public.venues v where v.id = e.venue_id and v.created_by is null),
    'lineup', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name, 'billing_order', ea.billing_order,
                                                            'external_ids', a.external_ids) order by ea.billing_order, a.name)
                        from public.event_artists ea join public.artists a on a.id = ea.artist_id and a.created_by is null
                        where ea.event_id = e.id), '[]'::jsonb))
  from public.events e where e.id = p_event_id and e.created_by is null
$$;

create or replace function public.catalog_cards(p_ids uuid[]) returns jsonb
language sql stable set search_path = '' as $$
  select coalesce(jsonb_agg(c.card order by c.n), '[]'::jsonb)
  from (select public.catalog_card(i.id) as card, i.n from unnest(p_ids) with ordinality as i(id, n)) c
  where c.card is not null
$$;

-- Shared events by a source's external id (ticketmaster / setlistfm), as cards.
create or replace function public.catalog_by_external(p_source text, p_ids text[]) returns jsonb
language sql stable set search_path = '' as $$
  select coalesce(jsonb_agg(public.catalog_card(e.id)), '[]'::jsonb)
  from public.events e
  where p_source in ('ticketmaster', 'setlistfm')
    and e.created_by is null and e.external_ids ? p_source and e.external_ids ->> p_source = any(p_ids)
$$;

-- pg_trgm lives in `extensions` (Stage 2). Supabase already grants usage on it to service_role;
-- stating it keeps bare Postgres (the RLS proof) identical.
grant usage on schema extensions to service_role;

-- Resolve candidates: shared events within ±p_window days of p_day whose headliner/lineup or venue
-- is trigram-similar to the given names (pg_trgm indexes on lower(name)). Final scoring is done by the
-- Edge Function with the same normaliser the app uses.
create or replace function public.catalog_candidates(p_day date, p_artist text, p_venue text, p_city text default null,
                                                     p_window integer default 1, p_limit integer default 10)
returns jsonb language sql stable set search_path = '' as $$
  select coalesce(jsonb_agg(public.catalog_card(c.id)), '[]'::jsonb)
  from (
    select e.id
    from public.events e
    left join public.venues v on v.id = e.venue_id
    where e.created_by is null
      and p_day is not null
      and e.starts_on between p_day - least(greatest(p_window, 0), 3) and p_day + least(greatest(p_window, 0), 3)
      and (
        (nullif(p_artist, '') is not null and exists (
           select 1 from public.event_artists ea join public.artists a on a.id = ea.artist_id
           where ea.event_id = e.id and extensions.similarity(lower(a.name), lower(p_artist)) >= 0.3))
        or (nullif(p_venue, '') is not null and v.id is not null
            and extensions.similarity(lower(v.name), lower(p_venue)) >= 0.3
            and (nullif(p_city, '') is null or v.city is null or lower(v.city) = lower(p_city)))
      )
    order by abs(e.starts_on - p_day), e.starts_on
    limit least(greatest(coalesce(p_limit, 10), 1), 25)
  ) c
$$;

-- ---------------------------------------------------------------------------
-- Privileges. Supabase grants EXECUTE on new functions to anon and authenticated by default,
-- so every function is locked down explicitly.
-- ---------------------------------------------------------------------------
revoke all on function public.apply_mutations(jsonb)                      from public, anon;
revoke all on function public.pull_changes(bigint, integer)               from public, anon;
grant execute on function public.apply_mutations(jsonb)                   to authenticated;
grant execute on function public.pull_changes(bigint, integer)            to authenticated;

-- used inside apply_mutations, which runs as the caller
revoke all on function public.jsonb_uuid_array(jsonb)                     from public, anon;
revoke all on function public.sync_error_code(text)                       from public, anon;
grant execute on function public.jsonb_uuid_array(jsonb)                  to authenticated, service_role;
grant execute on function public.sync_error_code(text)                    to authenticated, service_role;

-- Edge Functions only
revoke all on function public.edge_route_capacity(text)                    from public, anon, authenticated;
revoke all on function public.edge_preflight(uuid, text, text[])           from public, anon, authenticated;
revoke all on function public.upstream_limits(public.catalog_source)       from public, anon, authenticated;
revoke all on function public.take_upstream(public.catalog_source, integer) from public, anon, authenticated;
revoke all on function public.catalog_card(uuid)                          from public, anon, authenticated;
revoke all on function public.catalog_cards(uuid[])                       from public, anon, authenticated;
revoke all on function public.catalog_by_external(text, text[])           from public, anon, authenticated;
revoke all on function public.catalog_candidates(date, text, text, text, integer, integer) from public, anon, authenticated;
revoke all on function public.prune_sync_v2()                             from public, anon, authenticated;
grant execute on function public.edge_route_capacity(text)                 to service_role;
grant execute on function public.edge_preflight(uuid, text, text[])        to service_role;
grant execute on function public.upstream_limits(public.catalog_source)    to service_role;
grant execute on function public.take_upstream(public.catalog_source, integer) to service_role;
grant execute on function public.catalog_card(uuid)                       to service_role;
grant execute on function public.catalog_cards(uuid[])                    to service_role;
grant execute on function public.catalog_by_external(text, text[])        to service_role;
grant execute on function public.catalog_candidates(date, text, text, text, integer, integer) to service_role;
grant execute on function public.prune_sync_v2()                          to service_role;
