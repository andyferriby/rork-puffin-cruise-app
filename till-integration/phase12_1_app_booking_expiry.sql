-- QuayPOS Phase 12.1: let the expiry sweep also expire unpaid app bookings.
-- PROPOSED ONLY. Not applied. Run in the till Supabase SQL editor after a backup,
-- and only after checking the deployed function matches the blueprint (see DEPLOY notes).
--
-- Change: the only difference from phase11_1_cruise_booking_hardening.sql is
--   source='website'  ->  source in ('website','app')
-- Same name, signature, return type, security definer, search_path and grants.

begin;

create or replace function public.expire_pending_cruise_bookings()
returns integer language plpgsql security definer set search_path='' as $$
declare v_count integer;
begin
 update public.cruise_bookings set status='expired',updated_at=now()
 where source in ('website','app') and status='pending_payment' and expires_at is not null and expires_at<=now();
 get diagnostics v_count = row_count;
 return v_count;
end $$;

revoke all on function public.expire_pending_cruise_bookings() from public,anon,authenticated;
grant execute on function public.expire_pending_cruise_bookings() to service_role;

commit;
