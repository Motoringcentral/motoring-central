// Recovery and mobile EV charging: real distances, the partners who cover the place, their prices, and booking.
// Locations come from postcodes.io (free, open data, no key). Prices are worked out here from each partner's own
// rates, so a customer's page cannot change them. Bookings are written here with the customer's own account
// (the function checks the customer's sign-in itself, so the gateway JWT check is off, like the other functions).
//   POST {action:"quote", kind:"recovery"|"evcharge", from:{pc}|{lat,lng}, to:{pc}, reg, opt:{when, winch, vtype, plug, need, kwh}}
//   EV charging price: the company's call-out + its price per kWh x the kWh the customer asks for + its price per mile
//   for any miles beyond its area. A company with no price per kWh set charges the call-out only.
//   Recovery: the vehicle's weight comes from its registration (paid look-up, kept in vehicle_specs) or, with no record,
//   a typical weight for its type. Only trucks whose payload can carry it are quoted.
//   Partners with weekly hours ("automatic bookings") count as available in those hours, and never get more jobs
//   at once than they have vans. With nobody free, "next" lists the next times someone can do it.
//   POST {action:"book", ...same, partner:"<uuid>", vehicle:{...}, info:{...}, paid:"<payment ref>"} with the customer's sign-in
import { createClient } from "npm:@supabase/supabase-js@2";

const ORIGINS = ["https://preview.motoringcentral.co.uk", "https://motoringcentral.co.uk", "https://www.motoringcentral.co.uk"];
function cors(req: Request) {
  const o = req.headers.get("origin") || "";
  const ok = ORIGINS.includes(o) || /^http:\/\/localhost(:\d+)?$/.test(o);
  return { "Access-Control-Allow-Origin": ok ? o : ORIGINS[0], "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type", "Access-Control-Allow-Methods": "POST, OPTIONS", "Vary": "Origin" };
}
const BOOKING_FEE = 9.99; // customer's booking fee, includes VAT (£8.33 + VAT)
const DEFAULT_RATE = 0.12; // our flat fee on every job: 10% + VAT
const SAMPLES: Record<string, any[]> = {
  recovery: [{ n: "Swift Recovery", t: "Leeds", call: 65, mile: 2.4 }, { n: "Highway Rescue 24h", t: "Wakefield", call: 75, mile: 2.2 }, { n: "Metro Tow and Transport", t: "Bradford", call: 60, mile: 3.1 }],
  evcharge: [{ n: "ChargeUp Mobile", t: "Leeds", call: 95, mile: 1.8, kwh: 0.85 }, { n: "Volt Rescue 24/7", t: "Manchester", call: 110, mile: 1.5, kwh: 0.79 }, { n: "PlugIn Roadside", t: "Sheffield", call: 89, mile: 2.2, kwh: 0.95 }],
};
type Pt = { lat: number; lng: number; pc: string; label: string; area?: string };
const clean = (s: unknown, n = 200) => String(s ?? "").replace(/[\u0000-\u001f]/g, " ").trim().slice(0, n);
const normPc = (s: unknown) => { const p = String(s || "").toUpperCase().replace(/[^A-Z0-9]/g, ""); return /^[A-Z]{1,2}[0-9][A-Z0-9]?[0-9][A-Z]{2}$/.test(p) ? p.slice(0, -3) + " " + p.slice(-3) : ""; };
const r2 = (n: number) => Math.round(n * 100) / 100;

