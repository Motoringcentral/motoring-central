// Smart search and fault finder (TMC-UPD-20261204-A, feature 1). The customer types or says what they need; the
// assistant asks up to 3 short questions, explains the likely cause in plain English and names ONE destination from the
// allowed list. The site builds the button from that name; the assistant never writes links, never states prices and
// never books or changes anything. Limits: per day per visitor or customer, and messages per conversation.
// Switch: app_settings ai.search. Services: app_settings "services" (live / soon). Secret: ANTHROPIC_API_KEY.
import { ask, caller, cors, json, plain, SAFETY, serviceDb, settings } from "../_shared/ai.ts";

const ALL: Record<string, string> = {
  mot: "Book an MOT at a local MOT test station.",
  valet: "Valeting and car cleaning (mobile valeters).",
  recovery: "Recovery: a recovery truck for a broken-down, crashed or undrivable vehicle, or to move a vehicle.",
  evcharge: "Mobile EV charging for an electric car that has run out of charge.",
  body: "Bodywork: dents, scratches, paint, bumpers, and alloy wheel repair.",
  autoelec: "Auto electrician: electrical faults, batteries, alternators, lights, wiring, electric windows.",
  locksmith: "Auto locksmith: locked out, lost or broken keys, new keys and remotes.",
  tyres: "Tyre fitting: punctures, new tyres, mobile tyre fitting.",
  carwash: "Hand car washes: buy a wash pass.",
  lessons: "Driving lessons with local driving instructors.",
  cars: "Search cars for sale from dealers and private sellers (fill in the filters).",
  vans: "Search vans for sale (fill in the filters).",
  sell: "Sell a car or van: place an advert.",
  jobs: "Jobs board: jobs in the motor trade.",
  breakdown: "Breakdown cover from the RAC, our breakdown cover partner.",
  partner_join: "For motor businesses that want to join as a partner.",
  repair_waitlist: "Mechanical repairs and servicing by mobile mechanics and garages. NOT AVAILABLE YET: offer to tell the customer when it is.",
  contact: "Contact our support team: bookings, complaints, or anything else about this website.",
  faq: "Questions and answers about how the site works (cancelling, payments, accounts).",
  none: "No button: use for follow-up questions and for anything not about motoring or this website.",
};
const SOON_NAMES: Record<string, string> = { mobile: "mobile mechanics", garage: "garage repairs and servicing" };

function schema(dest: string[]) {
  const str = (d: string) => ({ type: "string", description: d });
  const int = (d: string) => ({ type: "integer", description: d + " 0 if not given." });
  return {
    type: "object",
    additionalProperties: false,
    required: ["reply_text", "follow_up_question", "destination", "safety_flag", "filters"],
    properties: {
      reply_text: str("2 or 3 short plain-English sentences, no jargon, no links, no prices."),
      follow_up_question: str("One short question if you need more to help, otherwise empty."),
      destination: { type: "string", enum: dest },
      safety_flag: { type: "boolean", description: "True if it sounds dangerous to drive (brakes failing, fuel smell, smoke, warning lights with loss of power, stuck on a live road)." },
      filters: {
        type: "object",
        additionalProperties: false,
        description: "Only for cars or vans; otherwise leave empty values.",
        required: ["make", "model", "body", "fuel", "gearbox", "colour", "max_price", "min_year", "max_miles", "near_postcode", "min_seats"],
        properties: {
          make: str("Make, like Ford, or empty."), model: str("Model, like Focus, or empty."),
          body: { type: "string", enum: ["", "Hatchback", "Saloon", "Estate", "SUV", "MPV", "Coupe", "Convertible", "Pickup", "Panel van", "Minibus"] },
          fuel: { type: "string", enum: ["", "Petrol", "Diesel", "Hybrid", "Electric"] },
          gearbox: { type: "string", enum: ["", "Manual", "Automatic"] },
          colour: str("Colour, or empty."),
          max_price: int("Highest price in pounds ('8 grand' is 8000)."), min_year: int("Oldest year wanted."),
          max_miles: int("Highest mileage."), min_seats: int("Seats needed."),
          near_postcode: str("A UK postcode or postcode district for the place named (Maidstone is ME15), or empty."),
        },
      },
    },
  };
}

