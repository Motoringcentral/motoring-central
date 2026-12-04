-- Proof videos for hand car washes (owner, 4 Dec 2026): "a quick video option that the car wash adds to the completed
-- job as proof of wash and vehicle condition, logged with the QR code, protecting our partners from unfair reviews
-- and claims".
--   - On "Today's wash passes" each pass has "Video before" (the car's condition when it arrives) and, once Done,
--     "Video after" (proof of the wash). Each is a short clip (up to 20 seconds, no sound) filmed in the page.
--   - Each clip is tied to the pass (its id, number plate and reference), with the server's time and whether the pass
--     was found by scanning the driver's QR code or by typing the code or plate.
--   - The file is kept in a private store (bucket "wash-videos"). Only the car wash that filmed it and our team can
--     watch it, through a link that works for 10 minutes. Drivers do not see it; our team can use it to settle a claim
--     or check an unfair review.
--   - Kept 90 days, or 1 year when the driver said the wash was not done, the payout is held, or the job got a 1 or 2
--     star review. Then the daily tidy ("wash-videos-tidy" function) deletes the file and its record.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('wash-videos', 'wash-videos', false, 20971520, array['video/webm', 'video/mp4', 'video/quicktime'])
on conflict (id) do nothing;

create table if not exists public.wash_videos (
  id bigint generated always as identity primary key,
  booking_id uuid not null references public.bookings(id) on delete cascade,
  partner_id uuid not null,
  stage text not null check (stage in ('before', 'after')),
  path text not null unique,
  bytes int,
  secs numeric(5,1),
  via text not null default 'typed' check (via in ('qr', 'typed')),
  reg text,
  taken_at timestamptz not null default now(),
  unique (booking_id, stage));
alter table public.wash_videos enable row level security;
revoke all on public.wash_videos from public, anon, authenticated;

-- files replaced by a new clip, waiting for the tidy to delete them
create table if not exists private.wash_video_trash (path text primary key, at timestamptz not null default now());
revoke all on private.wash_video_trash from public, anon, authenticated;

-- may this car wash upload this file? Name: <partner id>/<pass id>/<before|after>-<number>.<webm|mp4|mov>
create or replace function private.wash_video_can_upload(p_name text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare uid uuid := (select auth.uid()); m text[]; b public.bookings;
begin
  m := regexp_match(coalesce(p_name, ''), '^([0-9a-f-]{36})/([0-9a-f-]{36})/(before|after)-[0-9]{1,16}\.(webm|mp4|mov)$');
  if m is null or uid is null or m[1] <> uid::text then return false; end if;
  if not exists (select 1 from public.partners where id = uid and role = 'carwash' and status = 'approved') then return false; end if;
  select * into b from public.bookings where id = m[2]::uuid and partner_id = uid and kind = 'Car wash' and paid;
  if not found then return false; end if;
  if m[3] = 'before' then return b.status in ('confirmed', 'done') and (b.status = 'confirmed' or (b.details->>'done_at')::timestamptz > now() - interval '2 hours'); end if;
  return b.status = 'done' and (b.details->>'done_at')::timestamptz > now() - interval '2 hours';
end $$;
revoke all on function private.wash_video_can_upload(text) from public, anon;
grant execute on function private.wash_video_can_upload(text) to authenticated;

drop policy if exists "wash videos: car wash uploads own" on storage.objects;
create policy "wash videos: car wash uploads own" on storage.objects for insert to authenticated
  with check (bucket_id = 'wash-videos' and (select private.wash_video_can_upload(name)));
drop policy if exists "wash videos: car wash or staff watch" on storage.objects;
create policy "wash videos: car wash or staff watch" on storage.objects for select to authenticated
  using (bucket_id = 'wash-videos' and ((storage.foldername(name))[1] = (select auth.uid())::text or (select private.is_staff())));

-- after the upload: record the clip against the pass (a new clip of the same stage replaces the old one)
create or replace function public.wash_video_saved(p_id uuid, p_stage text, p_path text, p_secs numeric default null, p_via text default 'typed')
returns jsonb language plpgsql security definer set search_path = '' as $$
declare uid uuid := (select auth.uid()); b public.bookings; o storage.objects; old text;
begin
  if p_stage not in ('before', 'after') then raise exception 'bad_stage'; end if;
  if coalesce(p_path, '') not like uid::text || '/' || p_id::text || '/' || p_stage || '-%' then raise exception 'bad_path'; end if;
  select * into b from public.bookings where id = p_id and partner_id = uid and kind = 'Car wash';
  if not found then raise exception 'not_found'; end if;
  select * into o from storage.objects where bucket_id = 'wash-videos' and name = p_path;
  if o.id is null then raise exception 'no_file'; end if;
  select path into old from public.wash_videos where booking_id = p_id and stage = p_stage;
  insert into public.wash_videos as w (booking_id, partner_id, stage, path, bytes, secs, via, reg)
  values (p_id, uid, p_stage, p_path, (o.metadata->>'size')::int, least(greatest(coalesce(p_secs, 0), 0), 999),
          case when p_via = 'qr' then 'qr' else 'typed' end, b.details->>'reg')
  on conflict (booking_id, stage) do update set path = excluded.path, bytes = excluded.bytes, secs = excluded.secs,
    via = case when w.via = 'qr' then 'qr' else excluded.via end, taken_at = now();
  if old is not null and old <> p_path then insert into private.wash_video_trash (path) values (old) on conflict do nothing; end if;
  return jsonb_build_object('ok', true, 'stage', p_stage);
end $$;
revoke all on function public.wash_video_saved(uuid, text, text, numeric, text) from public, anon;
grant execute on function public.wash_video_saved(uuid, text, text, numeric, text) to authenticated;

-- the clips of one pass, for the car wash that filmed them or our team (the page then asks storage for a 10-minute link)
create or replace function public.wash_videos_for(p_booking uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare uid uuid := (select auth.uid());
begin
  if not (select private.is_staff()) and not exists (select 1 from public.bookings where id = p_booking and partner_id = uid) then raise exception 'not_allowed'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('stage', v.stage, 'path', v.path, 'taken_at', v.taken_at, 'secs', v.secs, 'via', v.via,
      'reg', v.reg, 'ref', upper(left(v.booking_id::text, 8)), 'partner', b.partner_name) order by v.stage desc), '[]'::jsonb)
    from public.wash_videos v join public.bookings b on b.id = v.booking_id where v.booking_id = p_booking);
