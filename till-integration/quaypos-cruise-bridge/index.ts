// QuayPOS Beta 3.4 server-side bridge.
// Deploy with --no-verify-jwt only because the WordPress server authenticates
// using the independent QUAYPOS_WP_SHARED_SECRET header. Never expose that
// secret or the Supabase service-role key in browser JavaScript or page content.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
 "Access-Control-Allow-Origin": "https://puffincruisesamble.co.uk",
 "Access-Control-Allow-Headers": "content-type,x-quaypos-secret,x-quaypos-cron-secret",
 "Access-Control-Allow-Methods": "POST,OPTIONS",
 "Vary": "Origin",
};
const json = (body: unknown, status = 200) =>
 new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, "Content-Type": "application/json" } });
const uuid = (v: unknown): v is string => typeof v === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(v);
const count = (v: unknown): v is number => typeof v === "number" && Number.isInteger(v) && v >= 0 && v <= 50;
let cachedApnsJwt = "";
let cachedApnsJwtTime = 0;

const base64Url = (bytes: Uint8Array): string =>
 btoa(String.fromCharCode(...bytes))
 .replace(/=/g, "")
 .replace(/\+/g, "-")
 .replace(/\//g, "_");

const encodeBase64Url = (value: string): string =>
 base64Url(new TextEncoder().encode(value));

async function getApnsJwt(): Promise<string> {
 const now = Math.floor(Date.now() / 1000);

 if (cachedApnsJwt && now - cachedApnsJwtTime < 2400) {
 return cachedApnsJwt;
 }

 const teamId = Deno.env.get("APNS_TEAM_ID");
 const keyId = Deno.env.get("APNS_KEY_ID");
 const privateKey = Deno.env.get("APNS_AUTH_KEY");

 if (!teamId || !keyId || !privateKey) {
 throw new Error("APNs server configuration is incomplete");
 }

 const pem = privateKey
 .replace(/-----BEGIN PRIVATE KEY-----/g, "")
 .replace(/-----END PRIVATE KEY-----/g, "")
 .replace(/\s/g, "");

 const keyBytes = Uint8Array.from(atob(pem), c => c.charCodeAt(0));

 const key = await crypto.subtle.importKey(
 "pkcs8",
 keyBytes,
 { name: "ECDSA", namedCurve: "P-256" },
 false,
 ["sign"]
 );

 const header = encodeBase64Url(JSON.stringify({
 alg: "ES256",
 kid: keyId
 }));

 const payload = encodeBase64Url(JSON.stringify({
 iss: teamId,
 iat: now
 }));

 const signingInput = `${header}.${payload}`;

 const signature = new Uint8Array(
 await crypto.subtle.sign(
 { name: "ECDSA", hash: "SHA-256" },
 key,
 new TextEncoder().encode(signingInput)
 )
 );

 cachedApnsJwt = `${signingInput}.${base64Url(signature)}`;
 cachedApnsJwtTime = now;

 return cachedApnsJwt;
}

async function sendApnsNotification(
 deviceToken: string,
 environment: string,
 title: string,
 message: string,
 extra?: Record<string, string>
): Promise<{ success: boolean; invalidToken: boolean }> {
 if (environment !== "sandbox" && environment !== "production") {
 return { success: false, invalidToken: false };
 }

 const host = environment === "sandbox"
 ? "https://api.sandbox.push.apple.com"
 : "https://api.push.apple.com";

 const jwt = await getApnsJwt();

 const response = await fetch(
 `${host}/3/device/${encodeURIComponent(deviceToken)}`,
 {
 method: "POST",
 headers: {
 "authorization": `bearer ${jwt}`,
 "apns-topic": "com.andyferriby.quaypos",
 "apns-push-type": "alert",
 "apns-priority": "10",
 "content-type": "application/json"
 },
 body: JSON.stringify({
 aps: {
 alert: { title, body: message },
 sound: "default"
 },
 // Only app booking events pass extra keys; website pushes are unchanged.
 ...(extra ?? {})
 })
 }
 );

 return {
 success: response.status === 200,
 invalidToken: response.status === 410
 };
}
// ---- App booking push text (iPhone app bookings, source = 'app') ----
type AppBookingPayload = {
 booking_id?: string;
 reference_code?: string | null;
 customer_name?: string | null;
 cruise_name?: string | null;
 departure_at?: string | null;
 adults?: number;
 children?: number;
 under_threes?: number;
 status?: string;
};

const londonSailing = (iso: string | null | undefined): string => {
 if (!iso) return "Sailing time unavailable";
 const date = new Date(iso);
 if (isNaN(date.getTime())) return "Sailing time unavailable";
 return new Intl.DateTimeFormat("en-GB", {
 timeZone: "Europe/London",
 weekday: "short",
 day: "numeric",
 month: "short",
 year: "numeric",
 hour: "2-digit",
 minute: "2-digit",
 hour12: false
 }).format(date);
};

const plural = (n: number, one: string, many: string) => `${n} ${n === 1 ? one : many}`;

function appBookingMessage(
 eventType: string,
 p: AppBookingPayload
): { title: string; body: string } {
 const lines: string[] = [];
 const who = p.customer_name?.trim() || "Customer name not given";
 lines.push(p.reference_code ? `${who} · Ref ${p.reference_code}` : who);
 lines.push(`${p.cruise_name?.trim() || "Cruise"} · ${londonSailing(p.departure_at)}`);
 lines.push([
 plural(p.adults ?? 0, "adult", "adults"),
 plural(p.children ?? 0, "child", "children"),
 plural(p.under_threes ?? 0, "under-3", "under-3s")
 ].join(" · "));

 if (eventType === "app_booking_payment_confirmed") {
 // Queued only when an app booking changed from 'pending_payment' to 'confirmed'.
 // This reflects that status change; Stripe payment verification happens upstream
 // in the existing payment flow.
 lines.push("Payment confirmed");
 return { title: "App Booking Payment Confirmed", body: lines.join("\n") };
 }

 // app_booking_received is only queued for bookings inserted as 'pending_payment',
 // so this message never claims payment.
 lines.push("Pending Payment");
 return { title: "New App Booking", body: lines.join("\n") };
}

async function processPushNotifications(
 db: ReturnType<typeof createClient>
) {
 const { data: jobs, error: claimError } = await db.rpc(
 "claim_quaypos_push_notifications"
 );

 if (claimError) throw claimError;

 let completed = 0;
 let retrying = 0;

 for (const job of jobs ?? []) {
 const messages: Record<string, { title: string; body: string }> = {
 website_booking_received: {
 title: "New cruise booking",
 body: "A new website reservation is awaiting payment."
 },
 website_booking_confirmed: {
 title: "Cruise booking confirmed",
 body: "A website reservation payment has been confirmed."
 },
 website_booking_expired: {
 title: "Cruise booking expired",
 body: "A pending website reservation has expired."
 }
 };

 let message: { title: string; body: string } | undefined = messages[job.event_type];
 let extra: Record<string, string> | undefined;

 if (
 job.event_type === "app_booking_received" ||
 job.event_type === "app_booking_payment_confirmed"
 ) {
 let payload = job.payload as AppBookingPayload | null | undefined;
 let bookingID = job.booking_id as string | null | undefined;

 // The claim RPC may not return the new columns; read them from the outbox row.
 if (!payload) {
 const { data: row } = await db
 .from("push_notification_outbox")
 .select("payload,booking_id")
 .eq("id", job.id)
 .maybeSingle();
 payload = (row?.payload ?? null) as AppBookingPayload | null;
 bookingID = bookingID ?? row?.booking_id ?? null;
 }

 message = appBookingMessage(job.event_type, payload ?? {});
 const linkedBooking = bookingID ?? payload?.booking_id;
 extra = {
 quaypos_event: job.event_type,
 ...(linkedBooking ? { booking_id: String(linkedBooking) } : {})
 };
 }

 if (!message) {
 await db.from("push_notification_outbox")
 .update({ locked_at: null, last_error: "Unknown notification event" })
 .eq("id", job.id);
 retrying++;
 continue;
 }

 const { data: devices, error: deviceError } = await db
 .from("device_push_tokens")
 .select("id,device_token,apns_environment")
 .eq("business_id", job.business_id);

 if (deviceError) {
 await db.from("push_notification_outbox")
 .update({ locked_at: null, last_error: "Could not load registered devices" })
 .eq("id", job.id);
 retrying++;
 continue;
 }

 if (!devices?.length) {
 await db.from("push_notification_outbox")
 .update({ locked_at: null, last_error: "No registered devices" })
 .eq("id", job.id);
 retrying++;
 continue;
 }

 const delivered = new Set<string>(
 Array.isArray(job.delivered_device_ids)
 ? job.delivered_device_ids
 : []
 );

 let failed = false;

 for (const device of devices) {
 if (delivered.has(device.id)) continue;

 try {
 const result = await sendApnsNotification(
 device.device_token,
 device.apns_environment,
 message.title,
 message.body,
 extra
 );

 if (result.success) {
 delivered.add(device.id);

 const { error: saveError } = await db
 .from("push_notification_outbox")
 .update({ delivered_device_ids: Array.from(delivered) })
 .eq("id", job.id);

 if (saveError) {
 failed = true;
 break;
 }
 } else if (result.invalidToken) {
 await db.from("device_push_tokens")
 .delete()
 .eq("id", device.id);
 } else {
 failed = true;
 }
 } catch {
 failed = true;
 }
 }

 const update = failed
 ? {
 locked_at: null,
 last_error: "One or more APNs deliveries need retrying"
 }
 : {
 sent_at: new Date().toISOString(),
 locked_at: null,
 last_error: null
 };

 const { error: updateError } = await db
 .from("push_notification_outbox")
 .update(update)
 .eq("id", job.id);

 if (updateError) {
 retrying++;
 } else if (failed) {
 retrying++;
 } else {
 completed++;
 }
 }

 return { completed, retrying };
}
Deno.serve(async (req) => {
 if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
 if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
 try {
 const raw = await req.text();
 if (raw.length > 16_384) return json({ error: "Request too large" }, 413);

 const body = JSON.parse(raw);
 if (!body || typeof body !== "object" || typeof body.action !== "string") {
 return json({ error: "Invalid request" }, 400);
 }

 if (body.action === "process_push_notifications") {
 const expectedCron = Deno.env.get("QUAYPOS_CRON_SECRET");
 const suppliedCron = req.headers.get("x-quaypos-cron-secret") ?? "";

 if (!expectedCron || suppliedCron.length !== expectedCron.length || suppliedCron !== expectedCron) {
 return json({ error: "Unauthorized" }, 401);
 }
 } else {
 const expected = Deno.env.get("QUAYPOS_WP_SHARED_SECRET");
 const supplied = req.headers.get("x-quaypos-secret") ?? "";

 if (!expected || supplied.length !== expected.length || supplied !== expected) {
 return json({ error: "Unauthorized" }, 401);
 }

 if (!uuid(body.business_id)) return json({ error: "Invalid request" }, 400);
 }

 const url = Deno.env.get("SUPABASE_URL");
 const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
 if (!url || !serviceKey) throw new Error("Server integration is not configured");
 const db = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
 
 if (body.action === "process_push_notifications") {
 const result = await processPushNotifications(db);
 return json({ success: true, ...result });
 }
const business = body.business_id as string;

 if (body.action === "get_published_timetable") {
 const weekStart = body.week_start;

 if (
 typeof weekStart !== "string" ||
 !/^\d{4}-\d{2}-\d{2}$/.test(weekStart)
 ) {
 return json({ error: "Invalid timetable week" }, 400);
 }

 const startDate = new Date(`${weekStart}T00:00:00Z`);

 if (
 isNaN(startDate.getTime()) ||
 startDate.toISOString().slice(0, 10) !== weekStart ||
 startDate.getUTCDay() !== 1
 ) {
 return json({ error: "Invalid timetable week" }, 400);
 }

 const endDate = new Date(startDate);
 endDate.setUTCDate(endDate.getUTCDate() + 7);

 const queryStart = new Date(startDate);
 queryStart.setUTCDate(queryStart.getUTCDate() - 1);

 const queryEnd = new Date(endDate);
 queryEnd.setUTCDate(queryEnd.getUTCDate() + 1);

 const { data: week, error: weekError } = await db
 .from("cruise_timetable_weeks")
 .select("id,business_id,week_start,published,no_sailing_days,published_at")
 .eq("business_id", business)
 .eq("week_start", weekStart)
 .eq("published", true)
 .maybeSingle();

 if (weekError) throw weekError;

 if (!week) {
 return json({ week: null, sailings: [] });
 }

 const { data, error: sailingError } = await db
 .from("cruise_sailings")
 .select("id,cruise_name,departure_at,capacity,status,notes")
 .eq("business_id", business)
 .gte("departure_at", queryStart.toISOString())
 .lt("departure_at", queryEnd.toISOString())
 .order("departure_at")
 .limit(500);

 if (sailingError) throw sailingError;

 const londonDate = (value: string) => {
 const parts = new Intl.DateTimeFormat("en-GB", {
 timeZone: "Europe/London",
 year: "numeric",
 month: "2-digit",
 day: "2-digit"
 }).formatToParts(new Date(value));

 const get = (type: string) =>
 parts.find(part => part.type === type)?.value ?? "";

 return `${get("year")}-${get("month")}-${get("day")}`;
 };

 const weekEnd = endDate.toISOString().slice(0, 10);

 const sailings = (data ?? []).filter(sailing => {
 const date = londonDate(sailing.departure_at);
 return date >= weekStart && date < weekEnd;
 });

 return json({ week, sailings });
 }

 if (body.action === "list_sailings") {
 const { data, error } = await db.from("cruise_sailings")
 .select("id,cruise_name,departure_at,capacity,status,notes")
 .eq("business_id", business).eq("status", "open")
 .gt("departure_at", new Date().toISOString()).order("departure_at").limit(200);
 if (error) throw error;
 const sailings = [];
 for (const sailing of data ?? []) {
 const { data: bookings, error: bookingError } = await db.from("cruise_bookings")
 .select("adults,children,under_threes,status,expires_at").eq("sailing_id", sailing.id)
 .in("status", ["pending_payment", "confirmed"]);
 if (bookingError) throw bookingError;
 const now = Date.now();
 const used = (bookings ?? []).reduce((n, b) => {
 const active = b.status === "confirmed" || (b.status === "pending_payment" && (!b.expires_at || Date.parse(b.expires_at) > now));
 return n + (active ? b.adults + b.children + b.under_threes : 0);
 }, 0);
 const remaining = Math.max(0, sailing.capacity - used);
 if (remaining > 0) sailings.push({ ...sailing, remaining });
 }
 return json({ sailings });
 }

 if (body.action === "reserve_website_booking") {
 if (!uuid(body.sailing_id) || !count(body.adults) || !count(body.children) || !count(body.under_threes)) return json({ error: "Invalid passenger details" }, 400);
 if (body.adults + body.children + body.under_threes < 1 || body.adults + body.children + body.under_threes > 50) return json({ error: "Choose between 1 and 50 passengers" }, 400);
 if (typeof body.customer_name !== "string" || body.customer_name.trim().length < 2 || body.customer_name.length > 120) return json({ error: "Enter your name" }, 400);
 if (typeof body.customer_email !== "string" || body.customer_email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(body.customer_email)) return json({ error: "Enter a valid email address" }, 400);
 if (typeof body.idempotency_key !== "string" || body.idempotency_key.length < 16 || body.idempotency_key.length > 100) return json({ error: "Invalid booking request" }, 400);
 const { data, error } = await db.rpc("reserve_website_cruise_booking", {
 p_business_id: business, p_sailing_id: body.sailing_id,
 p_adults: body.adults, p_children: body.children, p_under_threes: body.under_threes,
 p_customer_name: body.customer_name.trim(), p_customer_email: body.customer_email.trim().toLowerCase(),
 p_idempotency_key: body.idempotency_key,
 });
 if (error) throw error;
 const { data: sailing, error: sailingError } = await db.from("cruise_sailings")
 .select("cruise_name,departure_at").eq("id", body.sailing_id).eq("business_id", business).single();
 if (sailingError) throw sailingError;
 return json({ ...data, sailing_name: sailing.cruise_name, departure_at: sailing.departure_at });
 }

 if (body.action === "attach_website_order") {
 if (!uuid(body.booking_id) || !Number.isSafeInteger(body.woo_order_id) || body.woo_order_id < 1) return json({ error: "Invalid order attachment" }, 400);
 const { data, error } = await db.rpc("attach_website_cruise_order", {
 p_booking_id: body.booking_id, p_woo_order_id: body.woo_order_id,
 });
 if (error) throw error;
 return json(data);
 }

 if (body.action === "confirm_website_booking") {
 if (!uuid(body.booking_id) || !Number.isSafeInteger(body.woo_order_id) || body.woo_order_id < 1) return json({ error: "Invalid order confirmation" }, 400);
 const { data, error } = await db.rpc("confirm_website_cruise_booking", {
 p_booking_id: body.booking_id, p_woo_order_id: body.woo_order_id,
 p_payment_reference: String(body.payment_reference ?? "").slice(0, 120),
 });
 if (error) throw error;
 return json(data);
 }

 if (body.action === "release_reservation") {
 if (!uuid(body.booking_id)) return json({ error: "Invalid booking reference" }, 400);
 const { data, error } = await db.rpc("release_website_cruise_booking", { p_booking_id: body.booking_id });
 if (error) throw error;
 return json(data);
 }

 if (body.action === "expire_pending") {
 const { data, error } = await db.rpc("expire_pending_cruise_bookings");
 if (error) throw error;
 return json({ expired: data });
 }

 if (body.action === "reserve_app_booking") {
 // Bookings made from the Puffin Cruises iPhone app: identical hold and
 // pricing as the website, but source = 'app' and no WooCommerce order.
 if (!uuid(body.sailing_id) || !count(body.adults) || !count(body.children) || !count(body.under_threes)) return json({ error: "Invalid passenger details" }, 400);
 if (body.adults + body.children + body.under_threes < 1 || body.adults + body.children + body.under_threes > 50) return json({ error: "Choose between 1 and 50 passengers" }, 400);
 if (typeof body.customer_name !== "string" || body.customer_name.trim().length < 2 || body.customer_name.length > 120) return json({ error: "Enter your name" }, 400);
 if (typeof body.customer_email !== "string" || body.customer_email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(body.customer_email)) return json({ error: "Enter a valid email address" }, 400);
 if (typeof body.idempotency_key !== "string" || body.idempotency_key.length < 16 || body.idempotency_key.length > 100) return json({ error: "Invalid booking request" }, 400);
 const { data, error } = await db.rpc("reserve_app_cruise_booking", {
 p_business_id: business, p_sailing_id: body.sailing_id,
 p_adults: body.adults, p_children: body.children, p_under_threes: body.under_threes,
 p_customer_name: body.customer_name.trim(), p_customer_email: body.customer_email.trim().toLowerCase(),
 p_idempotency_key: body.idempotency_key,
 });
 if (error) throw error;
 const { data: sailing, error: sailingError } = await db.from("cruise_sailings")
 .select("cruise_name,departure_at").eq("id", body.sailing_id).eq("business_id", business).single();
 if (sailingError) throw sailingError;
 return json({ ...data, sailing_name: sailing.cruise_name, departure_at: sailing.departure_at });
 }

 if (body.action === "confirm_app_booking") {
 if (!uuid(body.booking_id) || typeof body.payment_reference !== "string" || body.payment_reference.length > 120) return json({ error: "Invalid booking confirmation" }, 400);
 const { data, error } = await db.rpc("confirm_app_cruise_booking", {
 p_booking_id: body.booking_id, p_payment_reference: body.payment_reference,
 });
 if (error) throw error;
 return json(data);
 }

 return json({ error: "Unknown action" }, 400);
 } catch (error) {
 const message = error instanceof Error ? error.message : "Cruise service error";
 return json({ error: message }, 400);
 }
});
