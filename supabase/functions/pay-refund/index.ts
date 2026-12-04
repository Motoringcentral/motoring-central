// Refund what is left on a card payment, back to the card (30 Nov 2026). Used by Admin > Money > Card payments.
// Owners only. Uses the same STRIPE_SECRET_KEY secret as the "pay" function; nothing new to set.
//
// Only money that was never used is refunded (a booking failed after the card was charged, for example).
// Steps, so our records always agree with Stripe:
//   1. the database marks what is left as refunded, so it cannot be spent meanwhile (pay_srv_refund_hold);
//   2. Stripe is asked to refund that amount;
//   3. if Stripe says no, the balance is put back (pay_srv_refund_undo).
// If Stripe cannot be reached at all, the balance stays held and the answer says to check Stripe, because the
// refund may or may not have gone through. Pressing the button again is safe: Stripe is sent the same key, so the
// customer is never refunded twice. (The key also carries the hour, so a refund Stripe refused can be tried again later;
// the database hold is what stops a second refund.)
//
// Two kinds of refund:
//   { ref: "PAY-..." }      what is left on a payment that was never used (Card payments page);
//   { booking: "<id>" }     the refund owed on a cancelled booking (Refunds due page): sends the amount owed back
//                           to the card and marks the booking refunded (pay_srv_refund_booking_hold / _undo).
//   { auto: "wash" }        the database's own call (x-cron-key, checked by notify_cron_ok), no member of staff:
//                           every wash pass refund that is due (a pass the driver cancelled, one not used in time, or
//                           one staff refunded) goes back to the card (pay_srv_refund_wash_hold / pay_srv_refund_booking_undo).
//                           Terms section 6 promises these refunds without anyone pressing a button.
//   { job: "<id>" }         the fee of a job advert that has been taken down (Job adverts page): an owner's choice,
//                           once per advert (pay_srv_refund_job_hold / _undo, then _done emails the partner).
import { createClient } from "npm:@supabase/supabase-js@2";

const ORIGINS = ["https://preview.motoringcentral.co.uk", "https://motoringcentral.co.uk", "https://www.motoringcentral.co.uk"];
const SK = Deno.env.get("STRIPE_SECRET_KEY") || "";
const URL_ = Deno.env.get("SUPABASE_URL")!;
const admin = createClient(URL_, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });

