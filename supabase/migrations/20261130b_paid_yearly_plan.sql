-- 30 Nov 2026. THE YEARLY DEALER PLAN IS NOW CHECKED AGAINST A REAL CARD PAYMENT.
-- dealer_go_annual() used to trust the page: it set 12 months as paid whenever it was called. It now works out the
-- price itself (the plan's monthly price x 9 months, or x 8 for a founding dealer, plus VAT) and takes that from the
-- dealer's card payment (private.pay_booking: the reference the page sends, checked for the person, the amount and
-- that it has not been used). Nothing changes while the payments switch (app_settings "payments") is off.
drop function if exists public.dealer_go_annual();
create or replace function public.dealer_go_annual(p_ref text default null) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare p public.partners; st timestamptz; pu timestamptz; mo int; price int; amt numeric; pn text; used text;
begin
  select * into p from public.partners where id = (select auth.uid()) and role = 'dealer' and status = 'approved' for update;
  if not found then raise exception 'not_dealer'; end if;
  if p.billing = 'annual' and p.paid_until > now() + interval '30 days' then raise exception 'already_annual'; end if;
  mo := case when p.founding_no is not null then 8 else 9 end;
  select d.price, d.name into price, pn from private.dealer_plan(case when p.plan ~ '^[0-4]$' then p.plan::int else 1 end) d;
  amt := round(price * mo * 1.2, 2);
  used := private.pay_booking(p.id, p_ref, amt, 'Yearly ' || pn || ' plan, ' || mo || ' months paid for 12');
  st := greatest(now(), coalesce(p.trial_ends, now()), coalesce(p.paid_until, now()));
  pu := st + interval '12 months';
  update public.partners set billing = 'annual', paid_until = pu, cancel_requested_at = null, ends_at = null where id = p.id;
  return jsonb_build_object('paid_until', pu, 'months_paid', mo, 'amount', amt, 'payment_ref', used);
end $fn$;
revoke all on function public.dealer_go_annual(text) from public, anon;
grant execute on function public.dealer_go_annual(text) to authenticated, service_role;
