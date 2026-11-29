-- 29 Nov 2026: the server now checks that adverts, history checks, renewals, premium upgrades and trade listings have
-- been paid for. All of it is behind one switch: app_settings "payments" = {"verify": true}. With the switch off
-- everything behaves as it did before (the page's practice payment is trusted), so the switch is also the way back.
--
-- A payment is a balance that is spent: £44.98 for a private advert with premium pays £29.99 when the history check
-- runs and £14.99 when the advert is saved as premium; one payment for five dealer history checks is spent five times.
-- Every spend is recorded (payment_uses). A payment can never be spent beyond its amount, or by anyone but its payer.

alter table public.payments add column if not exists spent numeric(10,2) not null default 0;
alter table public.payments drop constraint if exists payments_spent_ok;
alter table public.payments add constraint payments_spent_ok check (spent >= 0 and spent <= amount);

create table if not exists public.payment_uses (
  id bigint generated always as identity primary key,
  payment_id uuid not null references public.payments(id),
  amount numeric(10,2) not null check (amount > 0),
  what text not null,
  at timestamptz not null default now()
);
create index if not exists payment_uses_payment_idx on public.payment_uses (payment_id);
alter table public.payment_uses enable row level security;
revoke all on table public.payment_uses from anon, authenticated;

-- The history check remembers the payment that paid for it (only the server writes this table).
alter table public.vehicle_checks add column if not exists payment_ref text;
alter table public.vehicle_checks add column if not exists paid_amount numeric(10,2);

-- Which payment would pay for this? The one named (PAY-...), or, when none is named, the person's newest paid payment
-- from the last 7 days with enough left on it. Returns its id, or null. Does not spend anything.
create or replace function private.pay_find(p_user uuid, p_ref text, p_amount numeric) returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare r text := upper(btrim(coalesce(p_ref, ''))); pid uuid;
begin
  if p_user is null or p_amount is null or p_amount <= 0 then return null; end if;
  if r ~ '^PAY-[A-Z0-9]{6,20}$' then
    select id into pid from public.payments where ref = r and user_id = p_user and status = 'paid' and amount - spent >= p_amount;
  else
    select id into pid from public.payments where user_id = p_user and status = 'paid' and amount - spent >= p_amount
      and paid_at > now() - interval '7 days'
      order by (amount - spent = p_amount) desc, paid_at desc limit 1;
  end if;
  return pid;
end $$;

-- Spend p_amount from a payment (see pay_find for which one). Raises if there is nothing to spend. Returns the PAY- reference.
create or replace function private.pay_take(p_user uuid, p_ref text, p_amount numeric, p_for text) returns text
language plpgsql security definer set search_path = '' as $$
declare r text := upper(btrim(coalesce(p_ref, ''))); pid uuid; pay public.payments;
begin
  if p_user is null then raise exception 'not_logged_in'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'bad_amount'; end if;
  pid := private.pay_find(p_user, p_ref, p_amount);
  if pid is null then
    if r ~ '^PAY-[A-Z0-9]{6,20}$' then
      select * into pay from public.payments where ref = r and user_id = p_user;
      if not found then raise exception 'payment_not_found'; end if;
      if pay.status <> 'paid' then raise exception 'payment_not_paid'; end if;
      if pay.spent > 0 then raise exception 'payment_used'; end if;
      raise exception 'payment_too_small';
    end if;
    raise exception 'payment_needed';
  end if;
  -- lock it, then look again: someone may have spent it in the meantime
  select * into pay from public.payments where id = pid for update;
  if pay.status <> 'paid' or pay.amount - pay.spent < p_amount then raise exception 'payment_used'; end if;
  update public.payments set spent = spent + p_amount, used_at = coalesce(used_at, now()),
    used_for = left(concat_ws('; ', nullif(used_for, ''), nullif(btrim(coalesce(p_for, '')), '')), 400)
    where id = pay.id;
  insert into public.payment_uses (payment_id, amount, what) values (pay.id, p_amount, left(coalesce(nullif(btrim(coalesce(p_for, '')), ''), 'payment'), 200));
  return pay.ref;
end $$;
revoke all on function private.pay_find(uuid, text, numeric) from public, anon, authenticated;
revoke all on function private.pay_take(uuid, text, numeric, text) from public, anon, authenticated;
drop function if exists private.pay_use(text, numeric, text);

-- For our own server functions (the service key only): would a payment cover this, and save a paid history check.
create or replace function public.pay_srv_peek(p_user uuid, p_ref text, p_amount numeric) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('ok', private.pay_find(p_user, p_ref, p_amount) is not null)
$$;
create or replace function public.vehicle_check_srv_add(p_user uuid, p_ref text, p_amount numeric, p_for text, p_reg text, p_kind text,
  p_status text, p_summary jsonb, p_source text, p_trade boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare ref text; c public.vehicle_checks;
begin
  ref := private.pay_take(p_user, p_ref, p_amount, p_for);        -- raises if it cannot be paid: nothing is saved
  insert into public.vehicle_checks (owner_id, reg, kind, status, summary, source, trade, paid, payment_ref, paid_amount)
  values (p_user, p_reg, p_kind, p_status, coalesce(p_summary, '{}'::jsonb), p_source, coalesce(p_trade, false), 'card', ref, p_amount)
  returning * into c;
  return jsonb_build_object('id', c.id, 'status', c.status, 'summary', c.summary, 'source', c.source, 'created_at', c.created_at);
end $$;
revoke all on function public.pay_srv_peek(uuid, text, numeric) from public, anon, authenticated;
revoke all on function public.vehicle_check_srv_add(uuid, text, numeric, text, text, text, text, jsonb, text, boolean) from public, anon, authenticated;
grant execute on function public.pay_srv_peek(uuid, text, numeric) to service_role;
grant execute on function public.vehicle_check_srv_add(uuid, text, numeric, text, text, text, text, jsonb, text, boolean) to service_role;

-- Adverts from private sellers (anyone who is not an approved dealer), while payments are checked:
--   * the advert is always marked "private", whatever the page sent, and the seller cannot change that later;
--   * its history check must have been paid for by card as a private advert (£29.99);
--   * it runs for 30 days, set here. A second advert made from the same check does not start a new 30 days;
--   * premium is only kept if it is paid for: £14.99 from the same payment, once. Sellers cannot switch it on by
--     editing the advert; advert_feature() does it after a payment. Premium time lost waiting for approval is given back.
-- Dealers' adverts, and anything our own team or server does, are not touched.
create or replace function private.advert_paid() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  staff boolean := private.is_staff() or coalesce((select auth.jwt()->>'role'), '') = 'service_role';
  c public.vehicle_checks; e timestamptz; fx bigint; waited bigint;
  now_ms bigint := (extract(epoch from now()) * 1000)::bigint;
  fee constant numeric := 29.99; prem constant numeric := 14.99;
begin
  if not (select private.pay_verify()) then return new; end if;

  if tg_op = 'UPDATE' then
    if staff then
      -- first approval: give back the premium time spent waiting (the 30 days are given back by review_advert)
      if coalesce(old.data->>'private', '') = 'true' and old.status = 'pending' and old.reviewed_at is null and new.status = 'live'
         and coalesce(new.data->>'featured', '') = 'true' and coalesce(new.data->>'fexp', '') ~ '^[0-9]{10,16}$' then
        waited := greatest(0, (extract(epoch from (now() - old.created_at)) * 1000)::bigint);
        new.data := jsonb_set(new.data, '{fexp}', to_jsonb((new.data->>'fexp')::bigint + waited));
      end if;
      return new;
    end if;
    if old.data ? 'private' then new.data := jsonb_set(new.data, '{private}', old.data->'private');
    else new.data := new.data - 'private'; end if;
    if coalesce(old.data->>'private', '') = 'true' and coalesce(current_setting('mc.feature', true), '') <> 'on' then
      new.data := new.data - 'featured' - 'fexp';
      if old.data ? 'featured' then new.data := jsonb_set(new.data, '{featured}', old.data->'featured'); end if;
      if old.data ? 'fexp' then new.data := jsonb_set(new.data, '{fexp}', old.data->'fexp'); end if;
    end if;
    return new;
  end if;

  if staff then return new; end if;
  if exists (select 1 from public.partners p where p.id = new.owner_id and p.role = 'dealer' and p.status = 'approved') then return new; end if;

  new.data := jsonb_set(new.data, '{private}', 'true'::jsonb);
  select * into c from public.vehicle_checks where id = new.check_id;
  if not found or c.owner_id <> new.owner_id or c.paid <> 'card' or coalesce(c.paid_amount, 0) < fee then
    raise exception 'this advert has not been paid for. Pay for the advert first, then check the vehicle again';
  end if;

  select a.expires_at into e from public.adverts a where a.check_id = new.check_id and a.expires_at is not null order by a.created_at limit 1;
  e := coalesce(e, now() + interval '30 days');
  new.expires_at := e;
  new.data := jsonb_set(new.data, '{exp}', to_jsonb((extract(epoch from e) * 1000)::bigint));

  fx := null;
  if coalesce(new.data->>'featured', '') = 'true' then
    select max((a.data->>'fexp')::bigint) into fx from public.adverts a
      where a.check_id = new.check_id and coalesce(a.data->>'featured', '') = 'true' and coalesce(a.data->>'fexp', '') ~ '^[0-9]{10,16}$';
    if fx is null then
      begin
        perform private.pay_take(new.owner_id, c.payment_ref, prem, 'Premium advert ' || c.reg);
        fx := now_ms + 14 * 86400000::bigint;
      exception when raise_exception then
        fx := null;                                   -- premium was not paid for: the advert is saved without it
      end;
    end if;
  end if;
  new.data := new.data - 'featured' - 'fexp';
  if fx is not null and fx > now_ms then
    new.data := new.data || jsonb_build_object('featured', true, 'fexp', fx);
  end if;
  return new;
end $$;
drop trigger if exists adverts_d_paid on public.adverts;
create trigger adverts_d_paid before insert or update on public.adverts for each row execute function private.advert_paid();

-- Renewing a private advert: another 30 days, paid for (£29.99) when payments are checked.
drop function if exists public.renew_advert(bigint);
create or replace function public.renew_advert(p_id bigint, p_ref text default null) returns timestamptz
language plpgsql security definer set search_path = '' as $$
declare a public.adverts; e timestamptz;
begin
  select * into a from public.adverts where id = p_id for update;
  if not found or a.owner_id is distinct from (select auth.uid()) then raise exception 'That is not your advert'; end if;
  if a.status not in ('live') then raise exception 'Only a live advert can be renewed'; end if;
  if coalesce(a.data->>'private', '') <> 'true' then raise exception 'Dealer adverts do not need renewing'; end if;
  if (select private.pay_verify()) then
    perform private.pay_take((select auth.uid()), p_ref, 29.99, 'Renew advert ' || coalesce(nullif(a.data->>'reg', ''), '#' || p_id::text));
  end if;
  e := greatest(now(), coalesce(a.expires_at, now())) + interval '30 days';
  perform set_config('mc.renew', 'on', true);
  update public.adverts set expires_at = e, data = jsonb_set(data, '{exp}', to_jsonb((extract(epoch from e) * 1000)::bigint)) where id = p_id;
  perform set_config('mc.renew', '', true);
  return e;
end $$;
revoke all on function public.renew_advert(bigint, text) from public, anon;
grant execute on function public.renew_advert(bigint, text) to authenticated, service_role;

-- Making a private advert premium (front-page banner and Featured for 2 weeks): £14.99 when payments are checked.
create or replace function public.advert_feature(p_id bigint, p_ref text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare a public.adverts; uid uuid := (select auth.uid()); fx bigint;
  now_ms bigint := (extract(epoch from now()) * 1000)::bigint;
begin
  select * into a from public.adverts where id = p_id for update;
  if not found or a.owner_id is distinct from uid then raise exception 'That is not your advert'; end if;
  if a.status not in ('live', 'pending') then raise exception 'Only a live advert can be made premium'; end if;
  if coalesce(a.data->>'private', '') <> 'true' then raise exception 'Dealer premium adverts are part of the dealer plan'; end if;
  if a.expires_at is not null and a.expires_at < now() then raise exception 'This advert has ended. Renew it first'; end if;
  if coalesce(a.data->>'featured', '') = 'true' and coalesce(a.data->>'fexp', '') ~ '^[0-9]{10,16}$' and (a.data->>'fexp')::bigint > now_ms then
    raise exception 'This advert is already a premium advert';
  end if;
  if (select private.pay_verify()) then
    perform private.pay_take(uid, p_ref, 14.99, 'Premium advert ' || coalesce(nullif(a.data->>'reg', ''), '#' || p_id::text));
  end if;
  fx := now_ms + 14 * 86400000::bigint;
  perform set_config('mc.feature', 'on', true);
  update public.adverts set data = data || jsonb_build_object('featured', true, 'fexp', fx) where id = p_id;
  perform set_config('mc.feature', '', true);
  return jsonb_build_object('fexp', fx);
end $$;
revoke all on function public.advert_feature(bigint, text) from public, anon;
grant execute on function public.advert_feature(bigint, text) to authenticated, service_role;

-- Trade listings: the £9.99 + VAT fee (£11.99) is spent from a real payment when payments are checked.
create or replace function public.trade_add(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare me public.partners := private.trade_me(); fee text; l public.trade_listings; ph jsonb := '[]'::jsonb;
begin
  if (select count(*) from public.trade_listings where seller_id = me.id and created_at > now() - interval '1 hour') >= 30 then raise exception 'too_many'; end if;
  fee := case when me.role = 'dealer' and private.trade_used(me.id) < 5 then 'free'
              when coalesce((p->>'paid')::boolean, false) then 'paid' end;
  if fee is null then raise exception 'fee_due'; end if;
  if fee = 'paid' and (select private.pay_verify()) then
    perform private.pay_take((select auth.uid()), p->>'pay_ref', 11.99,
      'Trade listing ' || left(upper(regexp_replace(coalesce(p->>'reg',''), '[^A-Za-z0-9]', '', 'g')), 8));
  end if;
  if jsonb_typeof(p->'photos') = 'array' then
    select coalesce(jsonb_agg(v), '[]'::jsonb) into ph from (select v from jsonb_array_elements_text(p->'photos') v
      where v ~ '^https://[A-Za-z0-9.-]+\.supabase\.co/storage/v1/object/public/advert-photos/' limit 30) z;
  end if;
  insert into public.trade_listings (seller_id, kind, reg, make, model, variant, year, miles, fuel, gear, body, col, town, mot, v5, hist,
    faults, descr, mode, price, photos, stock_id, fee)
  values (me.id, case when p->>'kind' = 'Van' then 'Van' else 'Car' end,
    left(upper(regexp_replace(coalesce(p->>'reg',''), '[^A-Za-z0-9]', '', 'g')), 8),
    btrim(coalesce(p->>'make','')), btrim(coalesce(p->>'model','')), left(btrim(coalesce(p->>'variant','')), 80),
    (p->>'year')::int, (p->>'miles')::int, left(coalesce(p->>'fuel',''), 20), left(coalesce(p->>'gear',''), 20),
    left(coalesce(p->>'body',''), 30), left(coalesce(p->>'col',''), 30), left(btrim(coalesce(p->>'town', me.town, '')), 80),
    nullif(p->>'mot','')::date, left(coalesce(p->>'v5','Yes'), 20), left(coalesce(p->>'hist',''), 30),
    btrim(coalesce(p->>'faults','')), left(btrim(coalesce(p->>'desc','')), 2000),
    case when p->>'mode' = 'offers' then 'offers' else 'min' end, round((p->>'price')::numeric, 2), ph,
    nullif(p->>'stockId','')::bigint, fee)
  returning * into l;
  return jsonb_build_object('id', l.id, 'fee', l.fee);
end $$;

-- Staff: recent payments, with what has been spent from each.
create or replace function public.staff_payments() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not (select private.is_staff()) then raise exception 'not_staff'; end if;
  return (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select jsonb_build_object('ref', p.ref, 'kind', p.kind, 'descr', p.descr, 'amount', p.amount, 'spent', p.spent, 'status', p.status, 'test', not p.livemode,
      'paid_at', p.paid_at, 'used_for', p.used_for, 'used_at', p.used_at, 'created_at', p.created_at,
      'email', (select u.email from auth.users u where u.id = p.user_id)) x
    from public.payments p order by p.created_at desc limit 200) s);
end $$;
