-- CAR WASHES STAGE 3 (owner, 4 Dec 2026): business fleets pay at hand car washes from their business account.
-- A booker picks a van on the fleet list and a car wash near them; the wash is paid from the account balance (no booking
-- fee) and the van gets the same wash pass a driver gets (code, number plate, QR code in My account for the person who
-- bought it). The account chooses:
--   which vans:          the existing per-vehicle services list ("Car wash" ticked or not), and the account's services;
--   which washes:        wash names differ at every car wash, so the rule is "any wash", "only the cheapest wash at each
--                        car wash" or "any wash up to £X";
--   a limit per van:     at most N washes per van per week (Monday to Sunday);
--   an "after" photo:    when on, the car wash is asked for a photo of the vehicle showing its plate when they tap Done
--                        (optional for the car wash: they can still tap Done without one; the statement shows which have one).
-- Money: the price is set aside from the balance when the pass is bought, taken when the car wash taps Done, and given
-- back if the pass is cancelled or not used in time (the existing business booking trigger does this). If staff refund a
-- pass after it was done (the driver said it was not washed), the money is put back with an adjustment.

alter table public.business_jobs drop constraint business_jobs_kind_check;
alter table public.business_jobs add constraint business_jobs_kind_check check (kind = any (array['Valet','Alloy wheels','MOT','Recovery','EV charging',
  'Bodywork','Mechanic','Auto electrics','Tyres','Car wash']));

alter table public.business_accounts add column if not exists wash jsonb not null default '{}'::jsonb;
alter table public.business_accounts drop constraint if exists business_accounts_wash_check;
alter table public.business_accounts add constraint business_accounts_wash_check check (jsonb_typeof(wash) = 'object' and pg_column_size(wash) <= 400);

-- "after" photos taken by the car wash (small JPEGs, made on the phone before upload). Read only through the functions below.
create table if not exists public.wash_photos (
  booking_id uuid primary key references public.bookings(id) on delete cascade,
  partner_id uuid not null,
  img text not null check (length(img) <= 400000 and img ~ '^data:image/jpeg;base64,[A-Za-z0-9+/=]+$'),
  taken_at timestamptz not null default now());
alter table public.wash_photos enable row level security;
revoke all on public.wash_photos from public, anon, authenticated;

-- services lists: allow "Car wash"
do $$ declare f text; d text;
  o text := '''Auto electrics'',''Tyres'')'; n text := '''Auto electrics'',''Tyres'',''Car wash'')';
begin
  foreach f in array array['public.biz_settings_save(uuid,jsonb)', 'public.biz_vehicle_save(uuid,jsonb)'] loop
    d := pg_get_functiondef(f::regprocedure);
    if position('''Car wash''' in d) > 0 then continue; end if;
    if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception '% anchor not found once', f; end if;
    execute replace(d, o, n);
  end loop;
end $$;

-- biz_state: the account's car wash rules
do $$ declare d text := pg_get_functiondef('public.biz_state(uuid)'::regprocedure);
  o text := '''low_balance'', a.low_balance,'; n text := '''low_balance'', a.low_balance, ''wash'', a.wash,';
