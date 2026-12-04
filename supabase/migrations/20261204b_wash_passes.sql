-- HAND CAR WASHES, STAGE 2: WASH PASSES (owner, 4 Dec 2026: "yes" to building stage 2).
-- A driver picks a car wash, a wash type and a vehicle size, pays the car wash's own price (no booking fee) and gets a
-- wash pass: a 4-digit code, a QR code and the number plate. It works once, at that car wash only, until the end of the
-- next day (UK time). A pass is a row in public.bookings with kind 'Car wash':
--   status 'confirmed' = paid, not used yet; 'done' = the car wash tapped Done; 'cancelled' = cancelled or not used.
--   details: wi (wash index), wash, size (0..3), size_name, reg, code, valid_until, site, done_at, ok/answered_at/note
--   (the driver's answer to "Did you get your wash?"), held (payout held while a "no" is looked into), flags.
-- Money: price_total = the car wash's price; our_share = 12% (10% + VAT); partner_payout = the rest. A pass is only in a
-- weekly payout once it is marked done and not held (private.week_lines), in the week it was used (slot_day = the day
-- it was marked done). Cancelled and unused passes pay nothing and the driver gets a full refund.
-- Refunds (terms section 6): cancelling an unused pass in My account, or a pass not used in time (every 15 minutes,
-- private.wash_expire), sets a refund due and asks the pay-refund function to send it back to the card straight away
-- ({auto:'wash'} with the cron key). If card payments are not switched on, the refund waits on Admin > Refunds due.
-- Sign-up mode: passes cannot be bought (not_open) until the site opens to the public.

-- the car wash's own logo (an https address from Set-up, Logo and website) on the public list, for the pass
do $$ declare d text := pg_get_viewdef('public.partner_directory'::regclass);
  o text := 'END) AS info';
  n text := E'END, ''logo'', CASE WHEN ((role = ''carwash''::text) AND ((details ->> ''logoUrl''::text) ~ ''^https://[^\\s"<>]+$''::text) AND (length((details ->> ''logoUrl''::text)) <= 500)) THEN (details -> ''logoUrl''::text) ELSE NULL::jsonb END) AS info';
begin
  if position('''logo''' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'partner_directory: anchor not found once'; end if;
  execute 'create or replace view public.partner_directory as ' || replace(d, o, n);
end $$;

-- end of the day after the pass was bought, UK time
create or replace function private.wash_valid_until(p_at timestamptz) returns timestamptz
language sql immutable set search_path = '' as $$
  select (((p_at at time zone 'Europe/London')::date + 2)::timestamp at time zone 'Europe/London') $$;

create or replace function private.wash_reg(p text) returns text
language sql immutable set search_path = '' as $$
  select nullif(upper(regexp_replace(coalesce(p, ''), '[^A-Za-z0-9]', '', 'g')), '') $$;

-- driver: buy a wash pass
create or replace function public.buy_wash_pass(p_partner uuid, p_wash int, p_size int, p_reg text, p_ref text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare uid uuid := (select auth.uid()); g public.partners; w jsonb; price numeric; reg text := private.wash_reg(p_reg);
  code text; n int := 0; bid uuid; pref text; vu timestamptz := private.wash_valid_until(now());
  szn text := (array['Small car','Medium car','Large car or 4x4','Van'])[p_size + 1]; svc text; site text;
begin
  if uid is null or not exists (select 1 from public.profiles where id = uid) then raise exception 'not_customer'; end if;
  if private.signup_mode() then raise exception 'not_open'; end if;
  select * into g from public.partners where id = p_partner and status = 'approved' and role = 'carwash';
  if not found then raise exception 'partner_unavailable'; end if;
  if reg is null or length(reg) not between 2 and 8 then raise exception 'bad_reg'; end if;
  if szn is null then raise exception 'bad_size'; end if;
  w := g.rates->'w'->p_wash;
  if w is null or p_wash < 0 or p_wash > 9 then raise exception 'bad_wash'; end if;
  price := round((w->'p'->>p_size)::numeric, 2);
  if price is null or price <= 0 or price > 500 then raise exception 'not_offered'; end if;
  if (select count(*) from public.bookings where customer_id = uid and kind = 'Car wash' and status = 'confirmed') >= 6 then raise exception 'too_many'; end if;
  loop
    code := lpad((floor(random() * 10000))::int::text, 4, '0');
    exit when code !~ '^(0000|1111|1234|9999)$' and not exists (select 1 from public.bookings b where b.partner_id = g.id and b.kind = 'Car wash'
      and b.details->>'code' = code and b.made_at > now() - interval '3 days');
    n := n + 1; if n > 60 then raise exception 'try_again'; end if;
  end loop;
  svc := left(coalesce(nullif(btrim(w->>'n'), ''), 'Car wash') || ' (' || szn || ')', 200);
  site := nullif(left(btrim(coalesce(g.details->>'siteAddr', '')), 200), '');
  pref := private.pay_booking(uid, p_ref, price, 'Car wash with ' || g.name);
  insert into public.bookings (customer_id, kind, service, summary, vehicle, status, made_at, partner_id, partner_name,
    price_total, our_share, partner_payout, paid, slot_day, details, payment_ref)
  values (uid, 'Car wash', svc,
    'Wash pass: ' || svc || ' at ' || g.name || coalesce(', ' || site, '') || ' for ' || reg || '. Valid until ' ||
      to_char(vu at time zone 'Europe/London' - interval '1 minute', 'FMDay FMDD FMMonth') || ' (end of the day). Price £' || to_char(price, 'FM99990.00') || '.',
    jsonb_build_object('reg', reg), 'confirmed', now(), g.id, g.name, price, round(price * 0.12, 2), price - round(price * 0.12, 2),
    pref is not null, null,
    jsonb_strip_nulls(jsonb_build_object('wi', p_wash, 'wash', left(coalesce(nullif(btrim(w->>'n'), ''), 'Car wash'), 40), 'size', p_size, 'size_name', szn,
      'reg', reg, 'code', code, 'valid_until', vu, 'site', site, 'siteLoc', private.mc_loc(g.details->'siteLoc'))), pref)
  returning id into bid;
  return jsonb_build_object('id', bid, 'code', code, 'valid_until', vu, 'price', price, 'paid', pref is not null);
end $$;

-- driver: my wash passes (last 60 days)
create or replace function public.my_wash_passes_customer() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'partner', b.partner_name, 'partner_id', b.partner_id,
      'site', b.details->>'site', 'siteLoc', b.details->'siteLoc', 'phone', g.phone,
      'logo', case when g.details->>'logoUrl' ~ '^https://[^\s"<>]+$' and length(g.details->>'logoUrl') <= 500 then g.details->>'logoUrl' end,
      'code', case when b.status = 'confirmed' then b.details->>'code' end, 'reg', b.details->>'reg', 'wash', b.details->>'wash',
      'size', b.details->>'size_name', 'price', b.price_total, 'status', b.status, 'made_at', b.made_at,
      'valid_until', b.details->>'valid_until', 'done_at', b.details->>'done_at', 'ok', b.details->'ok', 'cancel_reason', b.cancel_reason,
      'refund_amount', b.refund_amount, 'refund_status', b.refund_status) order by b.made_at desc), '[]'::jsonb)
  from public.bookings b left join public.partners g on g.id = b.partner_id
  where b.customer_id = (select auth.uid()) and b.kind = 'Car wash' and b.made_at > now() - interval '60 days' $$;