async function geoPc(pc: string): Promise<Pt | null> {
  const p = normPc(pc); if (!p) return null;
  const r = await fetch("https://api.postcodes.io/postcodes/" + encodeURIComponent(p)).catch(() => null);
  const j = r && r.ok ? await r.json().catch(() => null) : null;
  if (j && j.result && isFinite(j.result.latitude)) return { lat: j.result.latitude, lng: j.result.longitude, pc: j.result.postcode, label: j.result.postcode, area: j.result.admin_district || "" };
  // terminated postcodes still have a location
  const t = await fetch("https://api.postcodes.io/terminated_postcodes/" + encodeURIComponent(p)).catch(() => null);
  const k = t && t.ok ? await t.json().catch(() => null) : null;
  if (k && k.result && isFinite(k.result.latitude)) return { lat: k.result.latitude, lng: k.result.longitude, pc: p, label: p };
  return null;
}
async function geoLL(lat: number, lng: number): Promise<Pt | null> {
  if (!isFinite(lat) || !isFinite(lng) || lat < 49.8 || lat > 60.9 || lng < -8.7 || lng > 1.9) return null;
  const r = await fetch(`https://api.postcodes.io/postcodes?lon=${lng}&lat=${lat}&limit=1&radius=2000`).catch(() => null);
  const j = r && r.ok ? await r.json().catch(() => null) : null;
  const x = j && Array.isArray(j.result) && j.result[0];
  const near = x ? x.postcode : "";
  return { lat, lng, pc: near, label: near ? "Near " + near : lat.toFixed(5) + ", " + lng.toFixed(5), area: x ? x.admin_district || "" : "" };
}
async function where(w: any): Promise<Pt | null> {
  if (!w) return null;
  if (w.lat != null && w.lng != null) return geoLL(Number(w.lat), Number(w.lng));
  return geoPc(w.pc);
}
function miles(a: Pt | { lat: number; lng: number }, b: Pt | { lat: number; lng: number }) {
  const R = 3958.8, t = Math.PI / 180, dl = (b.lat - a.lat) * t, dg = (b.lng - a.lng) * t;
  const x = Math.sin(dl / 2) ** 2 + Math.cos(a.lat * t) * Math.cos(b.lat * t) * Math.sin(dg / 2) ** 2;
  return Math.max(1, Math.round(2 * R * Math.asin(Math.sqrt(x)) * 1.25)); // straight line x 1.25 for roads
}
function radiusOf(d: any): number | null {
  if (!d) return 30;
  const set = Object.prototype.hasOwnProperty.call(d, "radius"), v = set ? d.radius : d.rad;
  if (set && v === null) return null; // "Nationwide" chosen on the dashboard
  if (v == null || v === "") return 30;
  if (/nation/i.test(String(v))) return null;
  const n = parseInt(String(v), 10); return isFinite(n) && n > 0 ? n : 30;
}
const arr = (v: unknown) => Array.isArray(v) ? v.map((x) => String(x)) : [];

async function partners(db: any, kind: string) {
  const { data } = await db.from("partners").select("id,name,town,phone,plan,rates,details,base_pc,base_lat,base_lng,online_until").eq("status", "approved").eq("role", kind).limit(1000);
  const list = data || [];
  const need = list.filter((p: any) => p.base_lat == null);
  if (need.length) {
    const pcs = need.map((p: any) => normPc(p.base_pc || (p.details && p.details.post) || p.town)).filter(Boolean);
    if (pcs.length) {
      const r = await fetch("https://api.postcodes.io/postcodes", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ postcodes: pcs.slice(0, 100) }) }).catch(() => null);
      const j = r && r.ok ? await r.json().catch(() => null) : null;
      const m: Record<string, any> = {};
      (j && j.result || []).forEach((x: any) => { if (x.result) m[normPc(x.query)] = x.result; });
      for (const p of need) {
        const pc = normPc(p.base_pc || (p.details && p.details.post) || p.town), g = m[pc];
        if (g) { p.base_lat = g.latitude; p.base_lng = g.longitude; p.base_pc = g.postcode; await db.from("partners").update({ base_lat: g.latitude, base_lng: g.longitude, base_pc: g.postcode }).eq("id", p.id); }
      }
    }
  }
  return list.filter((p: any) => p.base_lat != null);
}

