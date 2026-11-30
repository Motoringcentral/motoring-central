-- 30 Nov 2026. DEALER MONTHLY PLANS ARE CHARGED AUTOMATICALLY (owner's rules, 30 Nov):
--   * a reminder email 7 days before each payment;
--   * on the day, the dealer's saved card is charged automatically (plan price + VAT);
--   * no grace period: if the payment fails (or there is no card), the dealer's adverts are hidden until it is paid.
-- How it works:
--   private.dealer_cards     the dealer's Stripe customer and saved card (only the brand, last 4 digits and expiry are
--                            kept here; the card itself is held by Stripe). Closed to everyone but the server.
--   partners.pay_failed_at   set when a payment fails; cleared when it is paid. While set, the dealer is "blocked".
--   private.dealer_blocked   true while a payment has failed, or after a cancelled membership's end date. The public
--                            rule on adverts now leaves out a blocked dealer's adverts; nothing is deleted, so they are
--                            back the moment the payment goes through.
--   the "dealer-billing" server function saves the card, and each morning (06:10 UK-ish, pg_cron) charges whoever
--   is due: dealer_srv_due -> dealer_srv_charge_start -> Stripe -> dealer_srv_charge_done / dealer_srv_charge_failed.
--   A yearly plan that runs out carries on monthly on the saved card.
-- APPLIED 30 Nov (as dealer_monthly_billing_20261130h, then four small fixes which are all in this text).
-- Switch: app_settings "dealer_billing" = {"on": true}. It is created OFF here and switched on separately once tested. While it is off nothing is charged and nobody is blocked for
-- payment (the end-date rule still applies).
create table if not exists private.dealer_cards (
  partner_id uuid primary key references public.partners(id) on delete cascade,
  stripe_customer text, stripe_pm text, brand text, last4 text, exp_month int, exp_year int, saved_at timestamptz);
alter table public.partners add column if not exists pay_failed_at timestamptz;
alter table public.partners add column if not exists pay_failed_reason text;
insert into public.app_settings (key, value) values ('dealer_billing', '{"on": false}'::jsonb) on conflict (key) do nothing;

create or replace function private.dealer_billing_on() returns boolean
language sql stable security definer set search_path = '' as $fn$
  select coalesce((select (value->>'on')::boolean from public.app_settings where key = 'dealer_billing'), false)
$fn$;

-- when the next payment is due: the end of the free trial or of the paid period, whichever is later
create or replace function private.dealer_due_at(p public.partners) returns timestamptz
language sql stable set search_path = '' as $fn$
  select case when p.role <> 'dealer' or p.status <> 'approved' then null
    when p.trial_ends is null and p.paid_until is null then null
    when p.ends_at is not null and p.ends_at <= now() then null
    when p.ends_at is not null and greatest(coalesce(p.trial_ends, '-infinity'), coalesce(p.paid_until, '-infinity')) >= p.ends_at then null
    else greatest(coalesce(p.trial_ends, '-infinity'), coalesce(p.paid_until, '-infinity')) end
$fn$;

create or replace function private.dealer_month_price(p public.partners) returns numeric
language sql stable set search_path = '' as $fn$
  select round((select d.price from private.dealer_plan(case when p.plan ~ '^[0-4]$' then p.plan::int else 1 end) d) * 1.2, 2)
$fn$;

create or replace function private.dealer_blocked(p_owner uuid) returns boolean
language sql stable security definer set search_path = '' as $fn$
  select exists (select 1 from public.partners p where p.id = p_owner and p.role = 'dealer'
    and (p.pay_failed_at is not null or (p.ends_at is not null and p.ends_at <= now())))
$fn$;

alter policy "adverts: live ones are public" on public.adverts
  using (status = 'live' and (expires_at is null or expires_at > now()) and not private.dealer_blocked(owner_id));

-- the dealer's own view of their billing, for the dashboard
create or replace function public.dealer_billing_state() returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
declare p public.partners; c private.dealer_cards; due timestamptz;
begin
  select * into p from public.partners where id = (select auth.uid()) and role = 'dealer';
  if not found then raise exception 'not_dealer'; end if;
  select * into c from private.dealer_cards where partner_id = p.id;
  due := private.dealer_due_at(p);
  return jsonb_build_object('on', private.dealer_billing_on(),
    'card', case when c.stripe_pm is null then null else jsonb_build_object('brand', c.brand, 'last4', c.last4, 'exp_month', c.exp_month, 'exp_year', c.exp_year) end,
    'next_due', due, 'amount', private.dealer_month_price(p), 'billing', p.billing,
    'failed_at', p.pay_failed_at, 'failed_reason', p.pay_failed_reason,
    'blocked', private.dealer_blocked(p.id));
