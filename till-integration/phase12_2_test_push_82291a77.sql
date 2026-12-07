-- Notification-only test for the confirmed app booking 82291a77-ae96-4d2b-9eb2-84b4a77de056.
-- Run in the Till Supabase SQL editor (project sjsmbyxmwdbxrltehctg), one step at a time.
-- Inserts ONE outbox row. It does not touch cruise_bookings, cruise_sailings,
-- Stripe, emails or any existing outbox row. The cruise_bookings trigger does not
-- fire, because only the outbox table is written to.

-- STEP 1 (read-only): pre-checks -------------------------------------------
-- a) The booking: expect source = app, status = confirmed
select b.id, b.business_id, b.source, b.status, s.cruise_name, s.departure_at
from public.cruise_bookings b
join public.cruise_sailings s on s.id = b.sailing_id
where b.id = '82291a77-ae96-4d2b-9eb2-84b4a77de056';

-- b) No outbox row for it yet (expect 0 rows)
select id, event_type, created_at, sent_at from public.push_notification_outbox
where booking_id = '82291a77-ae96-4d2b-9eb2-84b4a77de056';

-- c) Registered Till devices for that business (expect at least 1)
select t.apns_environment, count(*)
from public.device_push_tokens t
where t.business_id = (select business_id from public.cruise_bookings
                       where id = '82291a77-ae96-4d2b-9eb2-84b4a77de056')
group by 1;


-- STEP 2: insert the single notification ---------------------------------------
-- Business ID, names and times come from the booking and sailing rows, so nothing is typed by hand.
-- The payload uses the fields the bridge's push sender reads (AppBookingPayload).
-- If the row already exists, nothing happens: ON CONFLICT uses the (booking_id, event_type) index.
insert into public.push_notification_outbox (business_id, event_type, booking_id, payload)
select
  b.business_id,
  'app_booking_payment_confirmed',
  b.id,
  jsonb_build_object(
    'booking_id',     b.id,
    'reference_code', to_jsonb(b)->>'reference_code',
    'customer_name',  b.customer_name,
    'cruise_name',    s.cruise_name,
    'departure_at',   s.departure_at,
    'adults',         b.adults,
    'children',       b.children,
    'under_threes',   b.under_threes,
    'status',         b.status
  )
from public.cruise_bookings b
join public.cruise_sailings s on s.id = b.sailing_id
where b.id = '82291a77-ae96-4d2b-9eb2-84b4a77de056'
  and b.source = 'app'
  and b.status = 'confirmed'
on conflict (booking_id, event_type) do nothing
returning id, business_id, event_type, created_at;


-- STEP 3 (read-only): check delivery after the sender's next run (about a minute) -----
select id, event_type, created_at, locked_at, sent_at, last_error, delivered_device_ids
from public.push_notification_outbox
where booking_id = '82291a77-ae96-4d2b-9eb2-84b4a77de056';
