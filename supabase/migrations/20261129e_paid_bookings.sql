-- 29 Nov 2026 (late). CUSTOMER BOOKINGS ARE PAID FOR ON THE SERVER.
--
-- Until now these functions worked out the price themselves but trusted the page that the card had been charged
-- (they only asked for any "paid" text). With app_settings "payments" = {"verify": true} each one now takes its price
-- from a real card payment (private.pay_take: the PAY- reference the page hands over, or the customer's newest unspent
-- payment), in the same step that saves the booking, so a booking can never be saved without the money, or the money
-- spent without the booking. With the switch off they behave exactly as before.
--
--   book_mot(..., p_ref)        the official maximum fee for the class
--   book_priced(..., p_ref)     valet and alloy wheels: the partner's price + £9.99
--   accept_quote(..., p_ref)    a partner's fixed quote + £9.99
--   book_lesson(p)              a single lesson, a block or an intensive course (p.paid carries the reference);
--                               lessons taken from a pack already paid for are not charged again
--   pay_lesson(booking, paid)   a lesson the instructor added, paid for later
--   decide_extras(...)          extras on a recovery, through private.extras_paid
--   booking_srv_add(...)        NEW, our server only: used by the "roadside" function for recovery and EV charging
--
-- Business accounts are not affected: their valet and alloy bookings are saved by private.biz_make_booking itself, and
-- its MOT bookings go through book_mot with a mark (mc.paid_by, this transaction only) that skips the card check,
-- because the business account has already paid from its balance or company card.
--
-- The three with a new p_ref keep working for pages that do not send it (it defaults to nothing, and the newest unspent
-- payment is used). bookings.payment_ref records which payment paid for each booking.
--
-- The functions are changed in place from what is in the database now, so nothing else about them moves. Each change
-- must find its place exactly once or the whole migration stops and nothing is changed.

alter table public.bookings add column if not exists payment_ref text;

create or replace function private.pay_booking(p_user uuid, p_ref text, p_amount numeric, p_for text) returns text
language plpgsql security definer set search_path = '' as $fn$
begin
  if not (select private.pay_verify()) then return null; end if;
  -- a business account pays from its balance or its company card (business-pay), not with a customer card payment
  if coalesce(current_setting('mc.paid_by', true), '') = 'business' then return null; end if;
  return private.pay_take(p_user, p_ref, p_amount, p_for);
end $fn$;
revoke all on function private.pay_booking(uuid, text, numeric, text) from public, anon, authenticated;

-- recovery and EV charging are priced by the "roadside" function on our server; it hands the finished booking to this
create or replace function public.booking_srv_add(p_user uuid, p_ref text, p_for text, p_row jsonb) returns uuid
language plpgsql security definer set search_path = '' as $fn$
declare pref text; bid uuid; total numeric := round((p_row->>'price_total')::numeric, 2);
begin
  if p_user is null or total is null or total <= 0 then raise exception 'bad_booking'; end if;
  pref := private.pay_booking(p_user, p_ref, total, p_for);
  insert into public.bookings (customer_id, kind, service, summary, vehicle, status, made_at, partner_id, partner_name,
    price_total, our_share, partner_payout, paid, details, payment_ref)
  values (p_user, coalesce(p_row->>'kind', ''), p_row->>'service', left(p_row->>'summary', 2000), p_row->'vehicle', 'confirmed',
    coalesce((p_row->>'made_at')::timestamptz, now()), (p_row->>'partner_id')::uuid, p_row->>'partner_name',
    total, (p_row->>'our_share')::numeric, (p_row->>'partner_payout')::numeric, true, p_row->'details', pref)
  returning id into bid;
  return bid;
end $fn$;
revoke all on function public.booking_srv_add(uuid, text, text, jsonb) from public, anon, authenticated;
grant execute on function public.booking_srv_add(uuid, text, text, jsonb) to service_role;

create or replace function pg_temp.mc_swap(d text, old text, new text) returns text language plpgsql as $fn$
declare n int := (length(d) - length(replace(d, old, ''))) / greatest(length(old), 1);
begin
  if n <> 1 then raise exception 'paid_bookings: expected one place for "%", found %', left(old, 70), n; end if;
  return replace(d, old, new);
end $fn$;

