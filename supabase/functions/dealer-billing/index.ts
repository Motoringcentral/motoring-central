// Dealer monthly plans: the saved card and the automatic monthly charge (30 Nov 2026).
// Uses the same secrets as "pay": STRIPE_SECRET_KEY and STRIPE_PUBLISHABLE_KEY. Nothing new to set.
// The owner's rules: a reminder 7 days before each payment (sent by the database), the card is charged on the day,
// no grace period: if it fails, the dealer's adverts are hidden until it is paid. Switch: app_settings "dealer_billing".
//
//   card_setup   a signed-in dealer: makes (once) their Stripe customer and a SetupIntent, so Stripe's own card form
//                on the dashboard can save a card for later payments. The site never sees the card number.
//   card_saved   a signed-in dealer: checks with Stripe that the card was saved, then records the brand, last 4
//                digits and expiry so the dashboard and the emails can say which card will be charged.
//   pay_now      a signed-in dealer, after a failed payment: charges the saved card now. Paid = adverts back.
//   run          the database's morning job (x-cron-key, checked by notify_cron_ok): charges every dealer who is due.
// Each charge is: dealer_srv_charge_start (checks it is due and records a pending payment) -> Stripe (off-session,
// with the payment's id as the idempotency key, so the same payment can never be charged twice) ->
// dealer_srv_charge_done, or dealer_srv_charge_failed (which hides the adverts and emails the dealer and the owners).
// If Stripe cannot be reached the payment stays pending and the next try carries on with the same payment.
import { createClient } from "npm:@supabase/supabase-js@2";

const ORIGINS = ["https://preview.motoringcentral.co.uk", "https://motoringcentral.co.uk", "https://www.motoringcentral.co.uk"];
const SK = Deno.env.get("STRIPE_SECRET_KEY") || "";
const PK = Deno.env.get("STRIPE_PUBLISHABLE_KEY") || "";
const ON = /^sk_(test|live)_/.test(SK) && /^pk_(test|live)_/.test(PK) && SK.slice(3, 7) === PK.slice(3, 7);
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });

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

function form(o: Record<string, unknown>, pre = "", out = new URLSearchParams()) {
  for (const [k, v] of Object.entries(o)) {
    if (v === undefined || v === null) continue;
    const key = pre ? `${pre}[${k}]` : k;
    if (typeof v === "object") form(v as Record<string, unknown>, key, out);
    else out.append(key, String(v));
  }
  return out;
}
// A Stripe call. Throws {stripe: the error} when Stripe says no, and {network: true} when Stripe could not be reached.
async function stripe(path: string, method = "GET", body?: Record<string, unknown>, idem?: string) {
  const h: Record<string, string> = { Authorization: `Bearer ${SK}` };
  if (body) h["Content-Type"] = "application/x-www-form-urlencoded";
  if (idem) h["Idempotency-Key"] = idem;
  let r: Response;
  try { r = await fetch(`https://api.stripe.com/v1/${path}`, { method, headers: h, body: body ? form(body) : undefined }); }
  catch (e) { const x: any = new Error("network"); x.network = true; x.cause = e; throw x; }
  const j = await r.json().catch(() => null);
  if (!r.ok || !j) {
    const e: any = new Error(j?.error?.code || j?.error?.type || "stripe_error"); e.stripe = j?.error || {};
    if (r.status >= 500 || !j) e.network = true;
    throw e;
  }
  return j;
}
const KNOWN = ["billing_off", "not_dealer", "not_due", "already_failed", "payment_not_found"];
const known = (m: string) => KNOWN.find((k) => m.includes(k));

function why(e: any): string {
  const s = e?.stripe || {};
  if (s.code === "authentication_required") return "Your bank asked for extra confirmation, which cannot be done on an automatic payment. Try a different card, or contact us";
  if (s.code === "expired_card") return "The card has expired";
  if (s.code === "insufficient_funds" || s.decline_code === "insufficient_funds") return "The bank declined it: not enough funds";
  if (s.type === "card_error") return "The bank declined the card";
  return "The payment was not accepted";
}

