-- 30 Nov 2026. THE JOBS BOARD LIVES IN THE DATABASE, AND THE ADVERT FEE IS CHECKED AGAINST A REAL CARD PAYMENT.
-- Until now a partner's job advert was kept only on their own screen (an older store that is not connected), and an
-- application went nowhere. Now:
--   job_post    an approved partner posts an advert. The fee (9.99 + VAT = 11.99) is worked out here and taken from
--               their card payment (private.pay_booking). It runs 90 days.
--   jobs_live   anyone: the live adverts.
--   job_remove  the owner (or staff) takes an advert down. No refund (as the page says: one payment, no renewal).
--   job_apply   anyone: apply. The employer is emailed the applicant's details. Limits stop it being used for spam.
--   my_job_applications  the employer: applications to their adverts, newest first.
--   staff_jobs  staff: every advert with its number of applications.
-- Both tables are closed to direct access; everything goes through these functions.
create table if not exists public.job_ads (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null references public.partners(id) on delete cascade,
  employer text not null, title text not null, category text not null default '', town text not null, hours text not null default 'Full time',
  pay_lo numeric(10,2) not null default 0, pay_hi numeric(10,2) not null default 0, pay_per text not null default 'year' check (pay_per in ('year','hour','day')),
  descr text not null, need text[] not null default '{}', perks text[] not null default '{}',
  posted_at timestamptz not null default now(), expires_at timestamptz not null default now() + interval '90 days',
  status text not null default 'live' check (status in ('live','removed')), removed_at timestamptz, removed_by uuid, removed_reason text,
  payment_ref text);
create index if not exists job_ads_live on public.job_ads (expires_at) where status = 'live';
create index if not exists job_ads_owner on public.job_ads (owner);
create table if not exists public.job_applications (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references public.job_ads(id) on delete cascade,
  user_id uuid, name text not null, phone text not null, email text not null, message text not null,
  created_at timestamptz not null default now());
create index if not exists job_applications_job on public.job_applications (job_id, created_at desc);
create index if not exists job_applications_email on public.job_applications (lower(email), created_at desc);
alter table public.job_ads enable row level security;
alter table public.job_applications enable row level security;
revoke all on public.job_ads, public.job_applications from anon, authenticated;

create or replace function private.job_json(j public.job_ads, p_me uuid) returns jsonb
language sql stable set search_path = '' as $fn$
  select jsonb_build_object('sid', j.id, 't', j.title, 'c', j.category, 'e', j.employer, 'town', j.town, 'h', j.hours,
    'lo', j.pay_lo, 'hi', j.pay_hi, 'per', j.pay_per, 'd', j.descr, 'need', to_jsonb(j.need), 'perks', to_jsonb(j.perks),
    'posted', (extract(epoch from j.posted_at) * 1000)::bigint, 'ends', (extract(epoch from j.expires_at) * 1000)::bigint,
    'owner', case when j.owner = p_me then 'me' else 'x' end)
$fn$;

create or replace function public.jobs_live() returns jsonb
language sql stable security definer set search_path = '' as $fn$
  select coalesce(jsonb_agg(private.job_json(j, (select auth.uid())) order by j.posted_at desc), '[]'::jsonb)
  from (select * from public.job_ads where status = 'live' and expires_at > now() order by posted_at desc limit 300) j
$fn$;

create or replace function public.job_post(p jsonb, p_ref text default null) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare me public.partners; fee numeric := 11.99; used text; j public.job_ads;
  t text := btrim(coalesce(p->>'t','')); town text := btrim(coalesce(p->>'town','')); d text := btrim(coalesce(p->>'d',''));
  lo numeric := coalesce(nullif(p->>'lo','')::numeric, 0); hi numeric := coalesce(nullif(p->>'hi','')::numeric, 0);
  per text := coalesce(nullif(p->>'per',''), 'year');
begin
  select * into me from public.partners where id = (select auth.uid()) and status = 'approved';
  if not found then raise exception 'not_partner'; end if;
  if length(t) < 3 or length(t) > 120 then raise exception 'bad_title'; end if;
  if length(town) < 2 or length(town) > 80 then raise exception 'bad_town'; end if;
  if length(d) < 30 or length(d) > 4000 then raise exception 'bad_description'; end if;
  if per not in ('year','hour','day') or lo < 0 or hi < 0 or (lo = 0 and hi = 0) or (lo > 0 and hi > 0 and hi < lo) or greatest(lo, hi) > 1000000 then raise exception 'bad_pay'; end if;
  if (select count(*) from public.job_ads where owner = me.id and status = 'live' and expires_at > now()) >= 20 then raise exception 'too_many'; end if;
  used := private.pay_booking(me.id, p_ref, fee, 'Job advert: ' || left(t, 80));
  insert into public.job_ads (owner, employer, title, category, town, hours, pay_lo, pay_hi, pay_per, descr, need, perks, payment_ref)
  values (me.id, me.name, t, left(coalesce(p->>'c',''), 80), town, left(coalesce(nullif(p->>'h',''),'Full time'), 40), round(lo,2), round(hi,2), per, d,
    coalesce((select array_agg(left(btrim(x), 200)) from (select jsonb_array_elements_text(case when jsonb_typeof(p->'need') = 'array' then p->'need' else '[]'::jsonb end) x limit 8) q where btrim(x) <> ''), '{}'),
    coalesce((select array_agg(left(btrim(x), 200)) from (select jsonb_array_elements_text(case when jsonb_typeof(p->'perks') = 'array' then p->'perks' else '[]'::jsonb end) x limit 8) q where btrim(x) <> ''), '{}'),
    used)
  returning * into j;
  return private.job_json(j, me.id);
