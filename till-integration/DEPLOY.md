# Deploy the app-booking changes to the till's Supabase

These two steps are done in **your QuayPOS Supabase project** (`sjsmbyxmwdbxrltehctg`), because
Rork has no login to it. Both are safe to re-run.

## 1. Run the SQL

Open the Supabase dashboard for the QuayPOS project → **SQL Editor** → paste the whole of
`phase12_app_bookings.sql` and run it. This:

- allows `source = 'app'` on `cruise_bookings` (till bookings stay 'till', website stays 'website'),
- adds `reserve_app_cruise_booking` (same 20-minute hold, £20 adult / £15 child, capacity-checked),
- adds `confirm_app_cruise_booking` (marks the booking confirmed once Stripe is paid).

## 2. Redeploy the bridge function

The updated `quaypos-cruise-bridge/index.ts` in this folder is your existing bridge with two new
actions added — `reserve_app_booking` and `confirm_app_booking`. Nothing else changed.

From the till's `Backend-Blueprint/supabase` folder (where `config.toml` lives):

```bash
supabase functions deploy quaypos-cruise-bridge --project-ref sjsmbyxmwdbxrltehctg
```

(If you prefer, copy the updated `index.ts` over the deployed one and deploy from your usual
setup — the WordPress plugin needs no changes.)

## 3. Tell Rork the bridge details

Send Rork the three values it needs (it will store them as project secrets):

1. **Bridge URL** — the full edge-function URL, e.g.
   `https://sjsmbyxmwdbxrltehctg.supabase.co/functions/v1/quaypos-cruise-bridge`
   (the same URL the WordPress plugin uses).
2. **Business ID** — the business UUID the till uses.
3. **Shared secret** — the value of `QUAYPOS_WP_SHARED_SECRET` from the bridge/WordPress settings.

## What happens afterwards

A booking made in the app reserves seats in the till for 20 minutes, takes payment with the
existing Stripe checkout, and then marks the till booking **confirmed** (both the Stripe webhook
and the payment success page confirm it, so a missed webhook is retried). The booking appears in
the till's bookings list with source **app**, next to website and till bookings.

Notes:

- The Stripe payment intent is stored in the till booking's `payment_reference`; `woo_order_id`
  stays empty for app bookings.
- Refunding in Stripe marks the app's own record refunded but does not cancel the till booking —
  cancel it from the till like a website refund.
- The till's own push notifications fire for website bookings; app bookings appear in the list
  without a push (no trigger exists for the app source yet).