// Charge one dealer. Answers {ok}, {failed: reason}, {skipped: why} or {pending: true}.
async function charge(partner: string, manual: boolean) {
  const st = await admin.rpc("dealer_srv_charge_start", { p_partner: partner, p_manual: manual });
  if (st.error) { const k = known(String(st.error.message || "")); if (!k) console.error("dealer-billing start", partner, st.error.message); return { skipped: k || "server_error" }; }
  const s = st.data as any;
  if (s.no_card) {
    await admin.rpc("dealer_srv_charge_failed", { p_partner: partner, p_payment: null, p_reason: "No payment card is saved" });
    return { failed: "no_card" };
  }
  const base = {
    amount: Math.round(Number(s.amount) * 100), currency: "gbp", customer: s.customer, payment_method: s.pm,
    confirm: true, description: `Dealer monthly plan (${s.ref})`, receipt_email: s.email || undefined,
    metadata: { payment_id: s.payment, ref: s.ref, kind: "dealer_month", user_id: partner },
  };
  // The morning run has nobody at the screen (off_session). "Pay now" has the dealer there, so if their bank wants
  // them to approve it (3-D Secure) Stripe hands back a step for the page to show, instead of refusing.
  const auto = { ...base, off_session: true };
  const here = { ...base, use_stripe_sdk: true, automatic_payment_methods: { enabled: true, allow_redirects: "never" } };
  let pi: any = null, err: any = null, asked = manual;
  const tryPay = async (body: Record<string, unknown>, key: string) => {
    pi = null; err = null;
    for (let i = 0; i < 2 && !pi; i++) {
      try { pi = await stripe("payment_intents", "POST", body, key); err = null; }
      catch (e) { err = e; if (!(e as any).network) break; }
    }
  };
  if (manual) {
    await tryPay(here, `dealer-pay-${s.payment}-m-${s.pm}`);
    // if Stripe does not accept the on-screen form of the request, fall back to the plain automatic charge
    if (err && !err.network && err?.stripe?.type === "invalid_request_error") { console.error("dealer-billing on-screen charge not accepted", String(err?.stripe?.message || "")); asked = false; await tryPay(auto, `dealer-pay-${s.payment}`); }
  } else await tryPay(auto, `dealer-pay-${s.payment}`);
  if (err?.network) { console.error("dealer-billing stripe unreachable", partner, s.ref); return { pending: true }; }
  if (asked && pi && pi.status === "requires_action" && pi.client_secret) return { action: true, client_secret: pi.client_secret, pi: pi.id, pk: PK };
  if (pi && pi.status === "succeeded") {
    const d = await admin.rpc("dealer_srv_charge_done", { p_payment: s.payment, p_pi: pi.id, p_live: !!pi.livemode });
    if (d.error) { console.error("dealer-billing done", partner, s.ref, d.error.message); return { pending: true }; }
    return { ok: true, ...(d.data as any) };
  }
  if (err) console.error("dealer-billing charge refused", partner, s.ref, String(err?.stripe?.code || err?.stripe?.type || ""), String(err?.stripe?.message || ""));
  const reason = err ? why(err) : pi?.status === "requires_action" ? why({ stripe: { code: "authentication_required" } }) : "The payment was not accepted";
  // a card payment that Stripe created but did not complete is cancelled, so it cannot complete later by itself
  const stuck = pi?.id || err?.stripe?.payment_intent?.id;
  if (stuck) { try { await stripe(`payment_intents/${stuck}/cancel`, "POST", {}); } catch (_) { /* already final */ } }
  await admin.rpc("dealer_srv_charge_failed", { p_partner: partner, p_payment: s.payment, p_reason: reason });
  return { failed: reason };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
  if (req.method !== "POST") return json(req, { error: "bad_request" }, 405);
  let b: any = {};
  try { b = await req.json(); } catch (_) { return json(req, { error: "bad_request" }, 400); }
  if (!ON) return json(req, { error: "card_payments_off" });

  if (b.action === "run") {
    const { data: ok } = await admin.rpc("notify_cron_ok", { p_key: req.headers.get("x-cron-key") || "" });
    if (ok !== true) return json(req, { error: "key" }, 401);
    const { data: ids } = await admin.rpc("dealer_srv_due");
    const out: Record<string, unknown> = {};
    for (const id of (ids as string[] || []).slice(0, 200)) { try { out[id] = await charge(id, false); } catch (e) { console.error("dealer-billing run", id, String(e)); out[id] = { pending: true }; } }
    return json(req, { ran: Object.keys(out).length, out });
  }

  const jwt = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "");
  const { data: u } = await admin.auth.getUser(jwt);
  if (!u?.user) return json(req, { error: "not_logged_in" }, 401);
  const uid = u.user.id;
  try {
    const { data: me } = await admin.rpc("dealer_srv_card_get", { p_partner: uid });
    const d = me as any;
    if (!d) return json(req, { error: "not_dealer" }, 403);

    if (b.action === "card_setup") {
      let cus = d.customer as string | null;
      if (!cus) {
        const c = await stripe("customers", "POST", { email: d.email || undefined, name: d.name || undefined, metadata: { partner_id: uid } }, `dealer-cus-${uid}`);
        cus = c.id;
        await admin.rpc("dealer_srv_card_set", { p_partner: uid, p_customer: cus, p_pm: null, p_brand: null, p_last4: null, p_exp_month: null, p_exp_year: null });
      }
      // cards only, so we always know the brand and last 4 digits to show (Stripe dropped payment_method_types in 2026:
      // allowed_payment_method_types is its replacement)
      const si = await stripe("setup_intents", "POST", { customer: cus, usage: "off_session", allowed_payment_method_types: { 0: "card" }, metadata: { partner_id: uid } });
      return json(req, { client_secret: si.client_secret, pk: PK, test: SK.startsWith("sk_test_") });
    }

    if (b.action === "card_saved") {
      const id = String(b.setup_intent || "");
      if (!/^seti_[A-Za-z0-9]+$/.test(id)) return json(req, { error: "bad_request" }, 400);
      const si = await stripe(`setup_intents/${id}?expand[]=payment_method`);
      if (si.status !== "succeeded" || !d.customer || si.customer !== d.customer || !si.payment_method?.id) return json(req, { error: "card_not_saved" });
      const pm = si.payment_method, card = pm.card || {};
      await stripe(`customers/${d.customer}`, "POST", { invoice_settings: { default_payment_method: pm.id } });
      await admin.rpc("dealer_srv_card_set", { p_partner: uid, p_customer: d.customer, p_pm: pm.id, p_brand: card.brand || pm.type || "card", p_last4: card.last4 || "", p_exp_month: card.exp_month || null, p_exp_year: card.exp_year || null });
      // the card they had before is forgotten by Stripe, so only one is ever kept
      if (d.pm && d.pm !== pm.id) { try { await stripe(`payment_methods/${d.pm}/detach`, "POST", {}); } catch (_) { /* gone already */ } }
      return json(req, { ok: true, card: { brand: card.brand || pm.type || "card", last4: card.last4 || "", exp_month: card.exp_month, exp_year: card.exp_year } });
    }

    if (b.action === "pay_now") return json(req, await charge(uid, true));

    // after the dealer has approved (or not) the payment with their bank on the page
    if (b.action === "pay_confirm") {
      const id = String(b.payment_intent || "");
      if (!/^pi_[A-Za-z0-9]+$/.test(id)) return json(req, { error: "bad_request" }, 400);
      const pi = await stripe(`payment_intents/${id}`);
      const m = pi.metadata || {};
      if (m.user_id !== uid || m.kind !== "dealer_month" || !m.payment_id) return json(req, { error: "bad_request" }, 400);
      if (pi.status === "succeeded") {
        const dn = await admin.rpc("dealer_srv_charge_done", { p_payment: m.payment_id, p_pi: pi.id, p_live: !!pi.livemode });
        if (dn.error) { console.error("dealer-billing confirm done", uid, dn.error.message); return json(req, { pending: true }); }
        return json(req, { ok: true, ...(dn.data as any) });
      }
      if (pi.status === "processing") return json(req, { pending: true });
      const declined = pi.last_payment_error?.type === "card_error" && pi.last_payment_error?.code !== "payment_intent_authentication_failure";
      const reason = declined ? "The bank declined the card" : "Your bank did not confirm the payment";
      try { await stripe(`payment_intents/${pi.id}/cancel`, "POST", {}); } catch (_) { /* already final */ }
      await admin.rpc("dealer_srv_charge_failed", { p_partner: uid, p_payment: m.payment_id, p_reason: reason });
      return json(req, { failed: reason });
    }
    return json(req, { error: "bad_request" }, 400);
  } catch (e) {
    console.error("dealer-billing", b.action, String(e), String((e as any)?.stripe?.message || ""));
    return json(req, { error: "server_error" });
  }
});
