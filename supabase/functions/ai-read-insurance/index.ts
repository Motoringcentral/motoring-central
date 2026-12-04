// Insurance document reader for the Admin page (TMC-UPD-20261204-A, feature 3).
// Reads a partner's trade insurance (slot 1) or public liability (slot 2) certificate and saves a short summary in
// document_checks for staff. Photo ID (slot 3) is never read: ID stays a manual check. It never approves or rejects.
//
// Called with {slot} by the partner straight after uploading (once per uploaded file), or with {partner_id, slot,
// again:true} by staff ("Read again"). Switch: app_settings ai.reader. Secret: ANTHROPIC_API_KEY (see _shared/ai.ts).
import { ask, caller, cors, isStaff, json, plain, SAFETY, serviceDb, settings } from "../_shared/ai.ts";
import { encodeBase64 } from "jsr:@std/encoding@1/base64";

const KIND: Record<number, string> = { 1: "trade insurance", 2: "public liability insurance" };
const MAX_BYTES = 6 * 1024 * 1024;

const SCHEMA = {
  type: "object",
  additionalProperties: false,
  required: ["doc_type", "readable", "pages_missing", "policy_holder", "name_match", "name_note", "insurer", "policy_number",
    "start_date", "expiry_date", "pl_cover", "notes"],
  properties: {
    doc_type: { type: "string", enum: ["trade_insurance", "public_liability", "combined_trade_and_public_liability", "other_insurance", "not_insurance", "unreadable"],
      description: "What this document is. combined_* when one certificate covers both motor trade and public liability." },
    readable: { type: "string", enum: ["clear", "partly", "no"] },
    pages_missing: { type: "boolean", description: "True if it looks like part of a document, such as page 2 of 3 with the schedule missing." },
    policy_holder: { type: "string", description: "Name of the insured exactly as printed, or 'could not read'." },
    name_match: { type: "string", enum: ["yes", "no", "unsure"], description: "Whether the insured name matches one of the names on the application (allow Ltd/Limited, t/a, initials)." },
    name_note: { type: "string", description: "Very short reason when name_match is no or unsure, else empty." },
    insurer: { type: "string", description: "Insurer or broker name, or 'could not read'." },
    policy_number: { type: "string", description: "Policy or certificate number, or 'could not read'." },
    start_date: { type: "string", description: "Start date as YYYY-MM-DD, or 'could not read'." },
    expiry_date: { type: "string", description: "Expiry or renewal date as YYYY-MM-DD, or 'could not read'." },
    pl_cover: { type: "string", description: "Public liability limit of indemnity, for example '£5,000,000', or 'could not read' or 'not shown'." },
    notes: { type: "string", description: "One or two short plain sentences for our admin team about anything else worth checking. Empty if nothing." },
  },
};

