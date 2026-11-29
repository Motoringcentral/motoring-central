-- 30 Nov 2026. REFUNDS OF CARD PAYMENTS FROM ADMIN (Admin > Money > Card payments).
--
-- A card payment is a balance that is spent (see 20261129d). Money can be left on one: a booking failed after the card
-- was charged, or the customer paid for something the page does not yet hand to the server. An owner can now send what
-- is left back to the card. The "pay-refund" function on our server does it in three steps so the books always agree
-- with Stripe:
--   1. pay_srv_refund_hold  marks what is left as refunded (so it cannot be spent meanwhile) and says how much;
--   2. Stripe is asked to refund that amount to the card;
--   3. if Stripe refuses, pay_srv_refund_undo puts the balance back.
-- Only what is left is refunded, never money already spent on a booking or an advert: those are refunded the way
-- they always were (Refunds due), until that is joined up too.
-- payments.refunded is how much has gone back to the card; it is counted in "spent" as well, so nothing else has to
-- change to keep refunded money from being spent.

alter table public.payments add column if not exists refunded numeric(10,2) not null default 0;
alter table public.payments drop constraint if exists payments_refunded_ok;
alter table public.payments add constraint payments_refunded_ok check (refunded >= 0 and refunded <= spent);

create or replace function public.pay_srv_refund_hold(p_ref text, p_staff uuid) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare pay public.payments; left_over numeric;
begin
  if not exists (select 1 from public.staff s where s.user_id = p_staff and s.level = 'owner') then raise exception 'not_owner'; end if;
  select * into pay from public.payments where ref = upper(btrim(coalesce(p_ref, ''))) for update;
  if not found then raise exception 'payment_not_found'; end if;
  if pay.status <> 'paid' or pay.stripe_pi is null then raise exception 'payment_not_paid'; end if;
  left_over := pay.amount - pay.spent;
  if left_over <= 0 then raise exception 'nothing_left'; end if;
  update public.payments set spent = amount, refunded = refunded + left_over, used_at = coalesce(used_at, now()),
    used_for = left(concat_ws('; ', nullif(used_for, ''), 'Refunded to the card'), 400) where id = pay.id;
  insert into public.payment_uses (payment_id, amount, what) values (pay.id, left_over, 'Refunded to the card by staff');
  return jsonb_build_object('id', pay.id, 'ref', pay.ref, 'stripe_pi', pay.stripe_pi, 'amount', left_over,
    'refunded_total', pay.refunded + left_over, 'livemode', pay.livemode);
end $fn$;

create or replace function public.pay_srv_refund_undo(p_ref text, p_amount numeric) returns void
language plpgsql security definer set search_path = '' as $fn$
declare pay public.payments;
begin
  select * into pay from public.payments where ref = upper(btrim(coalesce(p_ref, ''))) for update;
  if not found or p_amount is null or p_amount <= 0 or pay.refunded < p_amount then return; end if;
  update public.payments set spent = spent - p_amount, refunded = refunded - p_amount where id = pay.id;
  insert into public.payment_uses (payment_id, amount, what) values (pay.id, -p_amount, 'Refund did not go through: put back');
end $fn$;

revoke all on function public.pay_srv_refund_hold(text, uuid) from public, anon, authenticated;
revoke all on function public.pay_srv_refund_undo(text, numeric) from public, anon, authenticated;
grant execute on function public.pay_srv_refund_hold(text, uuid) to service_role;
grant execute on function public.pay_srv_refund_undo(text, numeric) to service_role;

-- payment_uses.amount may now be negative (a refund put back)
alter table public.payment_uses drop constraint if exists payment_uses_amount_check;

create or replace function public.staff_payments() returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
begin
  if not (select private.is_staff()) then raise exception 'not_staff'; end if;
  return (select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select jsonb_build_object('ref', p.ref, 'kind', p.kind, 'descr', p.descr, 'amount', p.amount, 'spent', p.spent,
      'refunded', p.refunded, 'left', case when p.status = 'paid' then p.amount - p.spent else 0 end,
      'status', p.status, 'test', not p.livemode,
      'paid_at', p.paid_at, 'used_for', p.used_for, 'used_at', p.used_at, 'created_at', p.created_at,
      'email', (select u.email from auth.users u where u.id = p.user_id)) x
    from public.payments p
    where p.status <> 'pending' or p.created_at > now() - interval '2 days'
    order by (p.status = 'paid' and p.amount - p.spent > 0) desc, p.created_at desc limit 300) s);
end $fn$;

-- The Admin "To do" list counts card payments with money not used (paid over an hour ago, so one that is being
-- used this minute is not flagged).
create or replace function public.staff_counts() returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
begin
  if not (select private.is_staff()) then raise exception 'not_staff'; end if;
  return jsonb_build_object(
    'refunds', (select count(*) from public.bookings where refund_status = 'due'),
    'refunds_total', (select coalesce(sum(refund_amount), 0) from public.bookings where refund_status = 'due'),
    'payments_unused', (select count(*) from public.payments where status = 'paid' and amount - spent > 0 and paid_at < now() - interval '1 hour'),
    'messages', (select count(*) from public.contact_messages where kind = 'message' and status in ('new','in_progress','escalated')),
    'complaints', (select count(*) from public.contact_messages where kind = 'complaint' and status in ('new','in_progress','escalated')),
    'complaints_late', (select count(*) from public.contact_messages where kind = 'complaint' and status in ('new','in_progress','escalated') and respond_by < current_date),
    'lessons_unpaid', (select count(*) from public.bookings where kind = 'Driving lesson' and status = 'confirmed' and details->>'unpaid' = 'true'),
    'demos', (select count(*) from public.demo_requests where status = 'new'),
    'business', (select count(*) from public.business_accounts where status = 'pending'),
    'business_topups', (select count(*) from public.business_topups where status = 'pending' and method = 'bank'));
end $fn$;