// ---- recovery: trucks, extras and the customer's answers ----
const TRUCK: Record<string, string> = { trailer: "4x4 and trailer", beaver: "3.5t beavertail", spec: "3.5t spectacle / under-lift", slide75: "7.5t slide-bed", heavy: "Heavy recovery", transporter: "Car transporter", bike: "Motorbike recovery", legacy: "Recovery truck" };
const EXTRA: Record<string, string> = { dollies: "Dollies (wheels locked or will not roll)", skates: "Skates / go-jacks", winch: "Winching (off the road or will not roll)", accident: "Accident damage or suspension damage", spill: "Fluid spill clean-up", nokeys: "No keys / steering lock", low: "Low or lowered vehicle", wait: "Waiting time (per 15 minutes)", storage: "Storage (per day)", ooh: "Out of hours (8pm to 7am)" };
// which trucks can carry which vehicle
const CAN: Record<string, string[]> = { car: ["trailer", "beaver", "spec", "slide75", "heavy", "transporter"], svan: ["trailer", "beaver", "slide75", "heavy"], lvan: ["slide75", "heavy"], "4x4": ["trailer", "beaver", "slide75", "heavy"], bike: ["bike", "trailer", "beaver", "slide75"], big: ["heavy"] };
// trucks that carry the whole vehicle on a deck or trailer (no wheels on the road)
const CARRY = ["trailer", "beaver", "slide75", "transporter"];
// what each kind of truck can carry (kg) when the partner has not said, and a typical weight when we have no record
const PAYLOAD: Record<string, number> = { trailer: 2000, beaver: 1300, spec: 2000, slide75: 3000, heavy: 18000, transporter: 1700, bike: 400 };
const EST_KG: Record<string, number> = { car: 1500, svan: 1700, lvan: 2300, "4x4": 2200, bike: 250, big: 5000 };
// the weight on record for a registration (Vehicle Data Global, paid once and then kept in vehicle_specs)
function scanKg(j: any, re: RegExp, lo: number, hi: number): { v: number; k: string } | null {
  const q: any[] = [j]; let n = 0;
  while (q.length && n++ < 6000) { const o = q.shift(); if (!o || typeof o !== "object") continue;
    for (const k of Object.keys(o)) { const v = o[k]; if (v && typeof v === "object") { q.push(v); continue; }
      if (re.test(k)) { const x = Math.round(Number(String(v).replace(/[^0-9.]/g, ""))); if (isFinite(x) && x >= lo && x <= hi) return { v: x, k }; } } }
  return null;
}
async function specOf(db: any, reg: unknown): Promise<{ kerb_kg: number | null; gross_kg: number | null } | null> {
  const r = String(reg || "").toUpperCase().replace(/[^A-Z0-9]/g, ""); if (r.length < 2 || r.length > 8) return null;
  try {
    const { data } = await db.from("vehicle_specs").select("kerb_kg,gross_kg").eq("reg", r).maybeSingle(); if (data) return data;
    const key = Deno.env.get("VDG_API_KEY"); if (!key) return null;
    const ep = Deno.env.get("VDG_ENDPOINT") || "https://uk.api.vehicledataglobal.com/r2/lookup";
    const ctl = new AbortController(), t = setTimeout(() => ctl.abort(), 7000);
    const res = await fetch(ep + "?packageName=" + encodeURIComponent(Deno.env.get("VDG_PACKAGE") || "VehicleDetails") + "&apiKey=" + encodeURIComponent(key) + "&vrm=" + encodeURIComponent(r), { signal: ctl.signal, headers: { Accept: "application/json" } });
    clearTimeout(t); const j = await res.json().catch(() => null); if (!res.ok || !j) return null;
    const kerb = scanKg(j, /kerb.?weight|mass.?in.?service|unladen.?weight/i, 80, 30000), gross = scanKg(j, /gross.?(vehicle.?)?weight|permissible.?mass|revenue.?weight/i, 100, 60000);
    const row = { reg: r, kerb_kg: kerb ? kerb.v : null, gross_kg: gross ? gross.v : null, found: [kerb && kerb.k, gross && gross.k].filter(Boolean).join(",") || null };
    await db.from("vehicle_specs").upsert(row);
    return row;
  } catch (_e) { return null; }
}
function weightOf(spec: any, vt: string) {
  if (spec && spec.kerb_kg) return { kg: spec.kerb_kg, need: Math.round(spec.kerb_kg * 1.1), src: "record" };   // 10% for fuel and what is in it
  if (spec && spec.gross_kg) return { kg: Math.round(spec.gross_kg * 0.8), need: Math.round(spec.gross_kg * 0.88), src: "record" };
  const e = EST_KG[vt] || 1500; return { kg: e, need: Math.round(e * 1.1), src: "estimate" };
}
function vtypeOf(opt: any) { const v = String(opt.vtype || "car"); return v === "van" ? "svan" : CAN[v] ? v : "car"; }
function rollsOf(opt: any) { const r = String(opt.rolls || (opt.winch ? "locked" : "yes")); return ["yes", "locked", "damage"].includes(r) ? r : "yes"; }
function placeOf(opt: any) { const r = String(opt.place || (opt.winch ? "off" : "road")); return ["road", "park", "off"].includes(r) ? r : "road"; }
function oohAt(t: number) { const u = ukAt(t); return u.min >= 20 * 60 || u.min < 7 * 60; }
function fleetOf(p: any) {
  const d = p.details || {}, R = p.rates || {};
  if (Array.isArray(d.trucks) && d.trucks.length) return d.trucks.map((x: any) => ({ type: String(x.type), call: Math.max(0, Number(x.call) || 0), mile: Math.max(0, Number(x.mile) || 0), incl: Math.max(0, Number(x.incl) || 0), payload: Math.max(0, Number(x.payload) || PAYLOAD[String(x.type)] || 0) }));
  return [{ type: "legacy", call: Math.max(0, Number(R.call) || 65), mile: Math.max(0, Number(R.mile) || 2.4), incl: 0 }];
}
function extrasOf(p: any): Record<string, number> {
  const d = p.details || {}, R = p.rates || {}, e: Record<string, number> = {};
  if (d.extras && typeof d.extras === "object") { for (const k of Object.keys(EXTRA)) if (typeof d.extras[k] === "number" && d.extras[k] >= 0) e[k] = d.extras[k]; }
  else if (Number(R.winch) > 0) e.winch = Number(R.winch);
  return e;
}
// the cheapest suitable truck, the extras that are certain from the answers, and the rest "only if needed"
function recoveryQuote(p: any, loaded: number, opt: any, T: number) {
  const vt = vtypeOf(opt), rolls = rollsOf(opt), place = placeOf(opt), E = extrasOf(p), legacy = !(Array.isArray((p.details || {}).trucks) && (p.details || {}).trucks.length);
  let trucks = fleetOf(p);
  if (!legacy) trucks = trucks.filter((x: any) => (CAN[vt] || []).includes(x.type) && !(x.type === "spec" && rolls === "damage") && !(x.type === "transporter" && rolls !== "yes"));
  if (!trucks.length) return null;
  // a vehicle delivered from a dealer (opt.deliver) is carried, never towed: trailer or flatbed only (owner, 30 Nov 2026).
  // A partner who has not listed their trucks is left out, because we cannot tell what they would send.
  if (opt.deliver) { if (legacy) return null; trucks = trucks.filter((x: any) => CARRY.includes(x.type)); if (!trucks.length) return null; }
  // only a truck that can carry the weight (the partner's own payload figure for each truck)
  if (!legacy && opt._w && opt._w.need) { trucks = trucks.filter((x: any) => x.payload >= opt._w.need); if (!trucks.length) { opt._heavy = (opt._heavy || 0) + 1; return null; } }
  const inc: { code: string; label: string; price: number }[] = [], add = (k: string) => { if (E[k] != null && E[k] > 0 && !inc.some((x) => x.code === k)) inc.push({ code: k, label: EXTRA[k], price: E[k] }); };
  if (place === "off" || (legacy && opt.winch)) { if (E.winch == null) { if (!legacy) return null; } else add("winch"); }
  if (rolls === "locked") { if (E.dollies != null) add("dollies"); else if (E.skates != null) add("skates"); }
  if (rolls === "damage") { if (E.accident != null) add("accident"); else if (E.dollies != null) add("dollies"); }
  if (opt.leak === "yes") add("spill");
  if (opt.keys === "no" && rolls === "yes") add("nokeys");
  if (opt.low) add("low");
  if (isFinite(T) && oohAt(T)) add("ooh");
  const priced = trucks.map((x: any) => ({ x, base: r2(x.call + x.mile * Math.max(0, loaded - x.incl)) })).sort((a: any, b: any) => a.base - b.base)[0];
  const extra = r2(inc.reduce((n, x) => n + x.price, 0));
  const possible = Object.keys(EXTRA).filter((k) => E[k] != null && E[k] > 0 && !inc.some((x) => x.code === k) && k !== "ooh").map((k) => ({ code: k, label: EXTRA[k], price: r2(E[k]) }));
  return { truck: priced.x.type, truckLabel: TRUCK[priced.x.type] || "Recovery truck", call: r2(priced.x.call), mile: r2(priced.x.mile), incl: priced.x.incl, base: priced.base, inc, extra, possible, price: r2(priced.base + extra) };
}
// how much charge the customer asked for: 5 to 100 kWh, or a sensible amount for what they need
function kwhOf(opt: any) { const n = Math.round(Number(opt && opt.kwh)); if (n >= 5 && n <= 100) return n; return ({ rescue: 10, home: 20, booked: 30 } as any)[String(opt && opt.need)] || 10; }
function priceFor(kind: string, p: any, from: Pt, to: Pt | null, opt: any, T?: number) {
  const R = p.rates || {}, call = Math.max(0, Number(R.call) || (kind === "recovery" ? 65 : 95)), mile = Math.max(0, Number(R.mile) || (kind === "recovery" ? 2.4 : 1.5));
  const base = { lat: p.base_lat, lng: p.base_lng }, d0 = miles(base, from), rad = radiusOf(p.details);
  let price = 0, loaded = 0, extraMiles = 0, winch = 0, rq: any = null, kwh = 0, kwhRate = 0;
  if (kind === "recovery") {
    loaded = to ? miles(from, to) : 0;
    rq = recoveryQuote(p, loaded, opt, T == null ? Date.now() : T);
    if (rq) { price = rq.price; winch = (rq.inc.find((x: any) => x.code === "winch") || { price: 0 }).price; }
  } else {
    extraMiles = rad == null ? 0 : Math.max(0, d0 - rad);
    kwh = kwhOf(opt); kwhRate = Math.max(0, Math.min(10, Number(R.kwh) || 0));
    price = call + mile * extraMiles + kwhRate * kwh;
  }
  const rate = DEFAULT_RATE;
  return { d0, rad, call: rq ? rq.call : r2(call), mile: rq ? rq.mile : r2(mile), loaded, extraMiles, winch: r2(winch), price: r2(price), rate, rq, kwh, kwhRate: r2(kwhRate), energy: r2(kwhRate * kwh) };
}
// ---- automatic bookings: weekly hours (UK time) and how many jobs at once ----
const DOW: Record<string, number> = { Sun: 0, Mon: 1, Tue: 2, Wed: 3, Thu: 4, Fri: 5, Sat: 6 };
const UKF = new Intl.DateTimeFormat("en-GB", { timeZone: "Europe/London", weekday: "short", hour: "2-digit", minute: "2-digit", hourCycle: "h23" });
function ukAt(t: number) { const o: any = {}; UKF.formatToParts(new Date(t)).forEach((x) => o[x.type] = x.value); return { day: DOW[o.weekday] ?? 0, min: (+o.hour) * 60 + (+o.minute) }; }
const hm = (s: string) => { const a = String(s).split(":"); return (+a[0]) * 60 + (+a[1] || 0); };
// true / false when the partner has set weekly hours, null when they have not
function inHours(d: any, t: number): boolean | null {
  const w = d && d.week; if (!Array.isArray(w) || w.length !== 7) return null;
  const u = ukAt(t), today = w[u.day], yest = w[(u.day + 6) % 7];
  if (Array.isArray(today)) { const f = hm(today[0]), e = hm(today[1]); if (f < e ? (u.min >= f && u.min < e) : u.min >= f) return true; }
  if (Array.isArray(yest)) { const f = hm(yest[0]), e = hm(yest[1]); if (f > e && u.min < e) return true; } // overnight hours from yesterday
  return false;
}
const jobMins = (kind: string, d: any) => Math.max(30, Math.min(480, Number(d && d.mins) || (kind === "evcharge" ? 60 : 120)));
const vansOf = (d: any) => Math.max(1, Math.min(50, Number(d && d.vans) || 1));
function availableNow(p: any) {
  if (p.online_until && Date.parse(p.online_until) > Date.now()) return true;
  const d = p.details || {}; return d.auto === true && inHours(d, Date.now()) === true;
}
// partner id -> list of [start, status] for jobs still to do
async function activeJobs(db: any, ids: string[]) {
  const m: Record<string, any[]> = {}; if (!ids.length) return m;
  const { data } = await db.from("bookings").select("partner_id,made_at,status,details").in("partner_id", ids).in("status", ["confirmed", "onway", "started"]).gte("made_at", new Date(Date.now() - 3 * 864e5).toISOString()).limit(2000);
  (data || []).forEach((b: any) => { const w = b.details && b.details.when; const st = w && w !== "now" ? Date.parse(w) : Date.parse(b.made_at); (m[b.partner_id] = m[b.partner_id] || []).push([st, b.status, !w || w === "now"]); });
  return m;
}
function freeAt(kind: string, p: any, jobs: any[] | undefined, t: number, now: boolean) {
  const d = p.details || {}, len = jobMins(kind, d) * 60000;
  const busy = (jobs || []).filter((j) => (now && j[2]) || Math.abs(j[0] - t) < len).length; // a job needed now is busy until it is done
  return busy < vansOf(d);
}
function timeOk(kind: string, p: any, jobs: any[] | undefined, t: number, now: boolean) {
  if (now) { if (!availableNow(p)) return false; }
  else if (inHours(p.details || {}, t) === false) return false;
  return freeAt(kind, p, jobs, t, now);
}
function covers(kind: string, p: any, q: any, opt: any) {
  if (q.rad != null && q.d0 > q.rad + (kind === "evcharge" ? 40 : 0)) return false;
  const d = p.details || {};
  if (kind === "evcharge" && opt.plug && !/not sure/i.test(opt.plug)) { const pl = arr(d.plugs); if (pl.length && !pl.some((x) => x.toLowerCase().includes(String(opt.plug).toLowerCase()))) return false; }
  if (kind === "recovery") {
    if (!q.rq) return false; // no suitable truck, or cannot winch
    if (!(Array.isArray(d.trucks) && d.trucks.length)) {
      if (opt.winch || placeOf(opt) === "off") { const ty = arr(d.types); if (ty.length && !ty.some((x) => /winch|flatbed/i.test(x))) return false; }
      if (vtypeOf(opt) === "bike") { const ty = arr(d.types); if (ty.length && !ty.some((x) => /flatbed|trailer|van/i.test(x))) return false; }
    }
  }
  return true;
}
const eta = (d0: number) => Math.max(20, Math.round((15 + d0 / 35 * 60) / 5) * 5);