end $fn$;
revoke all on function public.dealer_billing_state() from public, anon;
grant execute on function public.dealer_billing_state() to authenticated, service_role;

-- how the saved payment method is named in emails (added the next morning, applied as dealer_card_text_20261130j)
create or replace function private.dealer_card_text(c private.dealer_cards) returns text
language sql immutable set search_path = '' as $fn$
  select case when c.stripe_pm is null then null
    when coalesce(c.last4, '') = '' then 'saved payment method'
    else initcap(coalesce(nullif(c.brand, ''), 'payment')) || ' card ending ' || c.last4 end
$fn$;

-- ---- server only ----
create or replace function public.dealer_srv_card_get(p_partner uuid) returns jsonb
language sql stable security definer set search_path = '' as $fn$
  select jsonb_build_object('email', p.email, 'name', p.name, 'customer', c.stripe_customer, 'pm', c.stripe_pm, 'approved', p.status = 'approved')
  from public.partners p left join private.dealer_cards c on c.partner_id = p.id where p.id = p_partner and p.role = 'dealer'
$fn$;

create or replace function public.dealer_srv_card_set(p_partner uuid, p_customer text, p_pm text, p_brand text, p_last4 text, p_exp_month int, p_exp_year int) returns void
language plpgsql security definer set search_path = '' as $fn$
begin
  if not exists (select 1 from public.partners where id = p_partner and role = 'dealer') then raise exception 'not_dealer'; end if;
  insert into private.dealer_cards as c (partner_id, stripe_customer, stripe_pm, brand, last4, exp_month, exp_year, saved_at)
  values (p_partner, p_customer, p_pm, left(p_brand, 20), left(p_last4, 4), p_exp_month, p_exp_year, case when p_pm is null then null else now() end)
  on conflict (partner_id) do update set stripe_customer = coalesce(excluded.stripe_customer, c.stripe_customer),
    stripe_pm = coalesce(excluded.stripe_pm, c.stripe_pm), brand = case when excluded.stripe_pm is null then c.brand else excluded.brand end,
    last4 = case when excluded.stripe_pm is null then c.last4 else excluded.last4 end,
    exp_month = case when excluded.stripe_pm is null then c.exp_month else excluded.exp_month end,
    exp_year = case when excluded.stripe_pm is null then c.exp_year else excluded.exp_year end,
    saved_at = case when excluded.stripe_pm is null then c.saved_at else now() end;
end $fn$;

create or replace function public.dealer_srv_due() returns jsonb
language sql stable security definer set search_path = '' as $fn$
  select case when not private.dealer_billing_on() then '[]'::jsonb else coalesce((select jsonb_agg(p.id) from public.partners p
    where p.role = 'dealer' and p.status = 'approved' and p.pay_failed_at is null
      and private.dealer_due_at(p) is not null and private.dealer_due_at(p) <= now()), '[]'::jsonb) end
$fn$;

-- Start a charge. p_manual: the dealer pressed "Pay now" after a failed payment.
create or replace function public.dealer_srv_charge_start(p_partner uuid, p_manual boolean default false) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare p public.partners; c private.dealer_cards; due timestamptz; amt numeric; pn text; pay public.payments;
begin
  if not private.dealer_billing_on() then raise exception 'billing_off'; end if;
  select * into p from public.partners where id = p_partner and role = 'dealer' for update;
  if not found or p.status <> 'approved' then raise exception 'not_dealer'; end if;
  due := private.dealer_due_at(p);
  if due is null or due > now() then raise exception 'not_due'; end if;
  if p.pay_failed_at is not null and not coalesce(p_manual, false) then raise exception 'already_failed'; end if;
  amt := private.dealer_month_price(p);
  select d.name into pn from private.dealer_plan(case when p.plan ~ '^[0-4]$' then p.plan::int else 1 end) d;
  select * into c from private.dealer_cards where partner_id = p.id;
  if c.stripe_pm is null or c.stripe_customer is null then return jsonb_build_object('no_card', true, 'amount', amt); end if;
  -- a charge that was started but never answered (Stripe could not be reached) is carried on, never started afresh:
  -- the same payment, so Stripe is sent the same key and cannot charge twice
  select * into pay from public.payments where user_id = p.id and kind = 'dealer_month' and status = 'pending' and amount = amt and created_at > now() - interval '3 days' order by created_at desc limit 1;
  if found then return jsonb_build_object('payment', pay.id, 'ref', pay.ref, 'amount', amt, 'customer', c.stripe_customer, 'pm', c.stripe_pm, 'email', p.email, 'resumed', true); end if;
  insert into public.payments (user_id, kind, descr, amount)
  values (p.id, 'dealer_month', left('Dealer ' || pn || ' plan: one month from ' || to_char((case when p.pay_failed_at is not null then now() else due end) at time zone 'Europe/London', 'FMDD FMMonth YYYY'), 200), amt)
  returning * into pay;
  return jsonb_build_object('payment', pay.id, 'ref', pay.ref, 'amount', amt, 'customer', c.stripe_customer, 'pm', c.stripe_pm, 'email', p.email);