function cors(req: Request) {
  const o = req.headers.get("origin") || "";
  return {
    "Access-Control-Allow-Origin": ORIGINS.includes(o) ? o : ORIGINS[0],
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
}
const json = (req: Request, body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors(req), "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
  if (req.method !== "POST") return json(req, { error: "bad_request" }, 405);
  if (!/^sk_(test|live)_/.test(SK)) return json(req, { error: "card_payments_off" });
  let b: any = {};
  try { b = await req.json(); } catch (_) { return json(req, { error: "bad_request" }, 400); }
  if (b.auto === "wash") return json(req, await autoWash(req));
  const booking = String(b.booking || "").trim().toLowerCase();
  const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
  const byBooking = UUID.test(booking);
  const job = String(b.job || "").trim().toLowerCase();
  const byJob = !byBooking && UUID.test(job);
  let ref = String(b.ref || "").trim().toUpperCase().slice(0, 40);
  if (!byBooking && !byJob && !/^PAY-[A-Z0-9]+$/.test(ref)) return json(req, { error: "bad_request" }, 400);

  const auth = req.headers.get("authorization") || "";
  const { data: u } = await admin.auth.getUser(auth.replace(/^Bearer\s+/i, ""));
  if (!u?.user) return json(req, { error: "not_logged_in" }, 401);
  // Staff, with their second sign-in step done if they have one: the database decides, using the person's own login.
  const me = createClient(URL_, Deno.env.get("SUPABASE_ANON_KEY")!, { auth: { persistSession: false }, global: { headers: { Authorization: auth } } });
  const chk = await me.rpc("staff_payments");
  if (chk.error) return json(req, { error: "not_staff" }, 403);
  // the password again in the last 5 minutes, on this device (TMC-UPD-20261204-C): the staff app stays signed in
  const rc = await me.rpc("staff_recheck_ok");
  if (rc.error || rc.data !== true) return json(req, { error: "recheck_needed" }, 403);

  const hold = byBooking
    ? await admin.rpc("pay_srv_refund_booking_hold", { p_booking: booking, p_staff: u.user.id })
    : byJob ? await admin.rpc("pay_srv_refund_job_hold", { p_job: job, p_staff: u.user.id })
    : await admin.rpc("pay_srv_refund_hold", { p_ref: ref, p_staff: u.user.id });
  if (hold.error) {
    const m = String(hold.error.message || "");
    const known = ["not_owner", "payment_not_found", "payment_not_paid", "nothing_left", "booking_not_found", "nothing_due", "no_card_payment", "refund_too_big", "job_not_found", "job_not_removed", "already_refunded"].find((k) => m.includes(k));
    if (!known) console.error("pay-refund hold", m);
    return json(req, { error: known || "server_error" });
  }
  const h = hold.data as any;
  ref = h.ref;
  const undo = () => byBooking
    ? admin.rpc("pay_srv_refund_booking_undo", { p_booking: booking, p_ref: h.ref, p_amount: h.amount })
    : byJob ? admin.rpc("pay_srv_refund_job_undo", { p_job: job, p_ref: h.ref, p_amount: h.amount })
    : admin.rpc("pay_srv_refund_undo", { p_ref: h.ref, p_amount: h.amount });
  const pence = Math.round(Number(h.amount) * 100);
  const body = new URLSearchParams({ payment_intent: h.stripe_pi, amount: String(pence), reason: "requested_by_customer" });
  body.append("metadata[ref]", h.ref); body.append("metadata[by]", u.user.id);
  if (byBooking) body.append("metadata[booking]", booking);
  if (byJob) body.append("metadata[job]", job);

  let r: Response, j: any;
  try {
    r = await fetch("https://api.stripe.com/v1/refunds", {
      method: "POST", body,
      headers: { Authorization: `Bearer ${SK}`, "Content-Type": "application/x-www-form-urlencoded",
        "Idempotency-Key": (byBooking ? `refund-bk-${booking}` : byJob ? `refund-job-${job}` : `refund-${h.id}-${Math.round(Number(h.refunded_total) * 100)}`) + "-" + new Date().toISOString().slice(0, 13) },
    });
    j = await r.json();
  } catch (e) {
    console.error("pay-refund stripe unreachable", ref, String(e));
    return json(req, { error: "check_stripe", ref: h.ref, amount: h.amount });
  }
  if (!r.ok || !j?.id || j.status === "failed" || j.status === "canceled") {
    await undo();
    console.error("pay-refund refused", ref, String(j?.error?.code || j?.error?.type || j?.status || r.status), String(j?.error?.message || ""));
    return json(req, { error: "stripe_refused", why: String(j?.error?.message || "").slice(0, 200) });
  }
  if (byJob) { try { await admin.rpc("pay_srv_refund_job_done", { p_job: job }); } catch (_) { /* the refund has gone; only the email is missed */ } }
  return json(req, { ok: true, ref: h.ref, amount: h.amount, stripe_refund: j.id, test: !h.livemode });
});

// wash pass refunds, sent by the database (see the header). Each one: hold in the database, ask Stripe, undo if refused.
async function autoWash(req: Request) {
  const { data: okKey } = await admin.rpc("notify_cron_ok", { p_key: req.headers.get("x-cron-key") || "" });
  if (okKey !== true) return { error: "not_allowed" };
  const { data: ids, error } = await admin.rpc("pay_srv_wash_refunds_due");
  if (error) { console.error("pay-refund wash list", error.message); return { error: "server_error" }; }
  let sent = 0, failed = 0;
  for (const id of (ids as string[]) || []) {
    const hold = await admin.rpc("pay_srv_refund_wash_hold", { p_booking: id });
    if (hold.error) { console.error("pay-refund wash hold", id, hold.error.message); failed++; continue; }
    const h = hold.data as any;
    const body = new URLSearchParams({ payment_intent: h.stripe_pi, amount: String(Math.round(Number(h.amount) * 100)), reason: "requested_by_customer" });
    body.append("metadata[ref]", h.ref); body.append("metadata[booking]", id); body.append("metadata[by]", "wash-pass-auto");
    try {
      const r = await fetch("https://api.stripe.com/v1/refunds", {
        method: "POST", body,
        headers: { Authorization: `Bearer ${SK}`, "Content-Type": "application/x-www-form-urlencoded", "Idempotency-Key": `refund-wash-${id}` },
      });
      const j = await r.json();
      if (!r.ok || !j?.id || j.status === "failed" || j.status === "canceled") {
        await admin.rpc("pay_srv_refund_booking_undo", { p_booking: id, p_ref: h.ref, p_amount: h.amount });
        console.error("pay-refund wash refused", id, String(j?.error?.code || j?.status || r.status));
        failed++;
      } else sent++;
    } catch (e) {
      // Stripe could not be reached: the refund may or may not have gone. The hold stays, so it is never sent twice;
      // it shows as refunded in our records and staff check it in Stripe if the driver says otherwise.
      console.error("pay-refund wash stripe unreachable", id, String(e));
      failed++;
    }
  }
  return { ok: true, sent, failed };
}
