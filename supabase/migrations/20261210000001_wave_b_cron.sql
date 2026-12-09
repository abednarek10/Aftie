-- Aftie · Wave B schedules (ARCHITECTURE §4.5): pg_cron -> pg_net -> the `jobs` Edge Function.
--
-- Skips itself cleanly where pg_cron or pg_net is not available (the RLS proof's bare-Postgres shim,
-- a local stack without them). Re-running is safe: cron.schedule() with an existing job name updates it.
--
-- Operator setup, once per project (never committed: these are secrets):
--   select vault.create_secret('https://<project-ref>.supabase.co/functions/v1/jobs', 'aftie_jobs_url');
--   select vault.create_secret('<same value as the CRON_SECRET function secret>',      'aftie_cron_secret');
-- Until both exist, jobs_invoke() logs a notice and does nothing, so the schedules are harmless.
--
-- Schedule (UTC):
--   catalog-evict  23 4 * * *    pure SQL: evict_licensed_catalog() + prune_events_cache()
--   housekeeping   53 4 * * *    pure SQL: prune_stage2()
--   tour-refresh   17 * * * *    jobs/tour-refresh (60 artists per run, <= 1,500/day; off unless
--                                TOUR_REFRESH_ENABLED=true) and then an inline push-send
--   push-send      */5 * * * *   jobs/push-send (a no-op until the APNs secrets are set)
-- The two pure-SQL jobs are also callable through jobs/<name> for operators.

-- POSTs to jobs/<name> with the cron secret. Service role / cron owner only.
create or replace function public.jobs_invoke(p_job text) returns bigint
language plpgsql security definer set search_path = '' as $$
declare
  v_url    text;
  v_secret text;
begin
  if p_job not in ('tour-refresh', 'push-send', 'catalog-evict', 'housekeeping') then
    raise exception 'jobs_invoke: unknown job' using errcode = '22023';
  end if;
  if to_regnamespace('vault') is null or to_regnamespace('net') is null then
    raise notice 'jobs_invoke: vault or pg_net is not installed; skipping %', p_job;
    return null;
  end if;
  execute 'select decrypted_secret from vault.decrypted_secrets where name = $1 limit 1' into v_url using 'aftie_jobs_url';
  execute 'select decrypted_secret from vault.decrypted_secrets where name = $1 limit 1' into v_secret using 'aftie_cron_secret';
  if v_url is null or v_secret is null then
    raise notice 'jobs_invoke: vault secrets aftie_jobs_url / aftie_cron_secret are not set; skipping %', p_job;
    return null;
  end if;
  return (select net.http_post(
    url := rtrim(v_url, '/') || '/' || p_job,
    headers := jsonb_build_object('content-type', 'application/json', 'x-aftie-cron', v_secret),
    body := '{}'::jsonb,
    timeout_milliseconds := 120000));
end $$;

revoke all on function public.jobs_invoke(text) from public, anon, authenticated;
grant execute on function public.jobs_invoke(text) to service_role;

do $$
begin
  if not exists (select 1 from pg_available_extensions where name = 'pg_cron')
     or not exists (select 1 from pg_available_extensions where name = 'pg_net') then
    raise notice 'wave_b_cron: pg_cron/pg_net not available here; schedules not installed';
    return;
  end if;
  create extension if not exists pg_net;
  create extension if not exists pg_cron;
  execute $q$select cron.schedule('aftie-catalog-evict', '23 4 * * *',
            'select public.evict_licensed_catalog(); select public.prune_events_cache();')$q$;
  execute $q$select cron.schedule('aftie-housekeeping', '53 4 * * *', 'select public.prune_stage2();')$q$;
  execute $q$select cron.schedule('aftie-tour-refresh', '17 * * * *', $c$select public.jobs_invoke('tour-refresh');$c$)$q$;
  execute $q$select cron.schedule('aftie-push-send', '*/5 * * * *', $c$select public.jobs_invoke('push-send');$c$)$q$;
  raise notice 'wave_b_cron: 4 schedules installed';
exception when insufficient_privilege or feature_not_supported or object_not_in_prerequisite_state then
  -- e.g. pg_cron present but not in shared_preload_libraries, or no right to create the extension
  raise notice 'wave_b_cron: could not install schedules (%); enable pg_cron/pg_net and re-run this migration', sqlerrm;
end $$;