do $do$
declare d text;
begin
  -- MOT
  if to_regprocedure('public.book_mot(uuid,date,integer,text,text,jsonb,text,timestamptz)') is not null then
    d := pg_get_functiondef('public.book_mot(uuid,date,integer,text,text,jsonb,text,timestamptz)'::regprocedure);
    d := pg_temp.mc_swap(d, $a$p_label text, p_made_at timestamp with time zone)$a$, $b$p_label text, p_made_at timestamp with time zone, p_ref text DEFAULT NULL::text)$b$);
    d := pg_temp.mc_swap(d, $a$any_open boolean := false;$a$, $b$any_open boolean := false; pref text;$b$);
    d := pg_temp.mc_swap(d, $a$  insert into public.bookings(customer_id, kind, service,$a$,
      $b$  pref := private.pay_booking(uid, p_ref, mx, 'MOT test' || coalesce(' ' || nullif(upper(left(p_reg,10)),''), '') || ' at ' || coalesce(g.name,'the garage'));
  insert into public.bookings(customer_id, kind, service,$b$);
    d := pg_temp.mc_swap(d, $a$price_total, our_share, partner_payout, paid, slot_day, slot_start)$a$, $b$price_total, our_share, partner_payout, paid, slot_day, slot_start, payment_ref)$b$);
    d := pg_temp.mc_swap(d, $a$mx, mx - pay, pay, true, p_day, p_start)$a$, $b$mx, mx - pay, pay, true, p_day, p_start, pref)$b$);
    execute d;
    drop function public.book_mot(uuid,date,integer,text,text,jsonb,text,timestamptz);
    revoke all on function public.book_mot(uuid,date,integer,text,text,jsonb,text,timestamptz,text) from public, anon;
    grant execute on function public.book_mot(uuid,date,integer,text,text,jsonb,text,timestamptz,text) to authenticated, service_role;
  end if;

  -- valet and alloy wheels
  if to_regprocedure('public.book_priced(text,uuid,jsonb,text,jsonb,date)') is not null then
    d := pg_get_functiondef('public.book_priced(text,uuid,jsonb,text,jsonb,date)'::regprocedure);
    d := pg_temp.mc_swap(d, $a$p_vehicle jsonb, p_day date)$a$, $b$p_vehicle jsonb, p_day date, p_ref text DEFAULT NULL::text)$b$);
    d := pg_temp.mc_swap(d, $a$r jsonb; col text;$a$, $b$r jsonb; col text; pref text;$b$);
    d := pg_temp.mc_swap(d, $a$  insert into public.bookings (customer_id, kind, service,$a$,
      $b$  pref := private.pay_booking((select auth.uid()), p_ref, price + fee, p_kind || ' with ' || g.name);
  insert into public.bookings (customer_id, kind, service,$b$);
    d := pg_temp.mc_swap(d, $a$price_total, our_share, partner_payout, paid, slot_day, details)$a$, $b$price_total, our_share, partner_payout, paid, slot_day, details, payment_ref)$b$);
    d := pg_temp.mc_swap(d, $a$round(price * (1 - rate), 2), true, d, p_opts)$a$, $b$round(price * (1 - rate), 2), true, d, p_opts, pref)$b$);
    execute d;
    drop function public.book_priced(text,uuid,jsonb,text,jsonb,date);
    revoke all on function public.book_priced(text,uuid,jsonb,text,jsonb,date,text) from public, anon;
    grant execute on function public.book_priced(text,uuid,jsonb,text,jsonb,date,text) to authenticated, service_role;
  end if;

  -- a partner's fixed quote
  if to_regprocedure('public.accept_quote(uuid,date,text)') is not null then
    d := pg_get_functiondef('public.accept_quote(uuid,date,text)'::regprocedure);
    d := pg_temp.mc_swap(d, $a$p_offer uuid, p_day date, p_time text)$a$, $b$p_offer uuid, p_day date, p_time text, p_ref text DEFAULT NULL::text)$b$);
    d := pg_temp.mc_swap(d, $a$tl text := left(coalesce(nullif(btrim(p_time),''),'Any time'), 40);$a$, $b$tl text := left(coalesce(nullif(btrim(p_time),''),'Any time'), 40); pref text;$b$);
    d := pg_temp.mc_swap(d, $a$  insert into public.bookings (customer_id, kind, service,$a$,
      $b$  pref := private.pay_booking(j.customer_id, p_ref, o.price + fee, j.service || ' with ' || g.name);
  insert into public.bookings (customer_id, kind, service,$b$);
    d := pg_temp.mc_swap(d, $a$price_total, our_share, partner_payout, paid, slot_day, details)$a$, $b$price_total, our_share, partner_payout, paid, slot_day, details, payment_ref)$b$);
    d := pg_temp.mc_swap(d, $a$'quote_offer', o.id, 'time', tl))$a$, $b$'quote_offer', o.id, 'time', tl), pref)$b$);
    execute d;
    drop function public.accept_quote(uuid,date,text);
    revoke all on function public.accept_quote(uuid,date,text,text) from public, anon;
    grant execute on function public.accept_quote(uuid,date,text,text) to authenticated, service_role;
  end if;

  -- driving lessons booked by the learner
  d := pg_get_functiondef('public.book_lesson(jsonb)'::regprocedure);
  if position('pay_booking' in d) = 0 then
    d := pg_temp.mc_swap(d, $a$left_h numeric; share numeric;$a$, $b$left_h numeric; share numeric; pref text;$b$);
    d := pg_temp.mc_swap(d, $a$  share := round(val * 0.12, 2);$a$,
      $b$  if mode <> 'pack' then
    pref := private.pay_booking(uid, p->>'paid', pay, 'Driving lessons with ' || g.name);
    if pref is not null and pk.id is not null then update public.lesson_packs set paid_ref = pref where id = pk.id; end if;
  end if;
  share := round(val * 0.12, 2);$b$);
    d := pg_temp.mc_swap(d, $a$price_total, our_share, partner_payout, paid, slot_day, slot_start, details)$a$, $b$price_total, our_share, partner_payout, paid, slot_day, slot_start, details, payment_ref)$b$);
    d := pg_temp.mc_swap(d, $a$'paid_now', pay, 'paid', left(coalesce(p->>'paid',''), 100)))$a$, $b$'paid_now', pay, 'paid', coalesce(pref, left(coalesce(p->>'paid',''), 100))), pref)$b$);
    execute d;
  end if;

  -- a lesson the instructor added, paid for by the learner afterwards
  d := pg_get_functiondef('public.pay_lesson(uuid,text)'::regprocedure);
  if position('pay_booking' in d) = 0 then
    d := pg_temp.mc_swap(d, $a$g public.partners; share numeric;$a$, $b$g public.partners; share numeric; pref text;$b$);
    d := pg_temp.mc_swap(d, $a$  share := round(b.price_total * 0.12, 2);$a$,
      $b$  pref := private.pay_booking(uid, p_paid, b.price_total, 'Driving lesson ' || upper(left(b.id::text, 8)));
  share := round(b.price_total * 0.12, 2);$b$);
    d := pg_temp.mc_swap(d, $a$jsonb_build_object('paid', left(p_paid, 100), 'paid_now', price_total) where id = b.id;$a$,
      $b$jsonb_build_object('paid', coalesce(pref, left(p_paid, 100)), 'paid_now', price_total), payment_ref = coalesce(pref, payment_ref) where id = b.id;$b$);
    execute d;
  end if;

  -- extras on a recovery, approved and paid by the customer
  d := pg_get_functiondef('private.extras_paid(uuid,text)'::regprocedure);
  if position('pay_booking' in d) = 0 then
    d := pg_temp.mc_swap(d, $a$n int; bid uuid; pid uuid;$a$, $b$n int; bid uuid; pid uuid; pref text; cid uuid;$b$);
    d := pg_temp.mc_swap(d, $a$  select * into b from public.bookings where id = bid for update;$a$,
      $b$  select * into b from public.bookings where id = bid for update;
  select customer_id into cid from public.job_extras where batch = p_batch and status = 'approved' limit 1;
  pref := private.pay_booking(cid, p_ref, total, 'Extras on job ' || upper(left(bid::text, 8)));$b$);
    d := pg_temp.mc_swap(d, $a$paid_ref = left(coalesce(p_ref, ''), 100)$a$, $b$paid_ref = coalesce(pref, left(coalesce(p_ref, ''), 100))$b$);
    execute d;
  end if;

  -- a business account books an MOT through book_mot and pays for it from the business account, so that one call is
  -- marked (for this transaction only) and book_mot does not look for a card payment
  d := pg_get_functiondef('private.biz_make_booking(uuid)'::regprocedure);
  if position('mc.paid_by' in d) = 0 then
    d := pg_temp.mc_swap(d, $a$    res := public.book_mot(g.id, d, (j.params->>'start')::int,$a$,
      $b$    perform set_config('mc.paid_by', 'business', true);
    res := public.book_mot(g.id, d, (j.params->>'start')::int,$b$);
    d := pg_temp.mc_swap(d, $a$    bid := (res->>'id')::uuid;$a$,
      $b$    perform set_config('mc.paid_by', '', true);
    bid := (res->>'id')::uuid;$b$);
    execute d;
  end if;
end $do$;

drop function pg_temp.mc_swap(text, text, text);
