// Paying partners through Stripe (30 Nov 2026). Uses the same STRIPE_SECRET_KEY as "pay". Nothing new to set.
// The Stripe cost of paying partners is ours: nothing is taken from the partner.
//
//   onboard    a signed-in, approved partner (not a dealer): makes their Stripe account once, then answers a link to
//              Stripe's own form, where they give their identity and bank details. We never see those.
//   status     the same partner: asks Stripe whether the account is ready to be paid, and records the answer.
//   dashboard  the same partner, once ready: a link to their Stripe page (payouts, bank details).
//   run        the database's Monday job (x-cron-key), only while the owner has switched automatic paying on: pays
//              every payout of the week just built whose partner is ready. Stops if the balance runs out.
//   pay        an owner, from Admin > Money > Weekly payouts: sends one weekly payout from our Stripe balance to the
//              partner's Stripe account. payout_srv_hold (checks and locks the line) -> Stripe Transfer ->
//              payout_srv_done, or payout_srv_fail with the reason. Stripe then pays the partner's bank by itself.
// A payout is never sent twice: the line is locked while it is sent, a sent line is refused, and Stripe is given a key
// made from the payout's id, so a try that was never answered carries on as the same payment.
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

// Stripe's newer Accounts API (v2): JSON in, JSON out. New platforms must make partner accounts this way.
const V2 = "2026-11-18.endive";
async function stripe2(path: string, body: Record<string, unknown>, idem?: string) {
  const h: Record<string, string> = { Authorization: `Bearer ${SK}`, "Stripe-Version": V2, "Content-Type": "application/json" };
  if (idem) h["Idempotency-Key"] = idem;
  let r: Response;
  try { r = await fetch(`https://api.stripe.com/v2/${path}`, { method: "POST", headers: h, body: JSON.stringify(body) }); }
  catch (e) { const x: any = new Error("network"); x.network = true; x.cause = e; throw x; }
  const j = await r.json().catch(() => null);
  if (!r.ok || !j) { const e: any = new Error(j?.error?.code || j?.error?.type || "stripe_error"); e.stripe = j?.error || {}; throw e; }
  return j;
}

// Ask Stripe about the account and record whether it can be paid.
async function refresh(partner: string, account: string) {
  const a = await stripe(`accounts/${account}`);
  const bank = a.external_accounts?.data?.[0]?.last4 || null;
  const due: string[] = a.requirements?.currently_due || [];
  const needs = a.requirements?.disabled_reason ? "Stripe needs more details from you" : due.length ? "Stripe needs a few more details from you" : null;
  await admin.rpc("payout_srv_acct_set", {
    p_partner: partner, p_account: account, p_submitted: !!a.details_submitted, p_payouts: !!a.payouts_enabled,
    p_transfers: a.capabilities?.transfers === "active", p_bank: bank, p_needs: a.payouts_enabled && a.capabilities?.transfers === "active" ? null : needs,
  });
  return { submitted: !!a.details_submitted, ready: !!a.payouts_enabled && a.capabilities?.transfers === "active", bank_last4: bank };
}

