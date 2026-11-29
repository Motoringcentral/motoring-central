-- 29 Nov 2026 (late). RECOVERY AND EV CHARGING BOOKINGS ARE PAID FOR ON THE SERVER.
--
-- These two are priced and saved by the "roadside" function on our server (service role), which only asked the page for
-- any "paid" text. Rather than change and redeploy that function, the booking row itself now takes its price from the
-- customer's card payment as it is saved (private.pay_booking, see 20261129e_paid_bookings.sql): the PAY- reference the
-- page sent is in details.paid; if it is not a reference, the customer's newest unspent payment is used. No payment, no
-- booking (the function then answers "save_failed"). With app_settings "payments" verify off nothing is taken.
--
-- Only rows written by our own server for these two kinds are touched. Bookings saved by book_mot, book_priced,
-- accept_quote, book_lesson and booking_srv_add already carry their payment_ref and are left alone, and so are business
-- account bookings (other kinds, or written by the database functions themselves).
--
-- LATER: the roadside function can call public.booking_srv_add instead, to answer "not_paid" rather than "save_failed".

create or replace function private.booking_pay() returns trigger
language plpgsql security definer set search_path = '' as $fn$
begin
  if new.paid is true and new.payment_ref is null and new.kind in ('Recovery', 'EV charging')
     and coalesce((select auth.jwt()->>'role'), '') = 'service_role' and coalesce(new.price_total, 0) > 0 then
    new.payment_ref := private.pay_booking(new.customer_id, new.details->>'paid', new.price_total, new.kind || ' with ' || coalesce(new.partner_name, 'a partner'));
  end if;
  return new;
end $fn$;
revoke all on function private.booking_pay() from public, anon, authenticated;
drop trigger if exists bookings_pay on public.bookings;
create trigger bookings_pay before insert on public.bookings for each row execute function private.booking_pay();
