-- Phase 12 — Cruise bookings made from the Puffin Cruises iPhone app
-- Run this in the TILL project's Supabase SQL editor (project ref sjsmbyxmwdbxrltehctg),
-- or with: supabase db push  (after placing this file in the till's migrations folder).
-- Idempotent: safe to run more than once.

begin;

-- 1. Allow source = 'app' on cruise_bookings (extends the phase 11 check constraint).
do $$ declare c text; begin
  select conname into c from pg_constraint
   where conrelid = 'public.cruise_bookings'::regclass and contype = 'c'
     and pg_get_constraintdef(oid) like '%source%';
  if c is not null then execute 'alter table public.cruise_bookings drop constraint ' || quote_ident(c); end if;
end $$;
alter table public.cruise_bookings add constraint cruise_bookings_source_check
  check (source in ('till','website','app'));

-- 2. Reserve seats for an app booking — same 20-minute hold and £20/£15 pricing as the website.
create or replace function public.reserve_app_cruise_booking(p_business_id uuid,p_sailing_id uuid,p_adults integer,p_children integer,p_under_threes integer,p_customer_name text,p_customer_email text,p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare s public.cruise_sailings; v_used integer; v_id uuid; v_total integer;
begin
 if least(p_adults,p_children,p_under_threes)<0 or p_adults+p_children+p_under_threes<1 or p_adults+p_children+p_under_threes>50 then raise exception 'Invalid passenger count'; end if;
 select * into s from public.cruise_sailings where id=p_sailing_id and business_id=p_business_id for update;
 if not found or s.status<>'open' or s.departure_at<=now() then raise exception 'Sailing unavailable'; end if;
 select coalesce(sum(adults+children+under_threes),0)::integer into v_used from public.cruise_bookings where sailing_id=p_sailing_id and status in ('pending_payment','confirmed') and (expires_at is null or expires_at>now());
 if v_used+p_adults+p_children+p_under_threes>s.capacity then raise exception 'Not enough spaces remain'; end if;
 v_total=p_adults*2000+p_children*1500;
 insert into public.cruise_bookings(business_id,sailing_id,source,status,adults,children,under_threes,total_pence,customer_name,customer_email,idempotency_key,expires_at)
 values(p_business_id,p_sailing_id,'app','pending_payment',p_adults,p_children,p_under_threes,v_total,p_customer_name,p_customer_email,p_idempotency_key,now()+interval '20 minutes') returning id into v_id;
 return jsonb_build_object('booking_id',v_id,'total_pence',v_total);
end $$;

-- 3. Confirm after Stripe payment — no WooCommerce order for app bookings, so the
--    order id column stays empty and the Stripe payment intent goes in payment_reference.
create or replace function public.confirm_app_cruise_booking(p_booking_id uuid,p_payment_reference text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare b public.cruise_bookings;
begin select * into b from public.cruise_bookings where id=p_booking_id for update; if not found then raise exception 'Booking not found'; end if;
 if b.status='confirmed' then return jsonb_build_object('booking_id',b.id,'already_confirmed',true); end if;
 if b.status<>'pending_payment' or b.expires_at<now() then raise exception 'Reservation expired or not payable'; end if;
 update public.cruise_bookings set status='confirmed',payment_reference=p_payment_reference,expires_at=null,updated_at=now() where id=p_booking_id;
 return jsonb_build_object('booking_id',p_booking_id,'confirmed',true); end $$;

revoke all on function public.reserve_app_cruise_booking(uuid,uuid,integer,integer,integer,text,text,text) from public,anon,authenticated;
revoke all on function public.confirm_app_cruise_booking(uuid,text) from public,anon,authenticated;
grant execute on function public.reserve_app_cruise_booking(uuid,uuid,integer,integer,integer,text,text,text) to service_role;
grant execute on function public.confirm_app_cruise_booking(uuid,text) to service_role;

commit;
