-- Tyre fitters, mobile or at their own garage, bookable for real (owner, 1 Dec 2026: "build how it will work first
-- before making videos ... lets go with mobile/garage tyre fitters").
-- A driver can book straight away, at the fitter's own prices:
--   job 'punc': a puncture repair (rates.punc);
--   job 'own':  fitting and balancing tyres the driver already has, 1 to 5 tyres (rates.fit each).
-- New tyres stay a quote (the driver asks up to 3 fitters with the size from the registration; quote_jobs kind 'tyres'),
-- because tyre prices depend on the size and the make.
-- Where: details.tyreAt is 'mobile' (default), 'shop' (at the fitter's garage) or 'both'; details.siteAddr is the
-- garage address, shown to drivers who book at the garage and added to their booking.

-- the public partner list shows where a fitter works and their garage address
create or replace view public.partner_directory as
 select id, role, sub, name, town, rates,
    jsonb_build_object('svcs', details -> 'svcs', 'motOnly', details -> 'motOnly', 'aeWhere', details -> 'aeWhere',
      'bays', details -> 'bays', 'motBays', details -> 'motBays', 'radius', details -> 'radius', 'types', details -> 'types',
      'plugs', details -> 'plugs', 'kit', details -> 'kit', 'online', online_until is not null and online_until > now(),
      'founding', case when role <> 'dealer' then founder_no else null::integer end,
      'ftop', role <> 'dealer' and founder_no is not null and current_date <= coalesce((select nullif(s.value #>> '{}', '')::date
          from public.app_settings s where s.key = 'founding_top_until'), '2999-12-31'::date),
      'tyreAt', case when role = 'tyres' then coalesce(details -> 'tyreAt', '"mobile"'::jsonb) end,
      'siteAddr', case when role = 'tyres' then details -> 'siteAddr' end) as info
   from public.partners
  where status = 'approved';

create or replace function public.book_priced(p_kind text, p_partner uuid, p_opts jsonb, p_summary text, p_vehicle jsonb, p_day date, p_ref text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d date := case when p_day between (now() at time zone 'Europe/London')::date and (now() at time zone 'Europe/London')::date + 60 then p_day end;
  g public.partners; price numeric; fee numeric := 9.99; rate numeric; n int; k int; bid uuid; r jsonb; col text; pref text;
  svc text; tat text; opts jsonb := coalesce(p_opts, '{}'::jsonb);
begin
  if (select auth.uid()) is null or not exists (select 1 from public.profiles where id = (select auth.uid())) then raise exception 'not_customer'; end if;
  select * into g from public.partners where id = p_partner and status = 'approved';
  if not found then raise exception 'partner_unavailable'; end if;
  r := coalesce(g.rates, '{}'::jsonb);
  if p_kind = 'Valet' then
    if g.role <> 'valet' then raise exception 'bad_partner'; end if;
    k := (opts->>'size')::int; if k is null or k not between 0 and 3 then raise exception 'bad_size'; end if;
    price := (r->'p'->>k)::numeric; svc := 'Full valet';
  elsif p_kind = 'Alloy wheels' then
    if g.role <> 'body' then raise exception 'bad_partner'; end if;
    n := (opts->>'wheels')::int; if n is null or n not between 1 and 5 then raise exception 'bad_wheels'; end if;
    col := case (opts->>'finish')::int when 0 then 'wheel' when 1 then 'dcut' when 2 then 'col' when 3 then 'kerb' end;
    if col is null then raise exception 'bad_finish'; end if;
    if col = 'dcut' and coalesce(opts->>'where','') = 'mobile' then raise exception 'bad_finish'; end if;
    price := (r->>col)::numeric * n; svc := 'Alloy wheel refurb';
  elsif p_kind = 'Tyres' then
    if g.role <> 'tyres' then raise exception 'bad_partner'; end if;
    tat := coalesce(g.details->>'tyreAt', 'mobile');
    if coalesce(opts->>'where','') not in ('mobile','shop') then raise exception 'bad_place'; end if;
    if opts->>'where' = 'mobile' and tat = 'shop' then raise exception 'not_offered'; end if;
    if opts->>'where' = 'shop' and tat = 'mobile' then raise exception 'not_offered'; end if;
    if opts->>'job' = 'punc' then
      price := (r->>'punc')::numeric; svc := 'Puncture repair';
    elsif opts->>'job' = 'own' then
      n := (opts->>'qty')::int; if n is null or n not between 1 and 5 then raise exception 'bad_qty'; end if;
      price := (r->>'fit')::numeric * n; svc := 'Tyre fitting (your own tyres)';
    else raise exception 'bad_kind'; end if;
    -- a booking at the garage carries the garage address
    if opts->>'where' = 'shop' then opts := opts || jsonb_strip_nulls(jsonb_build_object('site', nullif(left(btrim(coalesce(g.details->>'siteAddr','')), 200), ''))); end if;
  else raise exception 'bad_kind'; end if;
  if price is null or price <= 0 then raise exception 'not_offered'; end if;
  rate := 0.12;
  perform private.cust_clash_stop((select auth.uid()), p_kind, p_vehicle->>'reg', d);
  pref := private.pay_booking((select auth.uid()), p_ref, price + fee, p_kind || ' with ' || g.name);
  insert into public.bookings (customer_id, kind, service, summary, vehicle, status, made_at, partner_id, partner_name,
    price_total, our_share, partner_payout, paid, slot_day, details, payment_ref)
  values ((select auth.uid()), p_kind, svc, left(coalesce(p_summary,''), 2000),
    p_vehicle, 'confirmed', now(), g.id, g.name, price + fee, round(fee + price * rate, 2), round(price * (1 - rate), 2), true, d, opts, pref)
  returning id into bid;
  return jsonb_build_object('id', bid, 'price', price, 'total', price + fee);
end $$;