async function quote(db: any, b: any) {
  const kind = b.kind === "evcharge" ? "evcharge" : "recovery", opt = b.opt || {};
  const from = await where(b.from); if (!from) return { ok: false, error: "bad_from" };
  let to: Pt | null = null;
  if (kind === "recovery") { to = await where(b.to); if (!to) return { ok: false, error: "bad_to" }; }
  if (kind === "recovery") { opt._heavy = 0; opt._w = weightOf(await specOf(db, b.reg || (b.vehicle && b.vehicle.reg)), vtypeOf(opt)); }
  const P = await partners(db, kind), list: any[] = [], near: any[] = [];
  const now = opt.when === "now" || !opt.when, T = now ? Date.now() : Date.parse(opt.when);
  const J = await activeJobs(db, P.map((p: any) => p.id));
  for (const p of P) {
    const q = priceFor(kind, p, from, to, opt, T);
    if (!covers(kind, p, q, opt)) continue;
    if (!isFinite(T) || !timeOk(kind, p, J[p.id], T, now)) { near.push(p); continue; }
    list.push({ id: p.id, name: p.name, town: p.town || "", price: q.price, total: r2(q.price + BOOKING_FEE), call: q.call, mile: q.mile, loaded: q.loaded, extraMiles: q.extraMiles, kwh: q.kwh, kwhRate: q.kwhRate, energy: q.energy, winch: q.winch, away: q.d0, eta: opt.when === "now" ? eta(q.d0) : null, kit: arr((p.details || {}).kit).slice(0, 3), truck: q.rq ? q.rq.truckLabel : null, base: q.rq ? q.rq.base : null, incl: q.rq ? q.rq.incl : 0, inc: q.rq ? q.rq.inc : [], possible: q.rq ? q.rq.possible : [], _q: q, _p: p });
  }
  list.sort((a, b2) => a.price - b2.price || a.away - b2.away);
  // nobody free at that time but someone covers the place: offer the next times they can do (in their hours, a van free)
  let next: string[] = [];
  if (!list.length && near.length) {
    const start = Math.ceil(((now ? Date.now() + 3600000 : T + 1800000)) / 1800000) * 1800000;
    for (let t = start; t < start + 3 * 864e5 && next.length < 3; t += 1800000) {
      if (near.some((p: any) => inHours(p.details || {}, t) !== false && freeAt(kind, p, J[p.id], t, false))) { next.push(new Date(t).toISOString()); t += 3 * 3600000 - 1800000; }
    }
  }
  let samples: any[] = [];
  if (!list.length && !near.length && Deno.env.get("ROADSIDE_SAMPLES") !== "0") {
    samples = SAMPLES[kind].map((s, i) => {
      const loaded = to ? miles(from, to) : 0, kw = kind === "recovery" ? 0 : kwhOf(opt), price = r2(kind === "recovery" ? s.call + s.mile * loaded + (opt.winch ? 25 : 0) : s.call + (s.kwh || 0) * kw);
      return { sample: true, name: s.n, town: s.t, price, total: r2(price + BOOKING_FEE), call: s.call, mile: s.mile, loaded, extraMiles: 0, kwh: kw, kwhRate: kind === "recovery" ? 0 : (s.kwh || 0), energy: r2((s.kwh || 0) * kw), winch: opt.winch && kind === "recovery" ? 25 : 0, eta: opt.when === "now" ? 35 + i * 10 : null, truck: kind === "recovery" ? "3.5t beavertail" : null, inc: [], possible: kind === "recovery" ? [{ code: "dollies", label: EXTRA.dollies, price: 30 }, { code: "spill", label: EXTRA.spill, price: 45 }, { code: "wait", label: EXTRA.wait, price: 15 }] : [] };
    });
  }
  const weight = opt._w ? { kg: opt._w.kg, src: opt._w.src } : null, heavy = !list.length && !near.length && (opt._heavy || 0) > 0;
  if (heavy) samples = [];
  return { ok: true, kind, fee: BOOKING_FEE, from, to, loaded: to ? miles(from, to) : null, list, samples, next, weight, heavy };
}