end $fn$;

create or replace function public.dealer_srv_charge_done(p_payment uuid, p_pi text, p_live boolean) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare pay public.payments; p public.partners; c private.dealer_cards; due timestamptz; base timestamptz; pu timestamptz;
begin
  select * into pay from public.payments where id = p_payment and kind = 'dealer_month' for update;
  if not found then raise exception 'payment_not_found'; end if;
  if pay.status = 'paid' then return jsonb_build_object('already', true); end if;
  select * into p from public.partners where id = pay.user_id for update;
  due := private.dealer_due_at(p);
  base := case when p.pay_failed_at is not null or due is null then now() else due end;
  pu := base + interval '1 month';
  update public.payments set status = 'paid', paid_at = now(), stripe_pi = p_pi, livemode = coalesce(p_live, false), spent = amount, used_at = now(),
    used_for = left('Dealer plan, paid up to ' || to_char(pu at time zone 'Europe/London', 'FMDD FMMonth YYYY'), 400) where id = pay.id;
  insert into public.payment_uses (payment_id, amount, what) values (pay.id, pay.amount, 'Dealer plan: one month');
  update public.partners set billing = 'monthly', paid_until = pu, pay_failed_at = null, pay_failed_reason = null where id = p.id;
  select * into c from private.dealer_cards where partner_id = p.id;
  perform private.mail(p.email, 'dealer', 'Payment received: £' || to_char(pay.amount, 'FM999,990.00'),
    E'Hello,\n\nWe have taken your monthly payment of £' || to_char(pay.amount, 'FM999,990.00') || ' (including VAT)' ||
    coalesce(' from your ' || private.dealer_card_text(c), '') || E'.\n\n' || pay.descr ||
    E'.\nYour plan is paid up to ' || to_char(pu at time zone 'Europe/London', 'FMDay FMDD FMMonth YYYY') || E'. Payment reference ' || pay.ref ||
    case when p.pay_failed_at is not null then E'.\n\nYour adverts are showing again' else '' end ||
    E'.\n\nWe will email you 7 days before the next payment.\n\nThe Motoring Central',
    '/#dashboard', 'dealer_paid', 'dealerpaid:' || pay.id);
  return jsonb_build_object('paid_until', pu, 'amount', pay.amount, 'ref', pay.ref);
end $fn$;

create or replace function public.dealer_srv_charge_failed(p_partner uuid, p_payment uuid, p_reason text) returns void
language plpgsql security definer set search_path = '' as $fn$
declare p public.partners; amt numeric; first boolean; r text := left(coalesce(nullif(btrim(p_reason), ''), 'The payment was not accepted'), 200);
begin
  if p_payment is not null then update public.payments set status = 'failed' where id = p_payment and kind = 'dealer_month' and status = 'pending'; end if;
  select * into p from public.partners where id = p_partner and role = 'dealer' for update;
  if not found then return; end if;
  first := p.pay_failed_at is null;
  amt := private.dealer_month_price(p);
  update public.partners set pay_failed_at = coalesce(pay_failed_at, now()), pay_failed_reason = r where id = p.id;
  if first then
    perform private.mail(p.email, 'dealer', 'Your payment did not go through: your adverts are hidden',
      E'Hello,\n\nWe tried to take your monthly payment of £' || to_char(amt, 'FM999,990.00') || E' (including VAT) today and it did not go through.\n\nReason: ' || r ||
      E'.\n\nYour adverts are hidden from buyers until it is paid. Nothing has been deleted: they are back as soon as the payment goes through.\n\n' ||
      E'To put it right, open your dashboard, go to Set-up, then Plan and billing, check or change your payment card, then tap Pay now.\n\nThe Motoring Central',
      '/#dashboard', 'dealer_pay_failed', 'dealerfail:' || p.id || ':' || to_char(now(), 'YYYYMMDD'));
    perform private.mail_owners('Dealer payment failed: ' || p.name,
      p.name || ' (' || p.email || E')\nMonthly payment of £' || to_char(amt, 'FM999,990.00') || E' failed.\nReason: ' || r || E'\nTheir adverts are hidden until it is paid.',
      '/#admin', 'staff_dealer_pay_failed', 'dealerfail:' || p.id || ':' || to_char(now(), 'YYYYMMDD'));
  end if;
