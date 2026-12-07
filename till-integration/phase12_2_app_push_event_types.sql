-- Phase 12.2: allow app booking push events in the Till's notification outbox.
-- Run in the Till Supabase SQL editor (project sjsmbyxmwdbxrltehctg).
--
-- Why: push_notification_outbox_event_type_check allowed only the three website
-- events, so quaypos_enqueue_app_booking_push() hit a check violation, caught it
-- and raised a WARNING. Bookings were confirmed, but no app push was ever queued.
--
-- What this does: replaces that one CHECK constraint with the same three website
-- values plus the two app values. Nothing else changes: no trigger, function,
-- booking, payment or existing outbox row.

begin;

-- Safety: stop if the outbox holds any event type outside the new allowed list
-- (it should not, since the old constraint was stricter).
do $$
begin
  if exists (
    select 1 from public.push_notification_outbox
    where event_type not in (
      'website_booking_received','website_booking_confirmed','website_booking_expired',
      'app_booking_received','app_booking_payment_confirmed')
  ) then
    raise exception 'Unexpected event_type in push_notification_outbox; migration stopped, nothing changed';
  end if;
end $$;

alter table public.push_notification_outbox
  drop constraint push_notification_outbox_event_type_check;

alter table public.push_notification_outbox
  add constraint push_notification_outbox_event_type_check
  check (event_type in (
    'website_booking_received',
    'website_booking_confirmed',
    'website_booking_expired',
    'app_booking_received',
    'app_booking_payment_confirmed'
  ));

commit;

-- Verify (read-only):
-- select pg_get_constraintdef(oid) from pg_constraint
-- where conname = 'push_notification_outbox_event_type_check';


-- ROLLBACK (only if needed) -------------------------------------------------
-- Restores the website-only rule. NOT VALID keeps any app rows already queued
-- (nothing is deleted) while blocking new app rows again, so app pushes stop and
-- the trigger goes back to logging a WARNING. Website pushes are unaffected.
--
-- begin;
-- alter table public.push_notification_outbox
--   drop constraint push_notification_outbox_event_type_check;
-- alter table public.push_notification_outbox
--   add constraint push_notification_outbox_event_type_check
--   check (event_type in (
--     'website_booking_received',
--     'website_booking_confirmed',
--     'website_booking_expired'
--   )) not valid;
-- commit;
