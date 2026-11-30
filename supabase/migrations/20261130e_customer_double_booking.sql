-- 30 Nov 2026. NO DOUBLE BOOKINGS FOR ORDINARY CUSTOMERS (business accounts got this on 29 Nov).
-- A customer cannot book the same vehicle twice for: an MOT while one is still to come; or a valet or alloy wheel
-- repair on the same day as one already booked. booking_clash lets the page warn BEFORE the card is charged;
-- book_mot and book_priced refuse again on the server ('double_booked') before taking the payment.
-- Bookings made by a business account are checked by their own rule (biz_clash), not this one.
create or replace function private.cust_clash(p_user uuid, p_kind text, p_reg text, p_day date) returns public.bookings
language sql stable security definer set search_path = '' as $fn$
  select b.* from public.bookings b
  where b.customer_id = p_user and b.kind = p_kind and b.status = 'confirmed'
    and length(regexp_replace(upper(coalesce(p_reg,'')), '[^A-Z0-9]', '', 'g')) >= 2
    and regexp_replace(upper(coalesce(b.vehicle->>'reg','')), '[^A-Z0-9]', '', 'g') = regexp_replace(upper(coalesce(p_reg,'')), '[^A-Z0-9]', '', 'g')
    and case when p_kind = 'MOT' then b.slot_day >= (now() at time zone 'Europe/London')::date
             else p_day is not null and b.slot_day = p_day end
  order by b.slot_day limit 1
$fn$;

create or replace function private.cust_clash_stop(p_user uuid, p_kind text, p_reg text, p_day date) returns void
language plpgsql security definer set search_path = '' as $fn$
begin
  if coalesce(current_setting('mc.paid_by', true), '') = 'business' then return; end if;
  if (private.cust_clash(p_user, p_kind, p_reg, p_day)).id is not null then raise exception 'double_booked'; end if;
end $fn$;

create or replace function public.booking_clash(p_kind text, p_reg text, p_day date default null) returns jsonb
language sql stable security definer set search_path = '' as $fn$
  select case when c.id is null then null else jsonb_build_object('kind', c.kind, 'day', c.slot_day, 'partner', c.partner_name,
    'reg', upper(coalesce(c.vehicle->>'reg',''))) end
  from (select (private.cust_clash((select auth.uid()), p_kind, p_reg, p_day)).*) c
$fn$;
revoke all on function public.booking_clash(text, text, date) from public, anon;
grant execute on function public.booking_clash(text, text, date) to authenticated, service_role;

do $do$
declare d text; a text; b text;
begin
  d := pg_get_functiondef('public.book_mot(uuid,date,integer,text,text,jsonb,text,timestamptz,text)'::regprocedure);
  a := '  pref := private.pay_booking(uid, p_ref, mx,';
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'book_mot: anchor not found once'; end if;
  execute replace(d, a, E'  perform private.cust_clash_stop(uid, ''MOT'', coalesce(nullif(p_reg,''''), p_vehicle->>''reg''), p_day);\n' || a);
  d := pg_get_functiondef('public.book_priced(text,uuid,jsonb,text,jsonb,date,text)'::regprocedure);
  a := '  pref := private.pay_booking((select auth.uid()), p_ref, price + fee,';
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'book_priced: anchor not found once'; end if;
  execute replace(d, a, E'  perform private.cust_clash_stop((select auth.uid()), p_kind, p_vehicle->>''reg'', d);\n' || a);
end $do$;
