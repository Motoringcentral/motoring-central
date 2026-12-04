// Deletes car wash proof videos that are past their keeping time (90 days, or 1 year when there was a claim or a
// 1-2 star review), and clips that were replaced by a new one. Run once a day by the database (pg_cron job
// "wash-videos-tidy", only when there is something to delete), with the x-cron-key header. See migration 20261204m.
import { createClient } from "npm:@supabase/supabase-js@2";

Deno.serve(async (req) => {
  const out = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });
  if (req.method !== "POST") return out({ error: "method" }, 405);
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const key = req.headers.get("x-cron-key") || "";
  const { data: ok } = await admin.rpc("notify_cron_ok", { p_key: key });
  if (ok !== true) return out({ error: "key" }, 401);
  let removed = 0;
  for (let round = 0; round < 10; round++) {
    const { data: paths, error } = await admin.rpc("srv_wash_videos_old");
    if (error) return out({ error: error.message }, 500);
    const list = (paths || []) as string[];
    if (!list.length) break;
    const { error: e2 } = await admin.storage.from("wash-videos").remove(list);
    if (e2) return out({ error: e2.message, removed }, 500);
    await admin.rpc("srv_wash_videos_gone", { p_paths: list });
    removed += list.length;
  }
  return out({ removed });
});
