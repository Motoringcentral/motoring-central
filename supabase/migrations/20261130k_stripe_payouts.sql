-- APPLIED 30 Nov (stripe_payouts_20261130k, then stripe_payouts_tries_20261130k, both in this text).
-- 30 Nov 2026. PARTNERS ARE PAID THROUGH STRIPE (owner's decision; the Stripe cost is ours, nothing is taken from them).
-- This sits on top of the weekly payouts that already exist (payouts, staff_build_payouts, staff_set_payout):
--   * a partner sets up payouts once, in Stripe's own form (identity and bank details). We keep only their Stripe
--     account id and whether it is ready (private.partner_stripe);
--   * on Admin > Money > Weekly payouts an owner presses "Pay with Stripe" on a line. The "partner-payouts" function
--     holds the line (payout_srv_hold), sends the money from our Stripe balance to the partner's Stripe account
--     (a Transfer), and marks it paid (payout_srv_done) or puts it back with the reason (payout_srv_fail).
--     Stripe then pays it into the partner's bank account by itself.
--   * a partner who has not set up Stripe is paid by bank transfer and marked paid by hand, as before.
-- A line paid through Stripe cannot be "un-paid" on the page, because the money has gone.
create table if not exists private.partner_stripe (
  partner_id uuid primary key references public.partners(id) on delete cascade,
  account_id text unique, details_submitted boolean not null default false, payouts_enabled boolean not null default false,
  transfers_active boolean not null default false, bank_last4 text, needs text, checked_at timestamptz);
alter table public.payouts add column if not exists stripe_transfer text;
alter table public.payouts add column if not exists paying_at timestamptz;
alter table public.payouts add column if not exists pay_error text;
-- how many times Stripe has definitely refused this payout: part of the key sent to Stripe, so a try that was never
-- answered is carried on with the same key (Stripe cannot send it twice) and a refused one can be tried afresh
alter table public.payouts add column if not exists pay_tries int not null default 0;

create or replace function private.partner_stripe_ready(p_partner uuid) returns boolean
language sql stable security definer set search_path = '' as $fn$
  select coalesce((select s.account_id is not null and s.payouts_enabled and s.transfers_active from private.partner_stripe s where s.partner_id = p_partner), false)
$fn$;

-- the partner's own view, for the "Getting paid" card
create or replace function public.my_payout_account() returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
declare p public.partners; s private.partner_stripe;
begin
  select * into p from public.partners where id = (select auth.uid());
  if not found then raise exception 'not_partner'; end if;
  select * into s from private.partner_stripe where partner_id = p.id;
  return jsonb_build_object('applies', p.role <> 'dealer' and p.status = 'approved', 'started', s.account_id is not null,
    'submitted', coalesce(s.details_submitted, false), 'ready', private.partner_stripe_ready(p.id),
    'bank_last4', s.bank_last4, 'needs', s.needs, 'checked_at', s.checked_at);
end $fn$;
revoke all on function public.my_payout_account() from public, anon;
grant execute on function public.my_payout_account() to authenticated, service_role;

-- ---- server only ----
create or replace function public.payout_srv_acct_get(p_partner uuid) returns jsonb
language sql stable security definer set search_path = '' as $fn$
  select jsonb_build_object('email', p.email, 'name', p.name, 'role', p.role, 'approved', p.status = 'approved', 'account', s.account_id)
  from public.partners p left join private.partner_stripe s on s.partner_id = p.id where p.id = p_partner
$fn$;

create or replace function public.payout_srv_acct_set(p_partner uuid, p_account text, p_submitted boolean, p_payouts boolean, p_transfers boolean, p_bank text, p_needs text) returns void
language plpgsql security definer set search_path = '' as $fn$
begin
  if not exists (select 1 from public.partners where id = p_partner and role <> 'dealer') then raise exception 'not_partner'; end if;
  insert into private.partner_stripe as s (partner_id, account_id, details_submitted, payouts_enabled, transfers_active, bank_last4, needs, checked_at)
  values (p_partner, p_account, coalesce(p_submitted, false), coalesce(p_payouts, false), coalesce(p_transfers, false), left(p_bank, 4), left(p_needs, 300), now())
  on conflict (partner_id) do update set account_id = coalesce(s.account_id, excluded.account_id), details_submitted = excluded.details_submitted,
    payouts_enabled = excluded.payouts_enabled, transfers_active = excluded.transfers_active, bank_last4 = excluded.bank_last4,
    needs = excluded.needs, checked_at = now();
end $fn$;

create or replace function public.payout_srv_hold(p_id uuid, p_staff uuid) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare p public.payouts; g public.partners; s private.partner_stripe;
begin
  if not exists (select 1 from public.staff x where x.user_id = p_staff and x.level = 'owner') then raise exception 'not_owner'; end if;
  select * into p from public.payouts where id = p_id for update;
  if not found then raise exception 'payout_not_found'; end if;
  if p.stripe_transfer is not null then raise exception 'already_sent'; end if;
  if p.status <> 'due' then raise exception 'not_due'; end if;
  if coalesce(p.payout, 0) <= 0 then raise exception 'nothing_to_pay'; end if;
  if not coalesce(p.sb_agreed, false) then raise exception 'no_self_billing'; end if;
  if p.paying_at is not null and p.paying_at > now() - interval '10 minutes' then raise exception 'in_progress'; end if;
  select * into s from private.partner_stripe where partner_id = p.partner_id;
  if not private.partner_stripe_ready(p.partner_id) then raise exception 'no_stripe_account'; end if;
  select * into g from public.partners where id = p.partner_id;
  update public.payouts set paying_at = now(), pay_error = null where id = p.id;
  return jsonb_build_object('id', p.id, 'amount', p.payout, 'account', s.account_id, 'invoice_no', p.invoice_no,
    'week', p.week_start, 'partner', g.name, 'tries', p.pay_tries);
end $fn$;

create or replace function public.payout_srv_done(p_id uuid, p_transfer text) returns void
language plpgsql security definer set search_path = '' as $fn$
declare p public.payouts; g public.partners;
begin
  update public.payouts set status = 'paid', paid_at = now(), paid_ref = left('Stripe ' || p_transfer, 60), stripe_transfer = p_transfer,
    paying_at = null, pay_error = null where id = p_id and stripe_transfer is null returning * into p;
  if not found then return; end if;
  select * into g from public.partners where id = p.partner_id;
  perform private.mail(g.email, 'partner', 'Your payout for the week of ' || to_char(p.week_start, 'FMDD Mon YYYY') || ': £' || to_char(p.payout, 'FM999990.00'),
    E'Hello,\n\nWe have paid you £' || to_char(p.payout, 'FM999990.00') || ' for ' || p.jobs || ' job' || case when p.jobs = 1 then '' else 's' end ||
    ' in the week starting ' || to_char(p.week_start, 'FMDay FMDD FMMonth YYYY') ||
    E'.\n\nIt was sent through Stripe, which pays it into your bank account, usually within a few working days.' ||
    E'\n\nSelf-billing invoice: ' || coalesce(p.invoice_no,'') || E'\nPayment reference: ' || p.paid_ref ||
    E'\n\nYou can see and print the statement and invoice in your dashboard.\n\nThe Motoring Central',
    '/#dashboard', 'payout_paid', 'payout:' || p.id);
end $fn$;

create or replace function public.payout_srv_fail(p_id uuid, p_reason text) returns void
language sql security definer set search_path = '' as $fn$
  update public.payouts set paying_at = null, pay_tries = pay_tries + 1, pay_error = left(nullif(btrim(coalesce(p_reason, '')), ''), 300) where id = p_id and stripe_transfer is null
$fn$;
-- Stripe could not be reached: keep the hold's key, free the line after the usual 10 minutes, and say what to do
create or replace function public.payout_srv_unsure(p_id uuid) returns void
language sql security definer set search_path = '' as $fn$
  update public.payouts set pay_error = 'We could not confirm this with Stripe. Wait 10 minutes, then press Pay with Stripe again: it carries on with the same payment, so it cannot be sent twice.' where id = p_id and stripe_transfer is null
$fn$;
revoke all on function public.payout_srv_unsure(uuid) from public, anon, authenticated;
grant execute on function public.payout_srv_unsure(uuid) to service_role;

revoke all on function public.payout_srv_acct_get(uuid), public.payout_srv_acct_set(uuid, text, boolean, boolean, boolean, text, text),
  public.payout_srv_hold(uuid, uuid), public.payout_srv_done(uuid, text), public.payout_srv_fail(uuid, text) from public, anon, authenticated;
grant execute on function public.payout_srv_acct_get(uuid), public.payout_srv_acct_set(uuid, text, boolean, boolean, boolean, text, text),
  public.payout_srv_hold(uuid, uuid), public.payout_srv_done(uuid, text), public.payout_srv_fail(uuid, text) to service_role;

-- the staff list also says whether each partner can be paid through Stripe, and why a try failed
drop function if exists public.staff_payouts(date);
create or replace function public.staff_payouts(p_week date)
returns table(id uuid, partner_id uuid, partner_name text, partner_email text, role text, week_start date, jobs integer, customer_paid numeric, our_fees numeric,
  payout numeric, invoice_no text, vat_number text, status text, paid_at timestamptz, paid_ref text, self_billing boolean,
  stripe_ready boolean, stripe_transfer text, pay_error text)
language plpgsql stable security definer set search_path = '' as $fn$
declare wk date := p_week - ((extract(isodow from p_week)::int) - 1);
begin
  if not (select private.is_staff()) then raise exception 'not_staff'; end if;
  return query select p.id, p.partner_id, g.name, g.email, g.role, p.week_start, p.jobs, p.customer_paid, p.our_fees, p.payout,
    p.invoice_no, p.vat_number, p.status, p.paid_at, p.paid_ref, p.sb_agreed,
    private.partner_stripe_ready(p.partner_id), p.stripe_transfer, p.pay_error
  from public.payouts p join public.partners g on g.id = p.partner_id where p.week_start = wk order by g.name;
end $fn$;
revoke all on function public.staff_payouts(date) from public, anon;
grant execute on function public.staff_payouts(date) to authenticated, service_role;

-- a line paid through Stripe cannot be put back to "due" or "held": the money has gone
do $do$
declare d text; a text := $a$  if p_status not in ('due','paid','held') then raise exception 'bad_status'; end if;$a$;
begin
  d := pg_get_functiondef('public.staff_set_payout(uuid,text,text)'::regprocedure);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'staff_set_payout: anchor not found once'; end if;
  execute replace(d, a, a || E'\n  if exists (select 1 from public.payouts where id = p_id and (stripe_transfer is not null or (paying_at is not null and paying_at > now() - interval ''10 minutes''))) then raise exception ''paid_by_stripe''; end if;');
end $do$;