end $fn$;

create or replace function public.job_remove(p_id uuid, p_reason text default null) returns void
language plpgsql security definer set search_path = '' as $fn$
declare j public.job_ads; staff boolean := (select private.is_staff());
begin
  select * into j from public.job_ads where id = p_id for update;
  if not found then raise exception 'not_found'; end if;
  if j.owner is distinct from (select auth.uid()) and not staff then raise exception 'not_yours'; end if;
  if j.status = 'removed' then return; end if;
  update public.job_ads set status = 'removed', removed_at = now(), removed_by = (select auth.uid()),
    removed_reason = left(nullif(btrim(coalesce(p_reason,'')),''), 400) where id = j.id;
  if staff and j.owner is distinct from (select auth.uid()) then
    perform private.mail(private.user_email(j.owner), 'partner', 'Your job advert has been taken down: ' || j.title,
      'Hello,' || E'\n\n' || 'We have taken down your job advert "' || j.title || '".' ||
      coalesce(E'\n\nReason: ' || nullif(btrim(coalesce(p_reason,'')),''), '') ||
      E'\n\nIf you think this is a mistake, reply to this email or contact us.\n\nThe Motoring Central',
      '/#jobs', 'job_removed', 'jobrm:' || j.id);
  end if;
end $fn$;

create or replace function public.job_apply(p_job uuid, p_name text, p_phone text, p_email text, p_message text) returns void
language plpgsql security definer set search_path = '' as $fn$
declare j public.job_ads; n text := btrim(coalesce(p_name,'')); ph text := btrim(coalesce(p_phone,'')); em text := lower(btrim(coalesce(p_email,''))); m text := btrim(coalesce(p_message,''));
begin
  select * into j from public.job_ads where id = p_job and status = 'live' and expires_at > now();
  if not found then raise exception 'job_closed'; end if;
  if length(n) < 2 or length(n) > 100 then raise exception 'bad_name'; end if;
  if length(regexp_replace(ph, '\D', '', 'g')) not between 10 and 15 or length(ph) > 30 then raise exception 'bad_phone'; end if;
  if em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(em) > 200 then raise exception 'bad_email'; end if;
  if length(m) < 20 or length(m) > 3000 then raise exception 'bad_message'; end if;
  if exists (select 1 from public.job_applications where job_id = j.id and lower(email) = em) then raise exception 'already_applied'; end if;
  if (select count(*) from public.job_applications where lower(email) = em and created_at > now() - interval '1 day') >= 10 then raise exception 'too_many'; end if;
  if (select count(*) from public.job_applications where job_id = j.id and created_at > now() - interval '1 day') >= 60 then raise exception 'too_many'; end if;
  if (select count(*) from public.job_applications where created_at > now() - interval '1 hour') >= 300 then raise exception 'too_many'; end if;
  insert into public.job_applications (job_id, user_id, name, phone, email, message) values (j.id, (select auth.uid()), n, ph, em, m);
  perform private.mail(private.user_email(j.owner), 'partner', 'New application for ' || j.title || ': ' || n,
    'Hello,' || E'\n\n' || n || ' has applied for your vacancy "' || j.title || '" in ' || j.town || E'.\n\nPhone: ' || ph || E'\nEmail: ' || em ||
    E'\n\nWhat they wrote:\n' || m || E'\n\nPlease reply to them directly. Their details are for this vacancy only.\n\nThe Motoring Central',
    '/#jobs', 'job_application', 'jobapp:' || j.id || ':' || md5(em));
end $fn$;

create or replace function public.my_job_applications() returns jsonb
language sql stable security definer set search_path = '' as $fn$
  select coalesce(jsonb_agg(jsonb_build_object('job', j.id, 'title', j.title, 'name', a.name, 'phone', a.phone, 'email', a.email,
    'message', a.message, 'at', a.created_at) order by a.created_at desc), '[]'::jsonb)
  from public.job_applications a join public.job_ads j on j.id = a.job_id
  where j.owner = (select auth.uid()) and a.created_at > now() - interval '120 days'
$fn$;

create or replace function public.staff_jobs() returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
begin
  if not (select private.is_staff()) then raise exception 'not_staff'; end if;
  return (select coalesce(jsonb_agg(x order by (x->>'posted_at') desc), '[]'::jsonb) from (
    select jsonb_build_object('id', j.id, 'title', j.title, 'employer', j.employer, 'town', j.town, 'hours', j.hours,
      'pay_lo', j.pay_lo, 'pay_hi', j.pay_hi, 'pay_per', j.pay_per, 'descr', j.descr, 'posted_at', j.posted_at, 'expires_at', j.expires_at,
      'status', case when j.status = 'live' and j.expires_at <= now() then 'ended' else j.status end, 'removed_reason', j.removed_reason,
      'payment_ref', j.payment_ref, 'applications', (select count(*) from public.job_applications a where a.job_id = j.id)) x
    from public.job_ads j order by j.posted_at desc limit 300) s);
end $fn$;

revoke all on function public.jobs_live(), public.job_post(jsonb, text), public.job_remove(uuid, text), public.job_apply(uuid, text, text, text, text), public.my_job_applications(), public.staff_jobs() from public, anon, authenticated;
grant execute on function public.jobs_live() to anon, authenticated, service_role;
grant execute on function public.job_apply(uuid, text, text, text, text) to anon, authenticated, service_role;
grant execute on function public.job_post(jsonb, text), public.job_remove(uuid, text), public.my_job_applications(), public.staff_jobs() to authenticated, service_role;
