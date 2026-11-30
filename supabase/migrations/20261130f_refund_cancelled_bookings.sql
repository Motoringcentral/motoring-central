-- 30 Nov 2026. REFUNDS DUE: ONE BUTTON SENDS THE MONEY BACK TO THE CARD.
-- Until now, when a cancelled booking was owed a refund, an owner refunded it in Stripe by hand and then pressed
-- "Mark refunded". The "pay-refund" function now does both for a booking that was paid by card through the site:
--   pay_srv_refund_booking_hold  checks the booking is owed a refund and finds its card payment, records the refund
--                                on the payment and marks the booking refunded, and says how much to send back;
--   (Stripe is asked to refund that amount);
--   pay_srv_refund_booking_undo  puts both back if Stripe refuses.
-- A booking with no card payment behind it (older test bookings, business-account bookings paid from a balance) answers
-- 'no_card_payment': refund those the old way and press "Mark refunded".
create or replace function public.pay_srv_refund_booking_hold(p_booking uuid, p_staff uuid) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare b public.bookings; pay public.payments; r text; amt numeric;
begin
  if not exists (select 1 from public.staff s where s.user_id = p_staff and s.level = 'owner') then raise exception 'not_owner'; end if;
  select * into b from public.bookings where id = p_booking for update;
  if not found then raise exception 'booking_not_found'; end if;
  amt := round(coalesce(b.refund_amount, 0), 2);
  if b.refund_status is distinct from 'due' or amt <= 0 then raise exception 'nothing_due'; end if;
  r := coalesce(nullif(upper(btrim(b.payment_ref)), ''), case when upper(btrim(coalesce(b.details->>'paid',''))) ~ '^PAY-[A-Z0-9]{6,20}$' then upper(btrim(b.details->>'paid')) end);
  if r is null then raise exception 'no_card_payment'; end if;
  select * into pay from public.payments where ref = r and user_id = b.customer_id for update;
  if not found then raise exception 'no_card_payment'; end if;
  if pay.status <> 'paid' or pay.stripe_pi is null then raise exception 'payment_not_paid'; end if;
  if pay.spent - pay.refunded < amt then raise exception 'refund_too_big'; end if;
  update public.payments set refunded = refunded + amt,
    used_for = left(concat_ws('; ', nullif(used_for, ''), 'Refunded ' || amt || ' (booking cancelled)'), 400) where id = pay.id;
  insert into public.payment_uses (payment_id, amount, what) values (pay.id, amt, left('Refunded to the card: cancelled ' || b.kind || ' booking ' || upper(left(b.id::text, 8)), 200));
  update public.bookings set refund_status = 'refunded' where id = b.id;
  return jsonb_build_object('id', pay.id, 'ref', pay.ref, 'stripe_pi', pay.stripe_pi, 'amount', amt,
    'refunded_total', pay.refunded + amt, 'livemode', pay.livemode, 'booking', b.id);
end $fn$;

create or replace function public.pay_srv_refund_booking_undo(p_booking uuid, p_ref text, p_amount numeric) returns void
language plpgsql security definer set search_path = '' as $fn$
declare pay public.payments;
begin
  select * into pay from public.payments where ref = upper(btrim(coalesce(p_ref, ''))) for update;
  if not found or p_amount is null or p_amount <= 0 or pay.refunded < p_amount then return; end if;
  update public.payments set refunded = refunded - p_amount where id = pay.id;
  insert into public.payment_uses (payment_id, amount, what) values (pay.id, -p_amount, 'Refund did not go through: put back');
  update public.bookings set refund_status = 'due' where id = p_booking and refund_status = 'refunded';
end $fn$;

revoke all on function public.pay_srv_refund_booking_hold(uuid, uuid), public.pay_srv_refund_booking_undo(uuid, text, numeric) from public, anon, authenticated;
grant execute on function public.pay_srv_refund_booking_hold(uuid, uuid), public.pay_srv_refund_booking_undo(uuid, text, numeric) to service_role;
