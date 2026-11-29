-- 29 Nov 2026: real card payments for the main site (Stripe), behind the payment box on every page (window.GGpay).
-- The "pay" edge function records each payment here and marks it paid only after asking Stripe. The thing that was
-- paid for then "uses" the payment once (private.pay_use), which checks the person, the amount and that it has not
-- been used before. Nothing reads or writes this table from the browser: no policies, functions only.
create table public.payments (
  id uuid primary key default gen_random_uuid(),
  ref text not null unique default ('PAY-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10))),
  user_id uuid not null references auth.users(id),
  kind text not null,                               -- what the page said it was for (a label, not trusted)
  descr text not null,
  amount numeric(10,2) not null check (amount > 0), -- pounds, VAT included
  status text not null default 'pending' check (status in ('pending','paid','failed','refunded')),
  stripe_pi text unique,
  livemode boolean not null default false,
  paid_at timestamptz,
  used_at timestamptz,
  used_for text,
  created_at timestamptz not null default now()
);
create index payments_user_idx on public.payments (user_id, created_at desc);
alter table public.payments enable row level security;
revoke all on table public.payments from anon, authenticated;

-- Is the server checking payments yet? app_settings "payments" = {"verify": true}. Off (the default) keeps the old
-- behaviour, where the page's own practice payment is accepted. Turn it on once Stripe is tested, and for good at launch.
create or replace function private.pay_verify() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select (s.value->>'verify')::boolean from public.app_settings s where s.key = 'payments'), false)
$$;

-- Use a paid payment, once. p_min is what the thing costs (pounds, VAT included), worked out on the server.
create or replace function private.pay_use(p_ref text, p_min numeric, p_for text) returns void
language plpgsql security definer set search_path = '' as $$
declare pay public.payments; uid uuid := (select auth.uid());
begin
  if uid is null then raise exception 'not_logged_in'; end if;
  select * into pay from public.payments where ref = left(coalesce(p_ref, ''), 40) and user_id = uid for update;
  if not found then raise exception 'payment_not_found'; end if;
  if pay.status <> 'paid' then raise exception 'payment_not_paid'; end if;
  if pay.used_at is not null then raise exception 'payment_used'; end if;
  if pay.amount < p_min then raise exception 'payment_too_small'; end if;
  update public.payments set used_at = now(), used_for = left(p_for, 200) where id = pay.id;
end $$;
revoke all on function private.pay_use(text, numeric, text) from public, anon, authenticated;
revoke all on function private.pay_verify() from public, anon, authenticated;

-- Staff: recent payments, newest first (for the Money pages later; owners and reviewers can look).
create or replace function public.staff_payments() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not (select private.is_staff()) then raise exception 'not_staff'; end if;
  return (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select jsonb_build_object('ref', p.ref, 'kind', p.kind, 'descr', p.descr, 'amount', p.amount, 'status', p.status, 'test', not p.livemode,
      'paid_at', p.paid_at, 'used_for', p.used_for, 'used_at', p.used_at, 'created_at', p.created_at,
      'email', (select u.email from auth.users u where u.id = p.user_id)) x
    from public.payments p order by p.created_at desc limit 200) s);
end $$;
revoke all on function public.staff_payments() from public, anon;
grant execute on function public.staff_payments() to authenticated;

-- Trade listings: once payments are checked, the £9.99 + VAT fee (£11.99) must be a real, unused payment.
create or replace function public.trade_add(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare me public.partners := private.trade_me(); fee text; l public.trade_listings; ph jsonb := '[]'::jsonb;
begin
  if (select count(*) from public.trade_listings where seller_id = me.id and created_at > now() - interval '1 hour') >= 30 then raise exception 'too_many'; end if;
  fee := case when me.role = 'dealer' and private.trade_used(me.id) < 5 then 'free'
              when coalesce((p->>'paid')::boolean, false) then 'paid' end;
  if fee is null then raise exception 'fee_due'; end if;
  if fee = 'paid' and (select private.pay_verify()) then
    perform private.pay_use(p->>'pay_ref', 11.99, 'Trade listing ' || left(upper(regexp_replace(coalesce(p->>'reg',''), '[^A-Za-z0-9]', '', 'g')), 8));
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