function day(s: string) { return /^\d{4}-\d{2}-\d{2}$/.test(s) && !isNaN(Date.parse(s + "T12:00:00Z")) ? s : null; }
function money(s: string) { const m = /£?\s*([\d,.]+)\s*(m|million)?/i.exec(s || ""); if (!m) return 0; const v = parseFloat(m[1].replace(/,/g, "")); return m[2] ? v * 1e6 : v; }

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors(req) });
  if (req.method !== "POST") return json(req, { ok: false, error: "method" }, 405);
  const db = serviceDb();
  const user = await caller(db, req);
  if (!user) return json(req, { ok: false, error: "login" }, 401);
  let b: any = {};
  try { b = await req.json(); } catch (_e) { /* empty */ }
  const slot = +b.slot;
  if (slot !== 1 && slot !== 2) return json(req, { ok: false, error: "bad_slot" }, 400);

  const staff = await isStaff(db, user.id);
  const pid = staff && typeof b.partner_id === "string" ? b.partner_id : user.id;
  const S = await settings(db);
  if (!S.on.reader) return json(req, { ok: false, error: "off" });

  const { data: doc } = await db.from("partner_documents").select("id,partner_id,slot,path,mime,size").eq("partner_id", pid).eq("slot", slot).maybeSingle();
  if (!doc?.path) return json(req, { ok: false, error: "no_document" }, 404);
  // once per uploaded file, unless staff press "Read again"
  const { data: had } = await db.from("document_checks").select("id").eq("path", doc.path).limit(1);
  if (had && had.length && !(staff && b.again)) return json(req, { ok: true, skipped: true });

  const { data: p } = await db.from("partners").select("name,role,details").eq("id", pid).maybeSingle();
  if (!p) return json(req, { ok: false, error: "no_partner" }, 404);
  const names = new Set<string>();
  if (p.name) names.add(String(p.name));
  const det: any = p.details || {};
  for (const k of Object.keys(det)) if (/name/i.test(k) && typeof det[k] === "string" && det[k].length < 120) names.add(det[k]);
  const { data: au } = await db.auth.admin.getUserById(pid);
  const meta: any = au?.user?.user_metadata || {};
  if (typeof meta.name === "string" && meta.name) names.add(meta.name.slice(0, 120));

  const done = (verdict: string) => json(req, staff ? { ok: true, verdict } : { ok: true });
  const save = async (verdict: string, reasons: string[], result: Record<string, unknown>, model: string | null) => {
    await db.from("document_checks").insert({ document_id: doc.id, partner_id: pid, slot, path: doc.path, verdict, reasons, result, model, by_staff: staff ? user.id : null });
  };

  // the file itself
  const mime = String(doc.mime || "").toLowerCase();
  const isPdf = mime === "application/pdf" || /\.pdf$/i.test(doc.path);
  const img = /^image\/(jpeg|png|gif|webp)$/.test(mime) ? mime : (/\.(jpe?g)$/i.test(doc.path) ? "image/jpeg" : /\.png$/i.test(doc.path) ? "image/png" : "");
  if (!isPdf && !img) {
    await save("check", ["The file type could not be read automatically (for example an iPhone HEIC photo). Open it and check it by eye."], {}, null);
    return done("check");
  }
  const dl = await db.storage.from("partner-docs").download(doc.path);
  if (dl.error || !dl.data) return json(req, { ok: false, error: "download" }, 500);
  const bytes = new Uint8Array(await dl.data.arrayBuffer());
  if (bytes.length > MAX_BYTES) {
    await save("check", ["The file is too large to read automatically. Open it and check it by eye."], {}, null);
    return done("check");
  }
  const data = encodeBase64(bytes);
  const today = new Date().toISOString().slice(0, 10);
  const block: any = isPdf
    ? { type: "document", source: { type: "base64", media_type: "application/pdf", data } }
    : { type: "image", source: { type: "base64", media_type: img, data } };

  const system = "You read UK insurance certificates for The Motoring Central, a marketplace for motor trade businesses. " +
    "Our admin team uses your summary to decide whether to approve a partner; you never approve or reject anything yourself. " +
    "Copy names, numbers and dates exactly as printed. If something is not clear, answer 'could not read' instead of guessing. " +
    "Write dates as YYYY-MM-DD (UK dates are day first). Use plain English with no jargon. " + SAFETY;
  const text = `The applicant uploaded this as their ${KIND[slot]} certificate.\n` +
    `Names on the application: ${[...names].map((n) => JSON.stringify(n)).join(", ") || "(none given)"}.\n` +
    `Today is ${today}. Read the document and fill in every field.`;

  const r = await ask(db, {
    feature: "reader", model: S.models.reader, system, content: [block, { type: "text", text }], schema: SCHEMA,
    maxTokens: 4000, effort: "medium", timeoutMs: 90000, userId: user.id,
  });
  if (!r.ok) {
    if (r.error === "no_key" || r.error === "bad_key") return json(req, { ok: false, error: staff ? r.error : "unavailable" });
    await save("error", ["The automatic reader could not read this document just now. Open it and check it by eye, or press Read again later."], { error: r.error }, S.models.reader);
    return done("error");
  }

  // our own rules decide "Looks fine" or "Check this"; the model only reads
  const x = r.data || {};
  const R: Record<string, unknown> = {};
  for (const k of Object.keys(SCHEMA.properties)) R[k] = typeof x[k] === "string" ? plain(x[k], 300) : x[k];
  const reasons: string[] = [];
  const want = slot === 1 ? "trade_insurance" : "public_liability";
  const dt = String(R.doc_type || "");
  if (dt === "not_insurance") reasons.push("This does not look like an insurance document.");
  else if (dt === "unreadable" || R.readable === "no") reasons.push("Hard to read. Ask for a clearer copy.");
  else if (dt !== want && dt !== "combined_trade_and_public_liability") reasons.push(dt === "other_insurance" ? "Wrong type of insurance for this slot." : `This looks like ${dt === "trade_insurance" ? "trade insurance" : "public liability insurance"}, not ${KIND[slot]}.`);
  if (R.readable === "partly") reasons.push("Parts of it are hard to read.");
  if (R.pages_missing === true) reasons.push("Pages look to be missing.");
  if (R.name_match === "no") reasons.push("The name on the policy does not match the application" + (R.name_note ? ` (${R.name_note})` : "") + ".");
  else if (R.name_match === "unsure") reasons.push("Check the name on the policy" + (R.name_note ? ` (${R.name_note})` : "") + ".");
  const exp = day(String(R.expiry_date || ""));
  if (!exp) reasons.push("The expiry date could not be read.");
  else {
    const left = Math.floor((Date.parse(exp + "T23:59:59Z") - Date.now()) / 864e5);
    if (left < 0) reasons.push("Expired.");
    else if (left <= 30) reasons.push(`Expires within 30 days (${left} day${left === 1 ? "" : "s"} left).`);
  }
  const st = day(String(R.start_date || ""));
  if (st && st > today) reasons.push("The cover has not started yet.");
  if (slot === 2) { const c = money(String(R.pl_cover || "")); if (!c) reasons.push("The public liability cover amount could not be read."); }
  const verdict = reasons.length ? "check" : "fine";
  await save(verdict, reasons, R, S.models.reader);
  if (exp) await db.from("partners").update(slot === 1 ? { ins_trade_expires: exp } : { ins_pl_expires: exp }).eq("id", pid);
  // a combined certificate also covers the other slot's expiry
  if (exp && dt === "combined_trade_and_public_liability") await db.from("partners").update(slot === 1 ? { ins_pl_expires: exp } : { ins_trade_expires: exp }).eq("id", pid);
  return done(verdict);
});