// what the partner is told about a roadside job: used for a customer's booking and for a business account's booking
function jobText(q: any, pick: any, b: any): any {
  const kind = q.kind === "evcharge" ? "EV charging" : "Recovery", opt = b.opt || {}, info = b.info || {}, v = b.vehicle || {};
  const veh = { reg: clean(v.reg, 10).toUpperCase(), make: clean(v.make, 40), model: clean(v.model, 60), year: clean(v.year, 4), fuel: clean(v.fuel, 20), col: clean(v.col, 30), type: clean(opt.vtype, 10) };
  const when = opt.when === "now" ? "now" : clean(opt.when, 40);
  if (when !== "now") { const t = Date.parse(when); if (!isFinite(t) || t < Date.now() - 600000 || t > Date.now() + 60 * 864e5) return { error: "bad_time" }; }
  const whenTxt = when === "now" ? "now" : new Date(when).toLocaleString("en-GB", { timeZone: "Europe/London", weekday: "short", day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" });
  const fromTxt = q.from.label + (clean(info.spot, 160) ? " (" + clean(info.spot, 160) + ")" : "");
  let summary = "";
  if (kind === "Recovery") {
    summary = "Recovery: " + (clean(info.what, 80) || "Breakdown") + ". Collect from " + fromTxt + ", take to " + q.to.label + (clean(info.dest, 60) ? " (" + clean(info.dest, 60) + ")" : "") + ", " + pick.loaded + " miles. " +
      (pick.truck ? "Truck: " + pick.truck + ". " : "") + ((({ locked: "Will not roll: wheels locked. ", damage: "Accident or suspension damage: will not roll. " } as any)[rollsOf(opt)]) || "") + (placeOf(opt) === "off" ? "Off the road: needs winching. " : placeOf(opt) === "park" ? "In a multi-storey or underground car park. " : "") +
      (opt.leak === "yes" ? "Leaking fluids. " : "") + (opt.low ? "Low or lowered vehicle. " : "") + (info.keys === "no" ? "No keys with the vehicle. " : "") + (Number(info.pass) > 0 ? Number(info.pass) + " passenger(s) need a lift. " : "") +
      (when === "now" ? "Needed now." : "Booked for " + whenTxt + ".");
  } else {
    const NEED: Record<string, string> = { rescue: "Out of charge: enough to reach a charge point", home: "Out of charge: enough to get home", booked: "Booked top-up" };
    summary = "EV charging: " + (NEED[clean(opt.need, 20)] || "Charge") + ". " + pick.kwh + " kWh of charge. At " + fromTxt + ". Plug: " + (clean(opt.plug, 20) || "not sure") + "." +
      (clean(info.battery, 10) ? " Battery " + clean(info.battery, 10) + "%." : "") + (when === "now" ? " Needed now." : " Booked for " + whenTxt + ".");
  }
  const price = pick.price, rate = pick._q.rate;
  const details = { from: q.from, to: q.to, loaded: pick.loaded, away: pick.away, eta: pick.eta, when, spot: clean(info.spot, 160), dest: clean(info.dest, 60), what: clean(info.what, 80),
    winch: placeOf(opt) === "off", rolls: rollsOf(opt), place: placeOf(opt), leak: clean(opt.leak, 6), low: !!opt.low, vtype: vtypeOf(opt), weight: q.weight || null, truck: pick.truck || null, inc: pick.inc || [], possible: pick.possible || [], keys: clean(info.keys, 5), pass: Math.max(0, Math.min(8, Number(info.pass) || 0)), need: clean(opt.need, 20), plug: clean(opt.plug, 20), kwh: kind === "Recovery" ? null : pick.kwh, battery: clean(info.battery, 10), note: clean(info.note, 300),
    price: { call: pick.call, mile: pick.mile, loaded: pick.loaded, incl: pick.incl || 0, base: pick.base, extras: pick.inc || [], extraMiles: pick.extraMiles, kwh: pick.kwh || 0, kwhRate: pick.kwhRate || 0, energy: pick.energy || 0, winch: pick.winch, partner: price, fee: BOOKING_FEE, rate }};
  return { kind, veh, when, summary, details, service: kind === "Recovery" ? (clean(info.what, 80) || "Recovery") : "Mobile EV charging" };
}

// a business account booking recovery or EV charging: the member's sign-in is checked here, the price is worked out
// here as for customers, and the database books it on the account (roles, limits, approval, balance or card)
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
async function bizBook(db: any, uid: string, b: any) {
  const acct = String(b.account || ""); if (!UUID.test(acct)) return { status: 400, body: { ok: false, error: "bad_request" } };
  if (b.vehicle_id && !UUID.test(String(b.vehicle_id))) return { status: 400, body: { ok: false, error: "bad_vehicle" } };
  if (b.vehicle_id) {
    const { data: fv } = await db.from("business_vehicles").select("reg,make,model,colour,fuel").eq("id", b.vehicle_id).eq("account_id", acct).eq("active", true).maybeSingle();
    if (!fv) return { status: 400, body: { ok: false, error: "bad_vehicle" } };
    b.reg = fv.reg; b.vehicle = { reg: fv.reg, make: fv.make || "", model: fv.model || "", col: fv.colour || "", fuel: fv.fuel || "" };
  } else b.vehicle = { ...(b.vehicle || {}), reg: clean(b.reg, 10).toUpperCase() };
  const q: any = await quote(db, b);
  if (!q.ok) return { status: 400, body: q };
  const pick = (q.list as any[]).find((x) => x.id === b.partner);
  if (!pick) return { status: 409, body: { ok: false, error: "partner_unavailable" } };
  const jt = jobText(q, pick, b);
  if (jt.error) return { status: 400, body: { ok: false, error: jt.error } };
  jt.details.price.fee = null; // the business account's own fee setting applies (the database adds it)
  const day = new Intl.DateTimeFormat("en-CA", { timeZone: "Europe/London" }).format(jt.when === "now" ? new Date() : new Date(jt.when));
  const p = { kind: jt.kind, vehicle_id: b.vehicle_id || null, reg: b.vehicle_id ? null : b.vehicle.reg, partner: pick.id, price: pick.price, day, when: jt.when,
    pay: b.pay === "card" ? "card" : "wallet", po: clean(b.po, 40), note: clean(b.note, 300), idem: clean(b.idem, 80),
    row: { service: jt.service, summary: jt.summary.slice(0, 1700), vehicle: jt.veh, details: jt.details } };
  const { data, error } = await db.rpc("biz_srv_book", { p_account: acct, p_by: uid, p });
  if (error) { const m = String(error.message || "").match(/^[a-z_]+$/); return { status: 400, body: { ok: false, error: m ? m[0] : "server" } }; }
  if (data && data.error) return { status: 400, body: { ok: false, error: data.error } };
  return { status: 200, body: { ok: true, job: data, partner: pick.name, phone: pick._p.phone || "", eta: pick.eta } };
}

Deno.serve(async (req) => {
  const H = { ...cors(req), "Content-Type": "application/json" };
  const out = (b: unknown, s = 200) => new Response(JSON.stringify(b, (k, v) => (k === "_q" || k === "_p") ? undefined : v), { status: s, headers: H });
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: H });
  if (req.method !== "POST") return out({ ok: false, error: "method" }, 405);
  let b: any = {}; try { b = await req.json(); } catch (_e) { /* empty */ }
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
  try {
    if (b.action === "quote") return out(await quote(db, b));
    if (b.action !== "book" && b.action !== "biz_book") return out({ ok: false, error: "action" }, 400);
    // booking: must be a signed-in customer
    const jwt = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "");
    if (!jwt) return out({ ok: false, error: "sign_in" }, 401);
    const { data: ud } = await db.auth.getUser(jwt);
    const uid = ud && ud.user && ud.user.id;
    if (!uid) return out({ ok: false, error: "sign_in" }, 401);
    if (b.action === "biz_book") { const r = await bizBook(db, uid, b); return out(r.body, r.status); }
    const { data: prof } = await db.from("profiles").select("id,name,phone").eq("id", uid).maybeSingle();
    if (!prof) return out({ ok: false, error: "not_customer" }, 403);
    if (!clean(b.paid, 80)) return out({ ok: false, error: "not_paid" }, 402);
    const q: any = await quote(db, b);
    if (!q.ok) return out(q, 400);
    const pick = (q.list as any[]).find((x) => x.id === b.partner);
    if (!pick) return out({ ok: false, error: "partner_unavailable" }, 409);
    const kind = q.kind === "evcharge" ? "EV charging" : "Recovery";
    // the same customer pressing twice: return the booking already made
    const { data: dup } = await db.from("bookings").select("id,price_total").eq("customer_id", uid).eq("partner_id", pick.id).eq("kind", kind).gte("made_at", new Date(Date.now() - 120000).toISOString()).limit(1);
    if (dup && dup.length) return out({ ok: true, id: dup[0].id, ref: String(dup[0].id).slice(0, 8).toUpperCase(), total: dup[0].price_total, partner: pick.name, phone: pick._p.phone || "", eta: pick.eta, again: true });
    const jt = jobText(q, pick, b);
    if (jt.error) return out({ ok: false, error: jt.error }, 400);
    const veh = jt.veh, summary = jt.summary, price = pick.price, rate = pick._q.rate, our = r2(BOOKING_FEE + price * rate), pay = r2(price * (1 - rate));
    const details = { ...jt.details, paid: clean(b.paid, 80) };
    const row = { customer_id: uid, kind, service: jt.service, summary: summary.slice(0, 2000), vehicle: veh, status: "confirmed",
      made_at: new Date().toISOString(), partner_id: pick.id, partner_name: pick.name, price_total: r2(price + BOOKING_FEE), our_share: our, partner_payout: pay, paid: true, details };
    const { data: ins, error } = await db.from("bookings").insert(row).select("id").single();
    if (error || !ins) return out({ ok: false, error: "save_failed" }, 500);
    return out({ ok: true, id: ins.id, ref: String(ins.id).slice(0, 8).toUpperCase(), total: row.price_total, partner: pick.name, phone: pick._p.phone || "", eta: pick.eta });
  } catch (_e) {
    return out({ ok: false, error: "server" }, 500);
  }
});