-- car wash: today's passes for the kiosk screen (unused and still valid, and those done today)
create or replace function public.my_wash_passes() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare uid uuid := (select auth.uid()); today date := (now() at time zone 'Europe/London')::date;
begin
  if not exists (select 1 from public.partners where id = uid and role = 'carwash') then raise exception 'not_partner'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'code', b.details->>'code', 'reg', b.details->>'reg',
      'wash', b.details->>'wash', 'size', b.details->>'size_name', 'price', b.price_total, 'paid_at', b.made_at,
      'valid_until', b.details->>'valid_until', 'done_at', case when b.status = 'done' then b.details->>'done_at' end,
      'fleet', b.details->'biz'->>'name') order by b.made_at), '[]'::jsonb)
    from public.bookings b
    where b.partner_id = uid and b.kind = 'Car wash' and b.paid
      and ((b.status = 'confirmed' and (b.details->>'valid_until')::timestamptz > now())
        or (b.status = 'done' and b.slot_day = today)));
end $$;

-- car wash: tap Done (the pass works once)
create or replace function public.redeem_wash_pass(p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare uid uuid := (select auth.uid()); b public.bookings; now_ timestamptz := now();
begin
  if not exists (select 1 from public.partners where id = uid and role = 'carwash' and status = 'approved') then raise exception 'not_partner'; end if;
  select * into b from public.bookings where id = p_id and partner_id = uid and kind = 'Car wash' for update;
  if not found then raise exception 'not_found'; end if;
  if b.status = 'done' then raise exception 'used'; end if;
  if b.status <> 'confirmed' or not b.paid then raise exception 'cancelled'; end if;
  if (b.details->>'valid_until')::timestamptz <= now_ then raise exception 'expired'; end if;
  update public.bookings set status = 'done', slot_day = (now_ at time zone 'Europe/London')::date,
    details = details || jsonb_build_object('done_at', now_)
    where id = b.id;
  return jsonb_build_object('done_at', now_);
end $$;

-- ask the pay-refund function to send wash pass refunds back to the card (only when card payments are on)
create or replace function private.kick_wash_refunds() returns void
language plpgsql security definer set search_path = '' as $$
declare k text;
begin
  if not exists (select 1 from public.bookings where kind = 'Car wash' and refund_status = 'due' and payment_ref is not null) then return; end if;
  select decrypted_secret into k from vault.decrypted_secrets where name = 'notify_cron_secret';
  if k is null then return; end if;
  perform net.http_post(url := 'https://hctboldpuyztugpwexdy.supabase.co/functions/v1/pay-refund',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-cron-key', k),
    body := '{"auto":"wash"}'::jsonb, timeout_milliseconds := 60000);
exception when others then raise warning 'wash refund kick failed: %', sqlerrm;
end $$;

-- cancel one pass with a full refund (shared by the driver's cancel, the expiry job and staff)
create or replace function private.wash_cancel(p_id uuid, p_reason text, p_by uuid) returns numeric
language plpgsql security definer set search_path = '' as $$
declare b public.bookings; amt numeric;
begin
  select * into b from public.bookings where id = p_id and kind = 'Car wash' for update;
  if not found then raise exception 'not_found'; end if;
  amt := case when b.paid and b.payment_ref is not null then b.price_total else 0 end;
  update public.bookings set status = 'cancelled', cancelled_at = now(), cancelled_by = p_by, cancel_reason = left(p_reason, 300),
    partner_payout = 0, our_share = 0, refund_amount = nullif(amt, 0), refund_status = case when amt > 0 then 'due' end
    where id = b.id;
  return amt;
end $$;

-- driver: cancel an unused pass, full refund
create or replace function public.cancel_wash_pass(p_booking uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare uid uuid := (select auth.uid()); b public.bookings; amt numeric;
begin
  select * into b from public.bookings where id = p_booking and customer_id = uid and kind = 'Car wash' for update;
  if not found then raise exception 'not_found'; end if;
  if b.status = 'done' then raise exception 'used'; end if;
  if b.status <> 'confirmed' then raise exception 'already_cancelled'; end if;
  amt := private.wash_cancel(b.id, 'Cancelled by the driver before it was used', uid);
  perform private.kick_wash_refunds();
  return jsonb_build_object('refund', amt);
end $$;

-- every 15 minutes: passes not used in time are cancelled and refunded in full
create or replace function private.wash_expire() returns integer
language plpgsql security definer set search_path = '' as $$
declare r record; n int := 0;
begin
  for r in select id from public.bookings where kind = 'Car wash' and status = 'confirmed'
             and (details->>'valid_until')::timestamptz <= now() for update skip locked loop
    perform private.wash_cancel(r.id, 'Not used in time: refunded automatically', null);
    n := n + 1;
  end loop;
  perform private.kick_wash_refunds();
  return n;
end $$;

-- driver: "Did you get your wash?" A no holds the car wash's payout for that pass and tells our team.
create or replace function public.wash_pass_answer(p_booking uuid, p_ok boolean, p_note text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare uid uuid := (select auth.uid()); b public.bookings; note text := nullif(left(btrim(coalesce(p_note, '')), 600), '');
begin
  select * into b from public.bookings where id = p_booking and customer_id = uid and kind = 'Car wash' for update;
  if not found then raise exception 'not_found'; end if;
  if b.status <> 'done' then raise exception 'not_done'; end if;
  if b.details ? 'ok' then raise exception 'already_answered'; end if;
  if (b.details->>'done_at')::timestamptz < now() - interval '48 hours' and not p_ok then raise exception 'too_late'; end if;
  update public.bookings set details = details || jsonb_strip_nulls(jsonb_build_object('ok', p_ok, 'answered_at', now(), 'note', note,
      'held', case when not p_ok then true end)) where id = b.id;
  if not p_ok then
    insert into public.support_messages (from_role, body) values ('user', left(
      'WASH PASS: I did not get my wash. Pass ' || upper(left(b.id::text, 8)) || ', ' || coalesce(b.service, 'car wash') || ' at ' ||
      coalesce(b.partner_name, 'the car wash') || ' for ' || coalesce(b.details->>'reg', 'my car') || ', marked done ' ||
      to_char((b.details->>'done_at')::timestamptz at time zone 'Europe/London', 'FMDD FMMon at HH24:MI') || '.' ||
      coalesce(' What happened: ' || note, ''), 2000));
  end if;
  return jsonb_build_object('ok', p_ok);
end $$;

-- weekly payouts: a wash pass counts only once it is done and not held
do $$ declare d text := pg_get_functiondef('private.week_lines(uuid,date)'::regprocedure);
  o text := E'    and (b.status <> ''cancelled'' or (upper(coalesce(b.kind,'''')) <> ''MOT'' and b.partner_payout > 0))';
  n text := E'    and (b.status <> ''cancelled'' or (upper(coalesce(b.kind,'''')) <> ''MOT'' and b.partner_payout > 0))\n    and (b.kind is distinct from ''Car wash'' or (b.status = ''done'' and not coalesce((b.details->>''held'')::boolean, false)))';
begin
  if position('Car wash' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'week_lines: anchor not found once'; end if;
  execute replace(d, o, n);
end $$;

-- the refund function, run by the database (no member of staff): a wash pass refund that is due
create or replace function public.pay_srv_wash_refunds_due() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(id order by cancelled_at), '[]'::jsonb) from (select id, cancelled_at from public.bookings
    where kind = 'Car wash' and refund_status = 'due' and coalesce(refund_amount, 0) > 0 and payment_ref is not null
    order by cancelled_at limit 50) x $$;

create or replace function public.pay_srv_refund_wash_hold(p_booking uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare b public.bookings; pay public.payments; amt numeric;
begin
  select * into b from public.bookings where id = p_booking and kind = 'Car wash' for update;
  if not found then raise exception 'booking_not_found'; end if;
  amt := round(coalesce(b.refund_amount, 0), 2);
  if b.refund_status is distinct from 'due' or amt <= 0 or amt > b.price_total then raise exception 'nothing_due'; end if;
  select * into pay from public.payments where ref = upper(btrim(coalesce(b.payment_ref, ''))) and user_id = b.customer_id for update;
  if not found then raise exception 'no_card_payment'; end if;
  if pay.status <> 'paid' or pay.stripe_pi is null then raise exception 'payment_not_paid'; end if;
  if pay.spent - pay.refunded < amt then raise exception 'refund_too_big'; end if;
  update public.payments set refunded = refunded + amt,
    used_for = left(concat_ws('; ', nullif(used_for, ''), 'Refunded ' || amt || ' (wash pass)'), 400) where id = pay.id;
  insert into public.payment_uses (payment_id, amount, what) values (pay.id, amt, left('Refunded to the card: wash pass ' || upper(left(b.id::text, 8)), 200));
  update public.bookings set refund_status = 'refunded' where id = b.id;
  return jsonb_build_object('id', pay.id, 'ref', pay.ref, 'stripe_pi', pay.stripe_pi, 'amount', amt,
    'refunded_total', pay.refunded + amt, 'livemode', pay.livemode, 'booking', b.id);
end $$;

-- staff: every wash pass since a day, with warning flags
create or replace function public.staff_wash_passes(p_from date default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare f date := coalesce(p_from, (now() at time zone 'Europe/London')::date - 14);
begin
  if not (select private.is_staff()) then raise exception 'not_staff'; end if;
  return (select coalesce(jsonb_agg(x order by x->>'made_at' desc), '[]'::jsonb) from (
    select jsonb_build_object('id', b.id, 'ref', upper(left(b.id::text, 8)), 'partner', b.partner_name, 'partner_id', b.partner_id,
      'customer', b.customer_name, 'phone', b.customer_phone, 'reg', b.details->>'reg', 'service', b.service, 'price', b.price_total,
      'status', b.status, 'paid', b.paid, 'made_at', b.made_at, 'done_at', b.details->>'done_at', 'ok', b.details->'ok', 'note', b.details->>'note',
      'held', coalesce((b.details->>'held')::boolean, false), 'cancel_reason', b.cancel_reason, 'refund_amount', b.refund_amount, 'refund_status', b.refund_status,
      'flags', to_jsonb(array_remove(array[
        case when b.details->>'ok' = 'false' then 'Driver says no wash' end,
        case when b.status = 'done' and extract(hour from (b.details->>'done_at')::timestamptz at time zone 'Europe/London') not between 6 and 21 then 'Done at night' end,
        case when b.status = 'done' and g.details->'hours' is not null and (
            not ((extract(dow from (b.details->>'done_at')::timestamptz at time zone 'Europe/London'))::int::text in (select jsonb_array_elements_text(coalesce(g.details->'hours'->'days', '[]'::jsonb))))
            or to_char((b.details->>'done_at')::timestamptz at time zone 'Europe/London', 'HH24:MI') < coalesce(g.details->'hours'->>'from', '00:00')
            or to_char((b.details->>'done_at')::timestamptz at time zone 'Europe/London', 'HH24:MI') > coalesce(g.details->'hours'->>'to', '23:59')) then 'Done outside opening hours' end,
        case when b.status = 'done' and (select count(*) from public.bookings o where o.partner_id = b.partner_id and o.kind = 'Car wash' and o.status = 'done'
            and abs(extract(epoch from (o.details->>'done_at')::timestamptz - (b.details->>'done_at')::timestamptz)) <= 120) >= 3 then 'Many marked done at once' end,
        case when (select count(*) from public.bookings o where o.partner_id = b.partner_id and o.kind = 'Car wash' and o.details->>'ok' = 'false'
            and o.made_at > now() - interval '30 days') >= 3 then 'Car wash has 3+ "no" answers in 30 days' end], null))) x
    from public.bookings b left join public.partners g on g.id = b.partner_id
    where b.kind = 'Car wash' and b.made_at >= f::timestamptz limit 1000) q(x));
end $$;

-- staff: settle a pass the driver said was not washed. 'refund' = cancel with a full refund (the car wash is not paid);
-- 'release' = the car wash is paid after all (it counts in this week's payout).
create or replace function public.staff_wash_resolve(p_booking uuid, p_action text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare b public.bookings; amt numeric := 0;
begin
  if not exists (select 1 from public.staff s where s.user_id = (select auth.uid()) and s.level = 'owner') then raise exception 'not_owner'; end if;
  select * into b from public.bookings where id = p_booking and kind = 'Car wash' for update;
  if not found then raise exception 'not_found'; end if;
  if p_action = 'refund' then
    if b.status = 'cancelled' then raise exception 'already_cancelled'; end if;
    if exists (select 1 from public.payouts p where p.partner_id = b.partner_id and p.status <> 'due' and p.lines @> jsonb_build_array(jsonb_build_object('booking_id', b.id))) then
      raise exception 'already_paid_out'; end if;
    amt := private.wash_cancel(b.id, 'Refunded: the driver did not get their wash', (select auth.uid()));
    perform private.kick_wash_refunds();
  elsif p_action = 'release' then
    if b.status <> 'done' then raise exception 'not_done'; end if;
    update public.bookings set details = (details - 'held') || jsonb_build_object('released_at', now()),
      slot_day = greatest(coalesce(slot_day, (now() at time zone 'Europe/London')::date),
        case when exists (select 1 from public.payouts p where p.partner_id = b.partner_id and p.week_start = b.slot_day - ((extract(isodow from b.slot_day)::int) - 1) and p.status <> 'due')
          then (now() at time zone 'Europe/London')::date else b.slot_day end)
      where id = b.id;
  else raise exception 'bad_action'; end if;
  return jsonb_build_object('refund', amt);
end $$;

-- emails: the pass, "Did you get your wash?" and the refund
do $$ declare d text := pg_get_functiondef('private.mail_booking()'::regprocedure);
  o text := E'  select * into g from public.partners where id = new.partner_id;\n';
  n text := E'  select * into g from public.partners where id = new.partner_id;\n'
    '  if new.kind = ''Car wash'' then\n'
    '    if tg_op = ''INSERT'' then\n'
    '      perform private.mail(cem, ''customer'', ''Your wash pass: code '' || coalesce(new.details->>''code'', ''''),\n'
    '        hi || ''Your wash pass is ready. Show it at '' || coalesce(nullif(g.name,''''), ''the car wash'') || coalesce('' ('' || nullif(new.details->>''site'','''') || '')'', '''') || E''.\\n\\n'' ||\n'
    '        ''Code: '' || coalesce(new.details->>''code'', '''') || E''\\nNumber plate: '' || coalesce(new.details->>''reg'', '''') || E''\\nWash: '' || coalesce(new.service, '''') ||\n'
    '        E''\\nValid until: the end of '' || to_char((new.details->>''valid_until'')::timestamptz at time zone ''Europe/London'' - interval ''1 minute'', ''FMDay FMDD FMMonth'') ||\n'
    '        E''\\nPaid: £'' || to_char(new.price_total, ''FM99990.00'') ||\n'
    '        E''\\n\\nThe QR code is in My account. The pass works once, at this car wash only. Not used in time? We refund you automatically. You can also cancel it in My account for a full refund until it is used.\\n\\nThe Motoring Central'',\n'
    '        ''/#account'', ''wash_pass'', null, new.id);\n'
    '    elsif new.status is distinct from old.status and new.status = ''done'' then\n'
    '      perform private.mail(cem, ''customer'', ''Did you get your wash?'',\n'
    '        hi || coalesce(nullif(g.name,''''), ''The car wash'') || '' has marked your wash pass for '' || coalesce(new.details->>''reg'', ''your car'') || E'' as done.\\n\\n'' ||\n'
    '        E''Did you get your wash? Open My account and tap Yes or No. If you did not get it, tap No within 48 hours: we hold the payment to the car wash and look into it, and you get your money back if the wash was not done.\\n\\nReference: '' || ref || E''\\n\\nThe Motoring Central'',\n'
    '        ''/#account'', ''wash_done'', null, new.id);\n'
    '    elsif new.status is distinct from old.status and new.status = ''cancelled'' then\n'
    '      perform private.mail(cem, ''customer'', ''Wash pass '' || case when coalesce(new.refund_amount,0) > 0 then ''refunded'' else ''cancelled'' end,\n'
    '        hi || ''Your wash pass for '' || coalesce(new.details->>''reg'', ''your car'') || '' at '' || coalesce(nullif(g.name,''''), ''the car wash'') || E'' has been cancelled.\\n'' ||\n'
    '        coalesce(''Reason: '' || nullif(new.cancel_reason,'''') || E''\\n'', '''') ||\n'
    '        case when coalesce(new.refund_amount,0) > 0 then ''We are refunding £'' || to_char(new.refund_amount, ''FM99990.00'') || E'' to the card you used. Banks usually take 3 to 5 working days to show it.\\n'' else '''' end ||\n'
    '        ''Reference: '' || ref || E''\\n\\nThe Motoring Central'', ''/#account'', ''wash_cancelled'', null, new.id);\n'
    '    end if;\n'
    '    return new;\n'
    '  end if;\n';
begin
  if position('Car wash' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'mail_booking: anchor not found once'; end if;
  execute replace(d, o, n);
end $$;

-- the customer's own booking list on the page leaves wash passes to their own card; nothing to change on the server.

revoke all on function private.wash_valid_until(timestamptz), private.wash_reg(text), private.kick_wash_refunds(), private.wash_cancel(uuid, text, uuid), private.wash_expire() from public, anon, authenticated;
revoke all on function public.buy_wash_pass(uuid, int, int, text, text), public.my_wash_passes_customer(), public.my_wash_passes(), public.redeem_wash_pass(uuid),
  public.cancel_wash_pass(uuid), public.wash_pass_answer(uuid, boolean, text), public.staff_wash_passes(date), public.staff_wash_resolve(uuid, text) from public, anon;
grant execute on function public.buy_wash_pass(uuid, int, int, text, text), public.my_wash_passes_customer(), public.my_wash_passes(), public.redeem_wash_pass(uuid),
  public.cancel_wash_pass(uuid), public.wash_pass_answer(uuid, boolean, text), public.staff_wash_passes(date), public.staff_wash_resolve(uuid, text) to authenticated;
revoke all on function public.pay_srv_wash_refunds_due(), public.pay_srv_refund_wash_hold(uuid) from public, anon, authenticated;
grant execute on function public.pay_srv_wash_refunds_due(), public.pay_srv_refund_wash_hold(uuid) to service_role;

select cron.schedule('wash-pass-expiry', '*/15 * * * *', 'select private.wash_expire(); select private.kick_notify()');