async function sha(s: string) {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  return Array.from(new Uint8Array(d)).map((x) => x.toString(16).padStart(2, "0")).join("").slice(0, 32);
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors(req) });
  if (req.method !== "POST") return json(req, { ok: false, error: "method" }, 405);
  const db = serviceDb();
  const S = await settings(db);
  if (!S.on.search) return json(req, { ok: false, error: "off" });
  const user = await caller(db, req);
  let b: any = {};
  try { b = await req.json(); } catch (_e) { /* empty */ }
  const visitor = typeof b.visitor === "string" && /^[a-z0-9-]{8,64}$/i.test(b.visitor) ? b.visitor : null;
  if (!user && !visitor) return json(req, { ok: false, error: "bad_request" }, 400);

  // the conversation so far (kept by the page; we only count it)
  const H: { r: string; t: string }[] = Array.isArray(b.messages) ? b.messages.slice(-16) : [];
  const msgs = H.filter((m) => m && (m.r === "u" || m.r === "a") && typeof m.t === "string")
    .map((m) => ({ role: m.r === "u" ? "user" as const : "assistant" as const, content: plain(m.t, 600) || "…" }));
  if (!msgs.length || msgs[msgs.length - 1].role !== "user") return json(req, { ok: false, error: "bad_request" }, 400);
  while (msgs.length && msgs[0].role !== "user") msgs.shift();
  const userTurns = msgs.filter((m) => m.role === "user").length;
  if (userTurns > S.limits.search_msgs) return json(req, { ok: false, error: "conversation_full" });

  // daily limits: a new conversation counts once
  const ip = (req.headers.get("x-forwarded-for") || "").split(",")[0].trim();
  const ipHash = ip ? await sha(ip + "|" + new Date().toISOString().slice(0, 10)) : null;
  const since = new Date(Date.now() - 864e5).toISOString();
  let conv = typeof b.conv === "string" && /^[0-9a-f-]{36}$/i.test(b.conv) ? b.conv : null;
  if (conv) {
    const { data: c } = await db.from("ai_conversations").select("id,user_id,visitor,turns").eq("id", conv).maybeSingle();
    if (!c || (user ? c.user_id !== user.id && c.visitor !== visitor : c.visitor !== visitor)) conv = null;
    else if (c.turns >= S.limits.search_msgs) return json(req, { ok: false, error: "conversation_full" });
  }
  if (!conv) {
    const q = db.from("ai_conversations").select("id", { count: "exact", head: true }).gte("created_at", since);
    const { count } = user ? await q.eq("user_id", user.id) : await q.eq("visitor", visitor!);
    if ((count || 0) >= (user ? S.limits.search_user_day : S.limits.search_anon_day)) return json(req, { ok: false, error: "daily_limit" });
    if (!user && ipHash) {
      const { count: ipc } = await db.from("ai_conversations").select("id", { count: "exact", head: true }).eq("ip_hash", ipHash).gte("created_at", since);
      if ((ipc || 0) >= 40) return json(req, { ok: false, error: "daily_limit" });
    }
    const { data: nc } = await db.from("ai_conversations").insert({ user_id: user?.id || null, visitor, ip_hash: ipHash }).select("id").single();
    conv = nc?.id || null;
  }
  if (conv) await db.from("ai_conversations").update({ turns: userTurns, last_at: new Date().toISOString() }).eq("id", conv);

  // what the site offers right now, from the database
  const { data: rows } = await db.from("app_settings").select("key,value").in("key", ["services", "signup_mode"]);
  const val = (k: string) => (rows || []).find((r: any) => r.key === k)?.value;
  const svc: any = val("services") || {};
  const live: string[] = Array.isArray(svc.live) ? svc.live.filter((x: string) => ALL[x]) : [];
  const soon: string[] = Array.isArray(svc.soon) ? svc.soon : [];
  const signup = val("signup_mode") === true;
  const always = ["sell", "jobs", "breakdown", "partner_join", "contact", "faq", "none"];
  const dest = [...new Set([...live, ...always, ...(soon.some((x) => x === "mobile" || x === "garage") ? ["repair_waitlist"] : [])])].filter((d) => ALL[d]);

  const v: any = b.vehicle || {};
  const car = [plain(v.year, 4), plain(v.make, 30), plain(v.model, 40)].filter(Boolean).join(" ");
  const vehicle = car ? `The customer's saved vehicle: ${car}${v.fuel ? ", " + plain(v.fuel, 15) : ""}${/^\d{4}-\d{2}-\d{2}$/.test(String(v.mot || "")) ? ", MOT due " + v.mot : ""}. Use it to make your answer more useful, but do not assume the question is about it if it clearly is not.` : "";

  const system = [
    "You are the search assistant on The Motoring Central, a UK website where drivers find and book local motor services and buy and sell cars and vans.",
    "Help the customer get to the right place on this website. Reply in British English, warm and brief.",
    "How to answer:",
    "- If you need more to help, ask ONE short follow-up question (at most 3 in the whole conversation) and set destination to none, unless it is urgent.",
    "- For a fault, explain the likely cause in 2 or 3 plain sentences with no jargon, worded as guidance: 'this is often…', 'a mechanic will need to confirm'. Never give a firm diagnosis.",
    "- Never state or estimate a price, cost or time. Prices are shown on the page the button opens.",
    "- Pick exactly one destination from the list. Never mention a page, service or link that is not on the list, and never write web addresses.",
    "- Safety first: if it sounds dangerous (brakes failing or very poor, fuel smell, smoke or fire, overheating with steam, warning lights with loss of power, stuck on a motorway or live road), set safety_flag true, tell them to stop driving somewhere safe, and on a motorway or fast road to get behind the barrier and call 999 if in danger; choose recovery.",
    soon.length ? `- Not available yet: ${soon.map((x) => SOON_NAMES[x] || x).join(" and ")}. For a fault that needs a mechanic or garage, explain the likely cause, say mechanics and garages are joining soon, and choose repair_waitlist so we can tell them when it is available. Recovery is still available if the vehicle cannot be driven.` : "",
    "- For cars or vans to buy, turn what they say into the filters and choose cars or vans. Leave filters empty for everything else.",
    "- Breakdown cover is only ever from the RAC; never suggest any other breakdown company.",
    "- Stay on motoring and this website. Politely decline anything else in one sentence, with destination none.",
    signup ? "- Right now the website is signing up checked motor businesses; customer bookings and adverts open soon. If they want to book or buy, say booking opens soon and choose the right destination anyway (that page explains it). Never give an opening date." : "",
    "Destinations you may choose:",
    ...dest.map((d) => `- ${d}: ${ALL[d]}`),
    vehicle,
    SAFETY,
  ].filter(Boolean).join("\n");

  const r = await ask(db, {
    feature: "search", model: S.models.search, system, messages: msgs, content: "", schema: schema(dest),
    maxTokens: 1500, effort: "low", timeoutMs: 25000, userId: user?.id || null, visitor,
  });
  if (!r.ok) return json(req, { ok: false, error: r.error === "no_key" || r.error === "bad_key" ? "unavailable" : "failed" });

  const x: any = r.data || {};
  let d = dest.includes(x.destination) ? x.destination : "none";
  const safety = x.safety_flag === true;
  if (safety && dest.includes("recovery")) d = "recovery";
  const F: any = x.filters || {};
  const n = (v: unknown, lo: number, hi: number) => (Number.isFinite(+(v as number)) && +(v as number) >= lo && +(v as number) <= hi ? Math.round(+(v as number)) : 0);
  const filters = d === "cars" || d === "vans" ? {
    make: plain(F.make, 30), model: plain(F.model, 40), body: plain(F.body, 20), fuel: plain(F.fuel, 12), gear: plain(F.gearbox, 12),
    col: plain(F.colour, 20), pmax: n(F.max_price, 100, 500000), ymin: n(F.min_year, 1950, 2030), miles: n(F.max_miles, 1000, 500000),
    seats: n(F.min_seats, 2, 17),
    pc: /^[A-Z]{1,2}\d[A-Z\d]?(\s*\d[A-Z]{2})?$/i.test(String(F.near_postcode || "").trim()) ? String(F.near_postcode).trim().toUpperCase() : "",
  } : null;
  return json(req, {
    ok: true, conv, reply: plain(x.reply_text, 700), question: plain(x.follow_up_question, 240), destination: d, safety, filters,
    left: Math.max(0, S.limits.search_msgs - userTurns),
  });
});