end $fn$;

revoke all on function public.dealer_srv_card_get(uuid), public.dealer_srv_card_set(uuid, text, text, text, text, int, int), public.dealer_srv_due(),
  public.dealer_srv_charge_start(uuid, boolean), public.dealer_srv_charge_done(uuid, text, boolean), public.dealer_srv_charge_failed(uuid, uuid, text) from public, anon, authenticated;
grant execute on function public.dealer_srv_card_get(uuid), public.dealer_srv_card_set(uuid, text, text, text, text, int, int), public.dealer_srv_due(),
  public.dealer_srv_charge_start(uuid, boolean), public.dealer_srv_charge_done(uuid, text, boolean), public.dealer_srv_charge_failed(uuid, uuid, text) to service_role;

-- the reminder 7 days before every payment (this replaces the trial-only reminder; the daily job already calls it)
create or replace function private.queue_trial_reminders() returns integer
language plpgsql security definer set search_path = '' as $fn$
declare r public.partners; c private.dealer_cards; due timestamptz; amt numeric; n int := 0; trial boolean; d text;
begin
  for r in select p.* from public.partners p where p.role = 'dealer' and p.status = 'approved' and p.pay_failed_at is null loop
    due := private.dealer_due_at(r);
    continue when due is null or due < now() + interval '6 days' or due >= now() + interval '7 days';
    select * into c from private.dealer_cards where partner_id = r.id;
    amt := private.dealer_month_price(r);
    trial := r.paid_until is null or r.trial_ends >= coalesce(r.paid_until, r.trial_ends);
    d := to_char(due at time zone 'Europe/London', 'FMDay FMDD FMMonth YYYY');
    perform private.mail(r.email, 'partner',
      case when trial then 'Your free trial ends in 7 days' else 'Your next payment is in 7 days' end,
      E'Hello,\n\n' || case when trial then 'Your free trial with The Motoring Central ends on ' || d || '. Your plan then costs £'
                         when r.billing = 'annual' then 'Your yearly plan runs out on ' || d || '. It then carries on monthly at £'
                         else 'Your next monthly payment is due on ' || d || ': £' end ||
      to_char(amt, 'FM999,990.00') || case when trial or r.billing = 'annual' then ' a month (including VAT)' else ' (including VAT)' end || E'.\n\n' ||
      case when c.stripe_pm is not null then 'We will take it automatically on that day from your ' || private.dealer_card_text(c) || '. There is nothing to do.'
           else E'You have not saved a payment card yet. Please add one before then: open your dashboard, go to Set-up, then Plan and billing, and tap Add a payment card.\nIf the payment cannot be taken on the day, your adverts are hidden from buyers until it is paid.' end ||
      E'\n\nPrefer to pay yearly? Pay for ' || case when r.founding_no is not null then '8' else '9' end || E' months and get 12, in your dashboard.' ||
      case when trial then E'\nNot for you? Cancel in your dashboard before the trial ends and you pay nothing.' else E'\nCancelling needs one month''s notice, from your dashboard.' end ||
      E'\n\nThe Motoring Central',
      '/#dashboard', 'dealer_trial_end', 'dealerdue:' || r.id || ':' || to_char(due, 'YYYYMMDD'));
    n := n + 1;
  end loop;
  return n;
end $fn$;

-- the morning run
create or replace function private.kick_dealer_billing() returns void
language plpgsql security definer set search_path = '' as $fn$
declare k text;
begin
  if not private.dealer_billing_on() or jsonb_array_length(public.dealer_srv_due()) = 0 then return; end if;
  select decrypted_secret into k from vault.decrypted_secrets where name = 'notify_cron_secret';
  perform net.http_post(url := 'https://hctboldpuyztugpwexdy.supabase.co/functions/v1/dealer-billing',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-cron-key', k),
    body := '{"action":"run"}'::jsonb, timeout_milliseconds := 60000);
end $fn$;

-- SWITCHED ON 30 Nov 2026 (applied as dealer_monthly_billing_on_20261130i), with the morning run at 06:10 UTC:
--   update public.app_settings set value = '{"on": true}'::jsonb, updated_at = now() where key = 'dealer_billing';
--   select cron.schedule('dealer-billing', '10 6 * * *', $$select private.kick_dealer_billing()$$);
