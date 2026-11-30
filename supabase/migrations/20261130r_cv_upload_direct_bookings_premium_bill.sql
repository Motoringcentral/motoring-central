-- 30 Nov 2026. APPLIED. Three things from "section 4" of the owner's list.
--
-- 1. BOOKINGS ADDED STRAIGHT FROM THE PAGE. The table let any signed-in customer add a booking of any kind, marked
--    paid, at any price. The site itself only ever adds one kind that way: a bodywork quote request (no money).
--    Everything else goes through checked functions (book_mot, book_priced, book_lesson, accept_quote) or the server.
--    Now a booking added straight from the page must be a 'Bodywork quote', and can carry no money or payment.
--    This also closes "mechanic and tyre bookings made without a quote": they can only come from accept_quote.
create or replace function private.booking_direct_guard() returns trigger
language plpgsql set search_path to '' as $$
begin
  if current_user = 'authenticated' then
    if new.kind is distinct from 'Bodywork quote' then raise exception 'not_allowed'; end if;
    new.paid := false; new.payment_ref := null; new.price_total := null; new.our_share := null; new.partner_payout := null;
    new.refund_amount := null; new.refund_status := null; new.cancelled_at := null; new.cancel_reason := null; new.cancelled_by := null;
    new.slot_day := null; new.slot_start := null;
  end if;
  return new;
end $$;
drop trigger if exists bookings_a_direct on public.bookings;
create trigger bookings_a_direct before insert on public.bookings for each row execute function private.booking_direct_guard();

-- 2. DEALER PREMIUM ADVERTS ON THE BILL. The dashboard has always said the monthly bill is the plan price plus £5
--    (+ VAT) for each premium advert over the plan's free allowance, but the server only charged the plan price.
--    Now the charge is worked out on the server, from the dealer's live premium adverts on the day it is taken.
--    Free allowance: Starter 0, Standard 1, Plus 3, Pro 4, Premier 5; a founding dealer has at least 5 until two
--    months after their trial ends. (Keep these the same as DPLANS and foundAds in index.html.)
create or replace function private.dealer_premium_extras(p public.partners) returns integer
language sql stable set search_path to '' as $$
  select greatest(0,
    (select count(*)::int from public.adverts a where a.owner_id = p.id and a.status = 'live'
        and coalesce(a.data->>'featured','') = 'true' and coalesce(a.data->>'fexp','') ~ '^[0-9]{10,16}$'
        and (a.data->>'fexp')::bigint > (extract(epoch from now()) * 1000)::bigint)
    - greatest((array[0,1,3,4,5])[(case when p.plan ~ '^[0-4]$' then p.plan::int else 1 end) + 1],
        case when p.founding_no is not null and now() < coalesce(p.trial_ends, p.created_at + interval '30 days') + interval '2 months' then 5 else 0 end))
$$;
create or replace function private.dealer_month_price(p public.partners) returns numeric
language sql stable set search_path to '' as $$
  select round(((select d.price from private.dealer_plan(case when p.plan ~ '^[0-4]$' then p.plan::int else 1 end) d)
    + 5 * private.dealer_premium_extras(p)) * 1.2, 2)
