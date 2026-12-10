-- Close client/server contract gaps found while building the Wave B iOS client.
-- Additive only.

-- A show added by pasting a ticket link is its own origin (it was sent as 'share').
alter type public.entry_origin add value if not exists 'link';

-- Lifecycle analytics the client now emits. Each is a bare name plus a few enum-valued
-- properties; no content, no identifiers beyond the owning user (RLS-protected).
alter table public.analytics_events drop constraint analytics_events_name_check;
alter table public.analytics_events add constraint analytics_events_name_check check (name in (
  'show_added', 'widget_added', 'entry_edited',
  'onboarding_scan_started', 'onboarding_scan_found', 'onboarding_shows_added',
  'permission_photos', 'permission_calendar',
  'entry_removed', 'entry_resurrected', 'link_pasted'
));
