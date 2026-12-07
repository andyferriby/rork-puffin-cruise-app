-- App bookings made through the QuayPOS till: keep the till's own booking id
-- (returned by reserve_app_booking) separately from the app's booking id, plus
-- when the till's 20-minute seat hold ends. Additive and nullable: existing
-- rows and the website/legacy booking path are unaffected.
alter table public.bookings add column if not exists till_booking_id text;
alter table public.bookings add column if not exists till_hold_expires_at timestamptz;