end $$;
revoke all on function public.wash_videos_for(uuid) from public, anon;
grant execute on function public.wash_videos_for(uuid) to authenticated;

-- staff: which reviewed jobs have proof videos (for "Reviews: hide unfair ones")
create or replace function public.staff_review_videos() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not (select private.is_staff()) then raise exception 'not_staff'; end if;
  return (select coalesce(jsonb_agg(distinct r.id), '[]'::jsonb) from public.partner_reviews r join public.wash_videos v on v.booking_id = r.booking_id);
end $$;
revoke all on function public.staff_review_videos() from public, anon;
grant execute on function public.staff_review_videos() to authenticated;

-- the kiosk list: which clips each pass has
do $$ declare d text := pg_get_functiondef('public.my_wash_passes()'::regprocedure);
  o text := '''photo'', exists (select 1 from public.wash_photos ph where ph.booking_id = b.id)) order by b.made_at)';
  n text := '''photo'', exists (select 1 from public.wash_photos ph where ph.booking_id = b.id), ''videos'', (select coalesce(jsonb_agg(v.stage), ''[]''::jsonb) from public.wash_videos v where v.booking_id = b.id)) order by b.made_at)';
begin
  if position('wash_videos' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'my_wash_passes anchor not found once'; end if;
  execute replace(d, o, n);
end $$;

-- our team's list of passes: which clips each pass has
do $$ declare d text := pg_get_functiondef('public.staff_wash_passes(date)'::regprocedure);
  o text := '''photo'', exists (select 1 from public.wash_photos ph where ph.booking_id = b.id),';
  n text := '''photo'', exists (select 1 from public.wash_photos ph where ph.booking_id = b.id), ''videos'', (select coalesce(jsonb_agg(v.stage), ''[]''::jsonb) from public.wash_videos v where v.booking_id = b.id),';
begin
  if position('wash_videos' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'staff_wash_passes anchor not found once'; end if;
  execute replace(d, o, n);
end $$;

-- the daily tidy (run by the "wash-videos-tidy" function with the server's key): files to delete
create or replace function public.srv_wash_videos_old() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(p), '[]'::jsonb) from (
    (select path p from private.wash_video_trash limit 500)
    union all
    (select v.path from public.wash_videos v join public.bookings b on b.id = v.booking_id
      where v.taken_at < now() - case when b.details->>'ok' = 'false' or coalesce((b.details->>'held')::boolean, false)
              or exists (select 1 from public.partner_reviews r where r.booking_id = b.id and r.rating <= 2)
            then interval '1 year' else interval '90 days' end
      limit 500)) x $$;
-- a pass deleted with its clips (cascade): its files go to the tidy too
create or replace function private.wash_video_to_trash() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into private.wash_video_trash (path) values (old.path) on conflict do nothing;
  return null;
end $$;
drop trigger if exists wash_videos_trash on public.wash_videos;
create trigger wash_videos_trash after delete on public.wash_videos for each row execute function private.wash_video_to_trash();
-- once the files are deleted: remove their records (the trigger above puts them on the list, so clear it last)
create or replace function public.srv_wash_videos_gone(p_paths text[]) returns int
language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  delete from public.wash_videos where path = any(p_paths);
  get diagnostics n = row_count;
  delete from private.wash_video_trash where path = any(p_paths);
  return n;
end $$;
revoke all on function public.srv_wash_videos_old(), public.srv_wash_videos_gone(text[]), private.wash_video_to_trash() from public, anon, authenticated;
grant execute on function public.srv_wash_videos_old(), public.srv_wash_videos_gone(text[]) to service_role;

create or replace function private.kick_wash_videos_tidy() returns void
language plpgsql security definer set search_path = '' as $$
declare k text;
begin
  if public.srv_wash_videos_old() = '[]'::jsonb then return; end if;
  select decrypted_secret into k from vault.decrypted_secrets where name = 'notify_cron_secret';
  if k is null then return; end if;
  perform net.http_post(url := 'https://hctboldpuyztugpwexdy.supabase.co/functions/v1/wash-videos-tidy',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-cron-key', k), body := '{}'::jsonb, timeout_milliseconds := 60000);
exception when others then raise warning 'wash videos tidy kick failed: %', sqlerrm;
end $$;
revoke all on function private.kick_wash_videos_tidy() from public, anon, authenticated;
select cron.unschedule('wash-videos-tidy') where exists (select 1 from cron.job where jobname = 'wash-videos-tidy');
select cron.schedule('wash-videos-tidy', '35 4 * * *', 'select private.kick_wash_videos_tidy()');