// Pay one weekly payout. staff is the owner who pressed the button, or null for the automatic Monday run (the
// database only allows null while the "pay" switch is on). Answers {ok,...} or {error,...}.
async function payOne(id: string, staff: string | null, test: boolean): Promise<Record<string, unknown>> {
  const hold = await admin.rpc("payout_srv_hold", { p_id: id, p_staff: staff });
  if (hold.error) {
    const m = String(hold.error.message || "");
    const k = ["not_owner", "payout_not_found", "already_sent", "not_due", "nothing_to_pay", "no_self_billing", "in_progress", "no_stripe_account", "auto_off"].find((x) => m.includes(x));
    if (!k) console.error("partner-payouts hold", m);
    return { error: k || "server_error" };
  }
  const h = hold.data as any;
  let tr: any = null, err: any = null;
  for (let i = 0; i < 2 && !tr; i++) {
    try {
      tr = await stripe("transfers", "POST", {
        amount: Math.round(Number(h.amount) * 100), currency: "gbp", destination: h.account,
        description: `Weekly payout ${h.invoice_no || ""} (week of ${h.week})`.trim(), transfer_group: `payout_${h.id}`,
        metadata: { payout_id: h.id, invoice_no: h.invoice_no || "", by: staff || "automatic weekly run" },
      }, `payout-${h.id}-${Number(h.tries) || 0}`);
      err = null;
    } catch (e) { err = e; if (!(e as any).network) break; }
  }
  if (err?.network) {
    console.error("partner-payouts stripe unreachable", id);
    await admin.rpc("payout_srv_unsure", { p_id: id });
    return { error: "check_stripe" };
  }
  if (err || !tr?.id) {
    const code = String(err?.stripe?.code || err?.stripe?.type || "");
    const why = code === "balance_insufficient"
      ? "There is not enough available in our Stripe balance yet. Card payments take a few days to become available: try again in a day or two"
      : `Stripe did not send it${err?.stripe?.message ? ": " + String(err.stripe.message).slice(0, 180) : ""}`;
    console.error("partner-payouts refused", id, code, String(err?.stripe?.message || ""));
    await admin.rpc("payout_srv_fail", { p_id: id, p_reason: why });
    return { error: "stripe_refused", why, code };
  }
  await admin.rpc("payout_srv_done", { p_id: id, p_transfer: tr.id });
  return { ok: true, amount: h.amount, partner: h.partner, transfer: tr.id, test };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
  if (req.method !== "POST") return json(req, { error: "bad_request" }, 405);
  if (!/^sk_(test|live)_/.test(SK)) return json(req, { error: "card_payments_off" });
  let b: any = {};
  try { b = await req.json(); } catch (_) { return json(req, { error: "bad_request" }, 400); }
  if (b.action === "run") {
    const { data: okKey } = await admin.rpc("notify_cron_ok", { p_key: req.headers.get("x-cron-key") || "" });
    if (okKey !== true) return json(req, { error: "key" }, 401);
    const wk = String(b.week || "");
    if (!/^\d{4}-\d\d-\d\d$/.test(wk)) return json(req, { error: "bad_request" }, 400);
    const { data: ids } = await admin.rpc("payout_srv_auto_due", { p_week: wk });
    const out: Record<string, unknown> = {};
    for (const id of ((ids as string[]) || []).slice(0, 300)) {
      try { out[id] = await payOne(id, null, SK.startsWith("sk_test_")); } catch (e) { console.error("partner-payouts run", id, String(e)); out[id] = { error: "server_error" }; }
      // not enough in the balance: the rest would fail the same way, so stop and leave them for the owner
      if ((out[id] as any)?.code === "balance_insufficient") break;
    }
    return json(req, { ran: Object.keys(out).length, out });
  }
  const auth = req.headers.get("authorization") || "";
  const { data: u } = await admin.auth.getUser(auth.replace(/^Bearer\s+/i, ""));
  if (!u?.user) return json(req, { error: "not_logged_in" }, 401);
  const uid = u.user.id;
  const test = SK.startsWith("sk_test_");

  try {
    if (b.action === "pay") {
      const id = String(b.payout || "").toLowerCase();
      if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(id)) return json(req, { error: "bad_request" }, 400);
      // staff, with their second sign-in step done if they have one: the database decides, using the person's own login
      const me = createClient(URL_, Deno.env.get("SUPABASE_ANON_KEY")!, { auth: { persistSession: false }, global: { headers: { Authorization: auth } } });
      const chk = await me.rpc("staff_payments");
      if (chk.error) return json(req, { error: "not_staff" }, 403);
      // the password again in the last 5 minutes, on this device (TMC-UPD-20261204-C)
      const rc = await me.rpc("staff_recheck_ok");
      if (rc.error || rc.data !== true) return json(req, { error: "recheck_needed" }, 403);
      return json(req, await payOne(id, uid, test));
    }

    // the rest is for the partner themself
    const { data: me } = await admin.rpc("payout_srv_acct_get", { p_partner: uid });
    const d = me as any;
    if (!d || d.role === "dealer" || !d.approved) return json(req, { error: "not_partner" }, 403);

    if (b.action === "onboard") {
      let acct = d.account as string | null;
      if (!acct) {
        // Express page for the partner; we pay Stripe's fees and stand behind the account, as a marketplace does.
        // Stripe only allows this once the owner has confirmed it in Stripe > Settings > Connect > Platform profile.
        let a: any;
        try {
          a = await stripe2("core/accounts", {
            contact_email: d.email || undefined, display_name: d.name || undefined, dashboard: "express",
            identity: { country: "gb" },
            defaults: { currency: "gbp", responsibilities: { fees_collector: "application", losses_collector: "application" } },
            configuration: { recipient: { capabilities: { stripe_balance: { stripe_transfers: { requested: true } } } } },
            metadata: { partner_id: uid },
          }, `partner-acct2-${uid}`);
        } catch (e) {
          const c = String((e as any)?.stripe?.code || "");
          console.error("partner-payouts create", c, String((e as any)?.stripe?.message || ""));
          if (/liability|requirement_collection|connect_profile|platform_registration|identity_verification|losses_collector|activation_required/.test(c)) return json(req, { error: "owner_setup", code: c });
          throw e;
        }
        acct = a.id;
        await admin.rpc("payout_srv_acct_set", { p_partner: uid, p_account: acct, p_submitted: false, p_payouts: false, p_transfers: false, p_bank: null, p_needs: null });
      }
      const o = req.headers.get("origin") || "";
      const base = ORIGINS.includes(o) ? o : ORIGINS[0];
      const link = await stripe2("core/account_links", { account: acct, use_case: { type: "account_onboarding", account_onboarding: { refresh_url: `${base}/?payouts=again#dashboard`, return_url: `${base}/?payouts=back#dashboard` } } });
      return json(req, { url: link.url, test });
    }
    if (b.action === "status") {
      if (!d.account) return json(req, { started: false, ready: false });
      return json(req, { started: true, ...(await refresh(uid, d.account)), test });
    }
    if (b.action === "dashboard") {
      if (!d.account) return json(req, { error: "not_started" });
      const o = req.headers.get("origin") || "";
      const base = ORIGINS.includes(o) ? o : ORIGINS[0];
      let l: any;
      try { l = await stripe2("core/account_links", { account: d.account, use_case: { type: "account_dashboard", account_dashboard: { refresh_url: `${base}/#dashboard`, return_url: `${base}/#dashboard` } } }); }
      catch (e) { console.error("partner-payouts dashboard v2", String((e as any)?.stripe?.message || e)); l = await stripe(`accounts/${d.account}/login_links`, "POST", {}); }
      return json(req, { url: l.url });
    }
    return json(req, { error: "bad_request" }, 400);
  } catch (e) {
    console.error("partner-payouts", b.action, String(e), String((e as any)?.stripe?.message || ""));
    return json(req, { error: "server_error", why: String((e as any)?.stripe?.message || "").slice(0, 200) });
  }
});