begin
  if position('''wash'', a.wash' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'biz_state anchor not found once'; end if;
  execute replace(d, o, n);
end $$;

-- statement: wash name, when it was done and whether there is a photo
do $$ declare d text := pg_get_functiondef('public.biz_statement(uuid,date)'::regprocedure);
  o text := '''booking'', upper(left(b.id::text, 8)),';
  n text := '''booking'', upper(left(b.id::text, 8)), ''wash'', case when j.kind = ''Car wash'' then b.service end, ''done_at'', case when j.kind = ''Car wash'' then b.details->>''done_at'' end, ''photo'', exists (select 1 from public.wash_photos w where w.booking_id = b.id),';
begin
  if position('wash_photos' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'biz_statement anchor not found once'; end if;
  execute replace(d, o, n);
end $$;

-- the washes an account may buy at one car wash for one size of vehicle: [{i, n, p}]
create or replace function private.biz_wash_allowed(p_rates jsonb, p_size int, p_rule jsonb) returns jsonb
language sql immutable set search_path = '' as $$
  with w as (select (o - 1)::int i, left(coalesce(nullif(btrim(x->>'n'), ''), 'Car wash'), 40) n, round((x->'p'->>p_size)::numeric, 2) p
             from jsonb_array_elements(case when jsonb_typeof(p_rates->'w') = 'array' then p_rates->'w' else '[]'::jsonb end) with ordinality t(x, o)
             where o <= 10 and p_size between 0 and 3 and (x->'p'->>p_size) ~ '^[0-9]+(\.[0-9]+)?$'),
       ok as (select * from w where p > 0 and p <= 500
              and (coalesce(p_rule->>'rule', 'any') <> 'max' or p <= coalesce((p_rule->>'max')::numeric, 0))
              and (coalesce(p_rule->>'rule', 'any') <> 'cheapest' or p = (select min(p) from w where p > 0)))
  select coalesce(jsonb_agg(jsonb_build_object('i', i, 'n', n, 'p', p) order by p, i), '[]'::jsonb) from ok $$;

-- a 4-digit code not in use at that car wash in the last 3 days
create or replace function private.wash_code(p_partner uuid) returns text
language plpgsql volatile security definer set search_path = '' as $$
declare code text; n int := 0;
begin
  loop
    code := lpad((floor(random() * 10000))::int::text, 4, '0');
    exit when code !~ '^(0000|1111|1234|9999)$' and not exists (select 1 from public.bookings b where b.partner_id = p_partner and b.kind = 'Car wash'
      and b.details->>'code' = code and b.made_at > now() - interval '3 days');
    n := n + 1; if n > 60 then raise exception 'try_again'; end if;
  end loop;
  return code;
end $$;

-- admins: the account's car wash rules
create or replace function public.biz_wash_settings_save(p_account uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r text := private.biz_need(p_account, 'admin'); w jsonb; rule text := coalesce(p->>'rule', 'any'); mx numeric; wk int;
begin
  if rule not in ('any', 'cheapest', 'max') then raise exception 'bad_rule'; end if;
  if rule = 'max' then
    mx := round(nullif(p->>'max', '')::numeric, 2);
    if mx is null or mx < 1 or mx > 500 then raise exception 'bad_max'; end if;
  end if;
  wk := nullif(p->>'weekly', '')::int;
  if wk is not null and wk not between 1 and 14 then raise exception 'bad_weekly'; end if;
  w := jsonb_strip_nulls(jsonb_build_object('rule', rule, 'max', mx, 'weekly', wk, 'photo', coalesce((p->>'photo')::boolean, false)));
  update public.business_accounts set wash = w where id = p_account;
  perform private.biz_log(p_account, 'wash_settings_changed', w);
  return w;
end $$;

-- bookers: car washes near a place, with the washes this van may have and their prices
create or replace function public.biz_wash_sites(p_account uuid, p_vehicle uuid, p_lat double precision, p_lng double precision) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare r text := private.biz_need(p_account, 'booker'); a public.business_accounts; v public.business_vehicles;
begin
  if not (p_lat between 49 and 61 and p_lng between -9 and 2) then raise exception 'bad_place'; end if;
  select * into a from public.business_accounts where id = p_account;
  select * into v from public.business_vehicles where id = p_vehicle and account_id = p_account and active;
  if not found then raise exception 'bad_vehicle'; end if;
  return (select coalesce(jsonb_agg(x order by (x->>'miles')::numeric), '[]'::jsonb) from (
    select jsonb_build_object('id', g.id, 'name', g.name, 'town', g.town, 'miles', round(q.miles::numeric, 1),
      'site', nullif(left(btrim(coalesce(g.details->>'siteAddr', '')), 200), ''), 'siteLoc', private.mc_loc(g.details->'siteLoc'),
      'hours', g.details->'hours', 'washes', private.biz_wash_allowed(g.rates, v.size, a.wash)) x
    from public.partners g,
      lateral (select coalesce((g.details->'siteLoc'->>'lat')::float8, (g.details->'area'->>'lat')::float8, g.base_lat) lat,
                      coalesce((g.details->'siteLoc'->>'lng')::float8, (g.details->'area'->>'lng')::float8, g.base_lng) lng) l,
      lateral (select 3958.8 * 2 * asin(sqrt(power(sin(radians((l.lat - p_lat) / 2)), 2) +
         cos(radians(p_lat)) * cos(radians(l.lat)) * power(sin(radians((l.lng - p_lng) / 2)), 2))) * 1.2 miles) q
    where g.status = 'approved' and g.role = 'carwash' and l.lat is not null and q.miles <= 25
      and jsonb_array_length(private.biz_wash_allowed(g.rates, v.size, a.wash)) > 0
    order by q.miles limit 20) s);
end $$;

-- bookers: buy a wash pass for a fleet van, paid from the balance. p: {vehicle_id, partner, wash, idem, po, note}
create or replace function public.biz_wash_buy(p_account uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare uid uuid := (select auth.uid()); r text := private.biz_need(p_account, 'booker'); a public.business_accounts; me public.business_members;
  v public.business_vehicles; g public.partners; j public.business_jobs; w jsonb; price numeric; wi int := (p->>'wash')::int;
  v_idem text := left(btrim(coalesce(p->>'idem', '')), 80); code text; bid uuid; vu timestamptz := private.wash_valid_until(now());
  szn text; svc text; site text; wk0 timestamptz; n int; bal record; today date := (now() at time zone 'Europe/London')::date;
begin
  if length(v_idem) < 8 then raise exception 'bad_request'; end if;
  if private.signup_mode() then raise exception 'not_open'; end if;
  select * into a from public.business_accounts where id = p_account for update;
  select * into j from public.business_jobs where account_id = p_account and business_jobs.idem = v_idem;
  if found then return jsonb_build_object('job', j.id, 'ref', j.ref, 'again', true); end if;
  select * into me from public.business_members where account_id = p_account and user_id = uid and status = 'active';
  if a.status <> 'approved' then raise exception 'account_not_approved'; end if;
  if a.frozen then raise exception 'account_frozen'; end if;
  if not ('Car wash' = any(a.services)) then raise exception 'service_not_allowed'; end if;
  select * into v from public.business_vehicles where id = (p->>'vehicle_id')::uuid and account_id = p_account and active;
  if not found then raise exception 'bad_vehicle'; end if;
  if v.services is not null and not ('Car wash' = any(v.services)) then raise exception 'vehicle_service_not_allowed'; end if;
  select * into g from public.partners where id = (p->>'partner')::uuid and status = 'approved' and role = 'carwash';
  if not found then raise exception 'partner_unavailable'; end if;
  select x into w from jsonb_array_elements(private.biz_wash_allowed(g.rates, v.size, a.wash)) x where (x->>'i')::int = wi;
  if w is null then raise exception 'wash_not_allowed'; end if;
  price := (w->>'p')::numeric;
  -- one unused pass per van at a time, and the weekly limit (Monday to Sunday)
  if exists (select 1 from public.business_jobs bj join public.bookings b on b.id = bj.booking_id
             where bj.vehicle_id = v.id and bj.kind = 'Car wash' and b.status = 'confirmed') then raise exception 'van_has_pass'; end if;
  wk0 := ((today - (extract(isodow from today)::int - 1))::timestamp at time zone 'Europe/London');
  select count(*) into n from public.business_jobs bj left join public.bookings b on b.id = bj.booking_id
    where bj.vehicle_id = v.id and bj.kind = 'Car wash' and bj.status = 'booked' and coalesce(b.status, '') <> 'cancelled' and bj.created_at >= wk0;
  if (a.wash->>'weekly') is not null and n >= (a.wash->>'weekly')::int then raise exception 'weekly_limit'; end if;
  if (select count(*) from public.business_jobs where booked_by = uid and account_id = p_account and created_at > now() - interval '1 hour') >= private.biz_setting('max_per_hour', 15)
    then raise exception 'too_many'; end if;
  if a.monthly_cap is not null and private.biz_month_spend(p_account) + price > a.monthly_cap then raise exception 'over_monthly_cap'; end if;
  if me.monthly_limit is not null and private.biz_month_spend(p_account, uid) + price > me.monthly_limit then raise exception 'over_your_limit'; end if;

  insert into public.business_jobs (account_id, kind, vehicle_id, reg, params, price, fee, total, pay_method, status, booked_by, po, note, idem)
  values (p_account, 'Car wash', v.id, v.reg, jsonb_build_object('partner', g.id, 'day', today, 'wash', wi), price, 0, price, 'wallet', 'booked', uid,
    nullif(left(btrim(coalesce(p->>'po', '')), 40), ''), nullif(left(btrim(coalesce(p->>'note', '')), 500), ''), v_idem)
  returning * into j;
  perform private.biz_move(p_account, 'hold', price, j.id, null, null, j.ref || ' Car wash ' || v.reg, uid);

  code := private.wash_code(g.id);
  szn := (array['Small car','Medium car','Large car or 4x4','Van'])[v.size + 1];
  svc := left((w->>'n') || ' (' || szn || ')', 200);
  site := nullif(left(btrim(coalesce(g.details->>'siteAddr', '')), 200), '');
  insert into public.bookings (customer_id, kind, service, summary, vehicle, status, made_at, partner_id, partner_name,
    price_total, our_share, partner_payout, paid, slot_day, details)
  values (uid, 'Car wash', svc,
    'Wash pass: ' || svc || ' at ' || g.name || coalesce(', ' || site, '') || ' for ' || v.reg || '. Valid until ' ||
      to_char(vu at time zone 'Europe/London' - interval '1 minute', 'FMDay FMDD FMMonth') || ' (end of the day). Business account: ' || a.name ||
      coalesce(', PO ' || j.po, '') || '. Paid from the business account: £' || to_char(price, 'FM99990.00') || '.',
    jsonb_strip_nulls(jsonb_build_object('reg', v.reg, 'make', v.make, 'model', v.model, 'colour', v.colour)), 'confirmed', now(), g.id, g.name,
    price, round(price * 0.12, 2), price - round(price * 0.12, 2), true, null,
    jsonb_strip_nulls(jsonb_build_object('wi', wi, 'wash', w->>'n', 'size', v.size, 'size_name', szn, 'reg', v.reg, 'code', code, 'valid_until', vu,
      'site', site, 'siteLoc', private.mc_loc(g.details->'siteLoc'), 'photo_wanted', case when coalesce((a.wash->>'photo')::boolean, false) then true end,
      'biz', jsonb_strip_nulls(jsonb_build_object('account', a.id, 'account_ref', a.ref, 'name', a.name, 'job', j.ref, 'po', j.po, 'pay', 'wallet')))))
  returning id into bid;
  update public.business_jobs set booking_id = bid where id = j.id;
  perform private.biz_log(p_account, 'booked', jsonb_build_object('job', j.ref, 'kind', 'Car wash', 'reg', v.reg, 'total', price, 'partner', g.name, 'day', today), uid);

  select * into bal from private.biz_balance(p_account);
  if bal.available < a.low_balance and not exists (select 1 from public.notifications nn
       where nn.ref like 'bizlow:' || p_account || ':%' and nn.created_at > now() - interval '24 hours') then
    perform private.biz_mail_admins(p_account, 'Low balance on your business account: ' || private.biz_money(bal.available),
      'Your business account balance is down to ' || private.biz_money(bal.available) || ' (your warning level is ' || private.biz_money(a.low_balance) ||
      E').\n\nTop up on the Business account page so bookings and wash passes are not stopped.', 'bizlow:' || p_account || ':' || to_char(now(),'YYYYMMDD'), true);
  end if;
  return jsonb_build_object('job', j.id, 'ref', j.ref, 'id', bid, 'code', code, 'reg', v.reg, 'valid_until', vu, 'price', price,
    'partner', g.name, 'site', site, 'wash', w->>'n');
end $$;

-- the account's wash passes (last 60 days). Bookers see their own; codes only for people who can book.
create or replace function public.biz_wash_passes(p_account uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare r text := private.biz_need(p_account, 'viewer'); uid uuid := (select auth.uid());
begin
  return (select coalesce(jsonb_agg(x order by x->>'made_at' desc), '[]'::jsonb) from (
    select jsonb_build_object('job', j.id, 'ref', j.ref, 'reg', j.reg, 'partner', b.partner_name, 'site', b.details->>'site', 'siteLoc', b.details->'siteLoc',
      'wash', b.details->>'wash', 'price', j.total, 'status', b.status, 'made_at', b.made_at, 'valid_until', b.details->>'valid_until',
      'code', case when b.status = 'confirmed' and private.biz_rank(r) >= 2 then b.details->>'code' end,
      'done_at', b.details->>'done_at', 'ok', b.details->'ok', 'cancel_reason', b.cancel_reason, 'po', j.po, 'mine', j.booked_by = uid,
      'by', (select coalesce(m.name, m.email) from public.business_members m where m.account_id = p_account and m.user_id = j.booked_by limit 1),
      'photo_wanted', coalesce((b.details->>'photo_wanted')::boolean, false),
      'photo', exists (select 1 from public.wash_photos ph where ph.booking_id = b.id)) x
    from public.business_jobs j join public.bookings b on b.id = j.booking_id
    where j.account_id = p_account and j.kind = 'Car wash' and j.created_at > now() - interval '60 days' and (r <> 'booker' or j.booked_by = uid)
    order by j.created_at desc limit 300) s);
end $$;

-- the "after" photo of one pass
create or replace function public.biz_wash_photo(p_account uuid, p_job uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
declare r text := private.biz_need(p_account, 'viewer');
begin
  return (select ph.img from public.business_jobs j join public.wash_photos ph on ph.booking_id = j.booking_id
          where j.id = p_job and j.account_id = p_account and (r <> 'booker' or j.booked_by = (select auth.uid())));
end $$;

-- cancel an unused pass: the money goes back to the balance (business booking trigger)
create or replace function public.biz_wash_cancel(p_account uuid, p_job uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r text := private.biz_need(p_account, 'booker'); j public.business_jobs; b public.bookings;
begin
  perform 1 from public.business_accounts where id = p_account for update;
  select * into j from public.business_jobs where id = p_job and account_id = p_account and kind = 'Car wash' for update;
  if not found then raise exception 'not_found'; end if;
  if r = 'booker' and j.booked_by <> (select auth.uid()) then raise exception 'not_allowed'; end if;
  select * into b from public.bookings where id = j.booking_id for update;
  if b.status = 'done' then raise exception 'used'; end if;
  if b.status <> 'confirmed' then raise exception 'already_cancelled'; end if;
  perform private.wash_cancel(b.id, 'Cancelled by the business before it was used', (select auth.uid()));
  return jsonb_build_object('status', 'cancelled', 'back', j.total);
end $$;

-- a pass refunded after it was done (staff: the driver did not get their wash): a business pass gets its money back too.
create or replace function private.wash_cancel(p_id uuid, p_reason text, p_by uuid) returns numeric
language plpgsql security definer set search_path = '' as $$
declare b public.bookings; amt numeric; j public.business_jobs;
begin
  select * into b from public.bookings where id = p_id and kind = 'Car wash' for update;
  if not found then raise exception 'not_found'; end if;
  amt := case when b.paid and b.payment_ref is not null then b.price_total else 0 end;
  update public.bookings set status = 'cancelled', cancelled_at = now(), cancelled_by = p_by, cancel_reason = left(p_reason, 300),
    partner_payout = 0, our_share = 0, refund_amount = nullif(amt, 0), refund_status = case when amt > 0 then 'due' end
    where id = b.id;
  -- business pass: the trigger has given the money back if it was only set aside; if it had been taken (done), put it back here
  if b.details ? 'biz' then
    select * into j from public.business_jobs where booking_id = b.id;
    if found and j.pay_method = 'wallet'
       and exists (select 1 from public.business_ledger l where l.job_id = j.id and l.kind = 'take')
       and not exists (select 1 from public.business_ledger l where l.job_id = j.id and l.kind = 'adjust' and l.d_available > 0) then
      perform private.biz_move(j.account_id, 'adjust_in', j.total, j.id, null, b.id, j.ref || ' refunded: ' || left(p_reason, 120), p_by);
      update public.bookings set refund_status = 'refunded' where id = b.id;
      perform private.biz_mail_admins(j.account_id, 'Wash pass refunded: ' || j.reg,
        'The wash pass ' || j.ref || ' for ' || j.reg || ' at ' || coalesce(b.partner_name, 'the car wash') || ' has been refunded. Reason: ' || p_reason ||
        E'.\n' || private.biz_money(j.total) || ' is back in your business account balance.', 'bizwashrf:' || j.id);
    end if;
  end if;
  return amt;
end $$;

-- car wash: tap Done, with an optional "after" photo (the pass works once)
drop function if exists public.redeem_wash_pass(uuid);
create or replace function public.redeem_wash_pass(p_id uuid, p_photo text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare uid uuid := (select auth.uid()); b public.bookings; now_ timestamptz := now();
begin
  if not exists (select 1 from public.partners where id = uid and role = 'carwash' and status = 'approved') then raise exception 'not_partner'; end if;
  select * into b from public.bookings where id = p_id and partner_id = uid and kind = 'Car wash' for update;
  if not found then raise exception 'not_found'; end if;
  if b.status = 'done' then raise exception 'used'; end if;
  if b.status <> 'confirmed' or not b.paid then raise exception 'cancelled'; end if;
  if (b.details->>'valid_until')::timestamptz <= now_ then raise exception 'expired'; end if;
  if p_photo is not null then
    if length(p_photo) > 400000 or p_photo !~ '^data:image/jpeg;base64,[A-Za-z0-9+/=]+$' then raise exception 'bad_photo'; end if;
    insert into public.wash_photos (booking_id, partner_id, img) values (b.id, uid, p_photo)
      on conflict (booking_id) do update set img = excluded.img, taken_at = now();
  end if;
  update public.bookings set status = 'done', slot_day = (now_ at time zone 'Europe/London')::date,
    details = details || jsonb_build_object('done_at', now_)
    where id = b.id;
  return jsonb_build_object('done_at', now_, 'photo', p_photo is not null);
end $$;

-- car wash: add the photo just after tapping Done (within 2 hours)
create or replace function public.wash_pass_photo(p_id uuid, p_photo text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare uid uuid := (select auth.uid()); b public.bookings;
begin
  select * into b from public.bookings where id = p_id and partner_id = uid and kind = 'Car wash' and status = 'done';
  if not found then raise exception 'not_found'; end if;
  if (b.details->>'done_at')::timestamptz < now() - interval '2 hours' then raise exception 'too_late'; end if;
  if p_photo is null or length(p_photo) > 400000 or p_photo !~ '^data:image/jpeg;base64,[A-Za-z0-9+/=]+$' then raise exception 'bad_photo'; end if;
  insert into public.wash_photos (booking_id, partner_id, img) values (b.id, uid, p_photo)
    on conflict (booking_id) do update set img = excluded.img, taken_at = now();
  return jsonb_build_object('ok', true);
end $$;

-- the kiosk list: also says when the fleet asked for a photo, and whether one was taken
create or replace function public.my_wash_passes() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare uid uuid := (select auth.uid()); today date := (now() at time zone 'Europe/London')::date;
begin
  if not exists (select 1 from public.partners where id = uid and role = 'carwash') then raise exception 'not_partner'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'code', b.details->>'code', 'reg', b.details->>'reg',
      'wash', b.details->>'wash', 'size', b.details->>'size_name', 'price', b.price_total, 'paid_at', b.made_at,
      'valid_until', b.details->>'valid_until', 'done_at', case when b.status = 'done' then b.details->>'done_at' end,
      'fleet', b.details->'biz'->>'name', 'photo_wanted', coalesce((b.details->>'photo_wanted')::boolean, false),
      'photo', exists (select 1 from public.wash_photos ph where ph.booking_id = b.id)) order by b.made_at), '[]'::jsonb)
    from public.bookings b
    where b.partner_id = uid and b.kind = 'Car wash' and b.paid
      and ((b.status = 'confirmed' and (b.details->>'valid_until')::timestamptz > now())
        or (b.status = 'done' and b.slot_day = today)));
end $$;

revoke all on function private.biz_wash_allowed(jsonb, int, jsonb), private.wash_code(uuid), private.wash_cancel(uuid, text, uuid) from public, anon, authenticated;
revoke all on function public.biz_wash_settings_save(uuid, jsonb), public.biz_wash_sites(uuid, uuid, double precision, double precision), public.biz_wash_buy(uuid, jsonb),
  public.biz_wash_passes(uuid), public.biz_wash_photo(uuid, uuid), public.biz_wash_cancel(uuid, uuid), public.redeem_wash_pass(uuid, text),
  public.wash_pass_photo(uuid, text), public.my_wash_passes() from public, anon;
grant execute on function public.biz_wash_settings_save(uuid, jsonb), public.biz_wash_sites(uuid, uuid, double precision, double precision), public.biz_wash_buy(uuid, jsonb),
  public.biz_wash_passes(uuid), public.biz_wash_photo(uuid, uuid), public.biz_wash_cancel(uuid, uuid), public.redeem_wash_pass(uuid, text),
  public.wash_pass_photo(uuid, text), public.my_wash_passes() to authenticated;
