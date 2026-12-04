-- Car washes (owner, 4 Dec 2026): "Open now" and "How busy", and ratings and reviews.
-- How busy: the car wash taps Quiet, Busy or Very busy on its kiosk screen (set_wash_busy). Drivers see it for 3 hours
-- after it was set (then it is out of date and not shown). Open now is worked out on the page from the opening hours.
-- Reviews: the existing partner_reviews (one per booking, for a booking that is done, written by its customer, hidden
-- by staff if unfair). A done wash pass can be reviewed. partner_directory gains the car wash's average rating and count.

create or replace function public.set_wash_busy(p_level text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare uid uuid := (select auth.uid()); b jsonb;
begin
  if not exists (select 1 from public.partners where id = uid and role = 'carwash' and status = 'approved') then raise exception 'not_partner'; end if;
  if p_level is not null and p_level not in ('quiet', 'busy', 'very_busy') then raise exception 'bad_level'; end if;
  b := case when p_level is null then null else jsonb_build_object('level', p_level, 'at', now()) end;
  update public.partners set details = case when b is null then coalesce(details, '{}'::jsonb) - 'busy' else coalesce(details, '{}'::jsonb) || jsonb_build_object('busy', b) end
    where id = uid;
  return coalesce(b, '{}'::jsonb);
end $$;
revoke all on function public.set_wash_busy(text) from public, anon;
grant execute on function public.set_wash_busy(text) to authenticated;

-- directory: how busy (while fresh) and the average rating, for car washes
do $$ declare d text := pg_get_viewdef('public.partner_directory'::regclass);
  o text := ') AS info';
  n text := ') || CASE WHEN (role = ''carwash''::text) THEN jsonb_strip_nulls(jsonb_build_object(''busy'', CASE WHEN (((details -> ''busy''::text) ->> ''at''::text))::timestamptz > (now() - ''03:00:00''::interval) THEN ((details -> ''busy''::text) -> ''level''::text) ELSE NULL::jsonb END, ''stars'', ( SELECT round(avg(r.rating), 1) FROM partner_reviews r WHERE ((r.partner_id = partners.id) AND (NOT r.hidden))), ''reviews'', ( SELECT count(*) FROM partner_reviews r WHERE ((r.partner_id = partners.id) AND (NOT r.hidden))))) ELSE ''{}''::jsonb END AS info';
begin
  if position('''busy''' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'partner_directory anchor not found once'; end if;
  execute 'create or replace view public.partner_directory as ' || replace(d, o, n);
end $$;

-- the car wash's own kiosk: its busy setting
create or replace function public.my_wash_busy() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(details->'busy', '{}'::jsonb) from public.partners where id = (select auth.uid()) and role = 'carwash' $$;
revoke all on function public.my_wash_busy() from public, anon;
grant execute on function public.my_wash_busy() to authenticated;

-- the driver's passes: whether they have reviewed it, and their stars
create or replace function public.my_wash_passes_customer() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'partner', b.partner_name, 'partner_id', b.partner_id,
      'site', b.details->>'site', 'siteLoc', b.details->'siteLoc', 'phone', g.phone,
      'logo', case when g.details->>'logoUrl' ~ '^https://[^\s"<>]+$' and length(g.details->>'logoUrl') <= 500 then g.details->>'logoUrl' end,
      'code', case when b.status = 'confirmed' then b.details->>'code' end, 'reg', b.details->>'reg', 'wash', b.details->>'wash',
      'size', b.details->>'size_name', 'price', b.price_total, 'status', b.status, 'made_at', b.made_at,
      'valid_until', b.details->>'valid_until', 'done_at', b.details->>'done_at', 'ok', b.details->'ok', 'cancel_reason', b.cancel_reason,
      'refund_amount', b.refund_amount, 'refund_status', b.refund_status,
      'stars', (select r.rating from public.partner_reviews r where r.booking_id = b.id)) order by b.made_at desc), '[]'::jsonb)
  from public.bookings b left join public.partners g on g.id = b.partner_id
  where b.customer_id = (select auth.uid()) and b.kind = 'Car wash' and b.made_at > now() - interval '60 days' $$;
