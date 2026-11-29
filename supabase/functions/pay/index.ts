// Card payments for the main site (29 Nov 2026): the payment box on every page (window.GGpay) uses this.
//
// SWITCHED OFF until these secrets are set (Supabase > Edge Functions > Secrets):
//   STRIPE_SECRET_KEY        sk_test_... while testing, sk_live_... when live (the same secret business-pay uses)
//   STRIPE_PUBLISHABLE_KEY   pk_test_... or pk_live_... from the same Stripe account. This one is not a secret (it is
//                            sent to every visitor's browser), it is kept here so the pair always match.
// Until both are set, "config" answers {on:false} and the site keeps its practice card form (preview) or says card
// payments are not switched on yet (live site).
//
// The website never sees a card number: Stripe's own card form is shown inside the payment box.
//   config    anyone: is it on, the publishable key, and whether it is test mode.
//   start     a signed-in member: records the payment (table payments) and makes a Stripe PaymentIntent for it.
//             If the same person already paid the same thing in the last 48 hours and it was never used, that payment
//             is handed back instead, so nobody is charged twice after a dropped connection.
//   confirm   a signed-in member: asks Stripe whether the payment went through and, if so, marks it paid.
// A paid payment is then "used" once by the thing it paid for (private.pay_use in the database), which checks the
// person, the amount and that it has not been used before. The page's word is never trusted.
import { createClient } from "npm:@supabase/supabase-js@2";

const ORIGINS = ["https://preview.motoringcentral.co.uk", "https://motoringcentral.co.uk", "https://www.motoringcentral.co.uk"];
const SK = Deno.env.get("STRIPE_SECRET_KEY") || "";
const PK = Deno.env.get("STRIPE_PUBLISHABLE_KEY") || "";
const ON = /^sk_(test|live)_/.test(SK) && /^pk_(test|live)_/.test(PK) && SK.slice(3, 7) === PK.slice(3, 7);   // both test or both live
const TEST = SK.startsWith("sk_test_");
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

// Stripe's API takes form fields; nested objects become a[b][c]=v.
function form(o: Record<string, unknown>, pre = "", out = new URLSearchParams()) {
  for (const [k, v] of Object.entries(o)) {
    if (v === undefined || v === null) continue;
    const key = pre ? `${pre}[${k}]` : k;
    if (typeof v === "object") form(v as Record<string, unknown>, key, out);
    else out.append(key, String(v));
  }
  return out;
}
async function stripe(path: string, method = "GET", body?: Record<string, unknown>, idem?: string) {
  const h: Record<string, string> = { Authorization: `Bearer ${SK}` };
  if (body) h["Content-Type"] = "application/x-www-form-urlencoded";
  if (idem) h["Idempotency-Key"] = idem;
  const r = await fetch(`https://api.stripe.com/v1/${path}`, { method, headers: h, body: body ? form(body) : undefined });
  const j = await r.json();
  if (!r.ok) { const e: any = new Error(j?.error?.code || j?.error?.type || "stripe_error"); e.stripe = j?.error; throw e; }
  return j;
}

// Stripe says it is paid: the full amount, in pounds, for this very payment.
function settled(pi: any, row: any) {
  return pi && pi.status === "succeeded" && pi.currency === "gbp" && Number(pi.amount_received) >= Math.round(Number(row.amount) * 100) &&
    pi.metadata?.payment_id === row.id;
}
async function markPaid(row: any, pi: any) {
  await admin.from("payments").update({ status: "paid", paid_at: new Date().toISOString(), livemode: !!pi.livemode })
    .eq("id", row.id).eq("status", "pending");
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
  if (req.method !== "POST") return json(req, { error: "bad_request" }, 405);
  let b: any = {};
  try { b = await req.json(); } catch (_) { return json(req, { error: "bad_request" }, 400); }

  if (b.action === "config") return json(req, ON ? { on: true, pk: PK, test: TEST } : { on: false });
  if (!ON) return json(req, { error: "card_payments_off" });

  const jwt = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "");
  const { data: u } = await admin.auth.getUser(jwt);
  if (!u?.user) return json(req, { error: "not_logged_in" }, 401);
  const uid = u.user.id;

  try {
    if (b.action === "start") {
      const amount = Math.round(Number(b.amount) * 100) / 100;
      const descr = String(b.desc || "").replace(/\s+/g, " ").trim().slice(0, 200);
      const kind = String(b.kind || "other").replace(/[^a-z0-9_-]/gi, "").slice(0, 40) || "other";
      if (!(amount >= 0.5 && amount <= 20000) || descr.length < 3) return json(req, { error: "bad_amount" });

      // Paid already and never used (or paid, but the page never heard back)? Hand that one back: no second charge.
      const since = new Date(Date.now() - 48 * 36e5).toISOString();
      const { data: old } = await admin.from("payments").select("*").eq("user_id", uid).eq("kind", kind).eq("descr", descr)
        .eq("amount", amount).is("used_at", null).in("status", ["paid", "pending"]).gte("created_at", since)
        .order("created_at", { ascending: false }).limit(5);
      for (const row of old || []) {
        if (row.status === "paid") return json(req, { ref: row.ref, already_paid: true });
        if (row.stripe_pi) {
          const pi = await stripe(`payment_intents/${row.stripe_pi}`);
          if (settled(pi, row)) { await markPaid(row, pi); return json(req, { ref: row.ref, already_paid: true }); }
        }
      }
      const { count } = await admin.from("payments").select("id", { count: "exact", head: true }).eq("user_id", uid)
        .gte("created_at", new Date(Date.now() - 36e5).toISOString());
      if ((count || 0) >= 40) return json(req, { error: "too_many" }, 429);

      const { data: row, error } = await admin.from("payments").insert({ user_id: uid, kind, descr, amount }).select("*").single();
      if (error || !row) throw new Error(error?.message || "insert_failed");
      const pi = await stripe("payment_intents", "POST", {
        amount: Math.round(amount * 100), currency: "gbp", description: `${descr} (${row.ref})`.slice(0, 300),
        automatic_payment_methods: { enabled: true, allow_redirects: "never" },   // cards and wallets, on the page: no redirect away
        receipt_email: u.user.email || undefined,
        metadata: { payment_id: row.id, ref: row.ref, kind, user_id: uid },
      }, `pay-${row.id}`);
      await admin.from("payments").update({ stripe_pi: pi.id, livemode: !!pi.livemode }).eq("id", row.id);
      return json(req, { ref: row.ref, client_secret: pi.client_secret });
    }

    if (b.action === "confirm") {
      const ref = String(b.ref || "").slice(0, 40);
      const { data: row } = await admin.from("payments").select("*").eq("ref", ref).eq("user_id", uid).maybeSingle();
      if (!row) return json(req, { error: "payment_not_found" });
      if (row.status === "paid") return json(req, { paid: true, ref: row.ref });
      if (!row.stripe_pi) return json(req, { paid: false });
      const pi = await stripe(`payment_intents/${row.stripe_pi}`);
      if (settled(pi, row)) { await markPaid(row, pi); return json(req, { paid: true, ref: row.ref }); }
      return json(req, { paid: false, status: pi.status });
    }
    return json(req, { error: "bad_request" }, 400);
  } catch (e) {
    console.error("pay", b.action, String(e), String((e as any)?.stripe?.message || ""));
    return json(req, { error: "server_error" });
  }
});