$$;
-- the payment's description says so, and so does what the dealer's page is told
do $mig$
declare src text; anchor text; n int;
begin
  select pg_get_functiondef(p.oid) into src from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname = 'public' and p.proname = 'dealer_srv_charge_start';
  if position('dealer_premium_extras' in src) = 0 then
    anchor := E'''FMDD FMMonth YYYY''), 200), amt)';
    n := (length(src) - length(replace(src, anchor, ''))) / length(anchor);
    if n <> 1 then raise exception 'charge_start anchor found % times', n; end if;
    execute replace(src, anchor, E'''FMDD FMMonth YYYY'') || case when private.dealer_premium_extras(p) > 0 then '', with '' || private.dealer_premium_extras(p) || '' extra premium advert'' || case when private.dealer_premium_extras(p) = 1 then '''' else ''s'' end else '''' end, 200), amt)');
  end if;
  select pg_get_functiondef(p.oid) into src from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname = 'public' and p.proname = 'dealer_billing_state';
  if position('premium_extras' in src) = 0 then
    anchor := E'''amount'', private.dealer_month_price(p),';
    n := (length(src) - length(replace(src, anchor, ''))) / length(anchor);
    if n <> 1 then raise exception 'billing_state anchor found % times', n; end if;
    execute replace(src, anchor, anchor || E' ''premium_extras'', private.dealer_premium_extras(p),');
  end if;
end $mig$;

-- 3. CV WITH A JOB APPLICATION. Optional. PDF or Word, up to 5 MB, kept in a private store. Only the employer who
--    owns the advert (and staff) can open it, through a link that works for a few minutes.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('job-cvs', 'job-cvs', false, 5242880, array['application/pdf','application/msword','application/vnd.openxmlformats-officedocument.wordprocessingml.document'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

-- the rules ask through two small functions, because visitors cannot read the job adverts table themselves
create or replace function private.job_cv_can_add(p_name text) returns boolean
language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.job_ads j where j.id::text = split_part(p_name, '/', 1) and j.status = 'live' and j.expires_at > now())
$$;
create or replace function private.job_cv_can_read(p_name text) returns boolean
language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.job_ads j where j.id::text = split_part(p_name, '/', 1) and j.owner = (select auth.uid())) or (select private.is_staff())
$$;
grant execute on function private.job_cv_can_add(text) to anon, authenticated;
grant execute on function private.job_cv_can_read(text) to authenticated;
drop policy if exists "job cvs: applicants add" on storage.objects;
create policy "job cvs: applicants add" on storage.objects for insert to anon, authenticated
  with check (bucket_id = 'job-cvs'
    and name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|doc|docx)$'
    and (select private.job_cv_can_add(name)));
drop policy if exists "job cvs: the employer reads" on storage.objects;
create policy "job cvs: the employer reads" on storage.objects for select to authenticated
  using (bucket_id = 'job-cvs' and private.job_cv_can_read(name));

alter table public.job_applications add column if not exists cv_path text;

drop function if exists public.job_apply(uuid, text, text, text, text);
create or replace function public.job_apply(p_job uuid, p_name text, p_phone text, p_email text, p_message text, p_cv text default null) returns void
language plpgsql security definer set search_path to '' as $$
declare j public.job_ads; n text := btrim(coalesce(p_name,'')); ph text := btrim(coalesce(p_phone,'')); em text := lower(btrim(coalesce(p_email,''))); m text := btrim(coalesce(p_message,''));
  cv text := nullif(btrim(coalesce(p_cv,'')), '');
begin
  select * into j from public.job_ads where id = p_job and status = 'live' and expires_at > now();
  if not found then raise exception 'job_closed'; end if;
  if length(n) < 2 or length(n) > 100 then raise exception 'bad_name'; end if;
  if length(regexp_replace(ph, '\D', '', 'g')) not between 10 and 15 or length(ph) > 30 then raise exception 'bad_phone'; end if;
  if em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(em) > 200 then raise exception 'bad_email'; end if;
  if length(m) < 20 or length(m) > 3000 then raise exception 'bad_message'; end if;
  if cv is not null then
    if cv !~ ('^' || j.id::text || '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|doc|docx)$')
       or not exists (select 1 from storage.objects o where o.bucket_id = 'job-cvs' and o.name = cv)
       or exists (select 1 from public.job_applications a where a.cv_path = cv) then raise exception 'bad_cv'; end if;
  end if;
  if exists (select 1 from public.job_applications where job_id = j.id and lower(email) = em) then raise exception 'already_applied'; end if;
  if (select count(*) from public.job_applications where lower(email) = em and created_at > now() - interval '1 day') >= 10 then raise exception 'too_many'; end if;
  if (select count(*) from public.job_applications where job_id = j.id and created_at > now() - interval '1 day') >= 60 then raise exception 'too_many'; end if;
  if (select count(*) from public.job_applications where created_at > now() - interval '1 hour') >= 300 then raise exception 'too_many'; end if;
  insert into public.job_applications (job_id, user_id, name, phone, email, message, cv_path) values (j.id, (select auth.uid()), n, ph, em, m, cv);
  perform private.mail(private.user_email(j.owner), 'partner', 'New application for ' || j.title || ': ' || n,
    'Hello,' || E'\n\n' || n || ' has applied for your vacancy "' || j.title || '" in ' || j.town || E'.\n\nPhone: ' || ph || E'\nEmail: ' || em ||
    E'\n\nWhat they wrote:\n' || m ||
    case when cv is not null then E'\n\nThey attached a CV. To read it, log in, open Motor trade jobs and look under "Applications to your adverts".' else '' end ||
    E'\n\nPlease reply to them directly. Their details are for this vacancy only.\n\nThe Motoring Central',
    '/#jobs', 'job_application', 'jobapp:' || j.id || ':' || md5(em));
end $$;
revoke all on function public.job_apply(uuid, text, text, text, text, text) from public;
grant execute on function public.job_apply(uuid, text, text, text, text, text) to anon, authenticated;

create or replace function public.my_job_applications() returns jsonb
language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('job', j.id, 'title', j.title, 'name', a.name, 'phone', a.phone, 'email', a.email,
    'message', a.message, 'at', a.created_at, 'cv', a.cv_path) order by a.created_at desc), '[]'::jsonb)
  from public.job_applications a join public.job_ads j on j.id = a.job_id
  where j.owner = (select auth.uid()) and a.created_at > now() - interval '120 days'
$$;
