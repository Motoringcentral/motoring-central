-- 30 Nov 2026. An employer can correct their own live job advert without paying again. The closing date does not move.
-- APPLIED (as job_edit_20261130g, then job_edit_fix_20261130g which is this text).
create or replace function public.job_edit(p_id uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare j public.job_ads;
  v_t text := btrim(coalesce(p->>'t','')); v_town text := btrim(coalesce(p->>'town','')); v_d text := btrim(coalesce(p->>'d',''));
  lo numeric := coalesce(nullif(p->>'lo','')::numeric, 0); hi numeric := coalesce(nullif(p->>'hi','')::numeric, 0);
  per text := coalesce(nullif(p->>'per',''), 'year');
begin
  select * into j from public.job_ads where id = p_id for update;
  if not found then raise exception 'not_found'; end if;
  if j.owner is distinct from (select auth.uid()) then raise exception 'not_yours'; end if;
  if j.status <> 'live' or j.expires_at <= now() then raise exception 'job_closed'; end if;
  if not exists (select 1 from public.partners where id = j.owner and status = 'approved') then raise exception 'not_partner'; end if;
  if length(v_t) < 3 or length(v_t) > 120 then raise exception 'bad_title'; end if;
  if length(v_town) < 2 or length(v_town) > 80 then raise exception 'bad_town'; end if;
  if length(v_d) < 30 or length(v_d) > 4000 then raise exception 'bad_description'; end if;
  if per not in ('year','hour','day') or lo < 0 or hi < 0 or (lo = 0 and hi = 0) or (lo > 0 and hi > 0 and hi < lo) or greatest(lo, hi) > 1000000 then raise exception 'bad_pay'; end if;
  update public.job_ads a set title = v_t, category = left(coalesce(p->>'c',''), 80), town = v_town, hours = left(coalesce(nullif(p->>'h',''),'Full time'), 40),
    pay_lo = round(lo,2), pay_hi = round(hi,2), pay_per = per, descr = v_d,
    need = coalesce((select array_agg(left(btrim(x), 200)) from (select jsonb_array_elements_text(case when jsonb_typeof(p->'need') = 'array' then p->'need' else '[]'::jsonb end) x limit 8) q where btrim(x) <> ''), '{}'),
    perks = coalesce((select array_agg(left(btrim(x), 200)) from (select jsonb_array_elements_text(case when jsonb_typeof(p->'perks') = 'array' then p->'perks' else '[]'::jsonb end) x limit 8) q where btrim(x) <> ''), '{}')
  where a.id = j.id returning a.* into j;
  return private.job_json(j, j.owner);
end $fn$;
revoke all on function public.job_edit(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.job_edit(uuid, jsonb) to authenticated, service_role;
