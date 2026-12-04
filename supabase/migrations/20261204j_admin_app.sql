-- TMC-UPD-20261204-C: the Admin console as a phone app the owner stays signed in to.
--
-- 1. Staff stay signed in on a phone, but a staff session that has not been used for 30 days is ended (checked every
--    night). Supabase's own "inactivity timeout" setting needs a paid plan and would apply to everyone, so staff
--    sessions are ended here instead. Customers and partners are not affected.
-- 2. "Sign out of all devices" uses Supabase's own global sign-out from the app; staff_sessions() lists where staff
--    are signed in, with the device type, for the staff screen.
-- 3. Because the phone stays signed in, the password is asked for again before refunds, partner payouts, staff
--    changes and deleting accounts. staff_recheck() checks it and remembers it for 5 minutes, for this session only;
--    private.need_recheck() is called by those actions and stops them without a fresh check.

-- ---------- 1. end staff sessions unused for 30 days ----------
create or replace function private.end_idle_staff_sessions()
returns integer language plpgsql security definer set search_path to '' as $$
declare n integer;
begin
  delete from auth.sessions s
   using public.staff st
   where st.user_id = s.user_id
     and coalesce(s.refreshed_at, s.updated_at::timestamp, s.created_at::timestamp) < (now() at time zone 'utc') - interval '30 days';
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function private.end_idle_staff_sessions() from public, anon, authenticated;
select cron.schedule('staff-idle-sessions', '23 3 * * *', $$select private.end_idle_staff_sessions()$$);

-- ---------- 2. where staff are signed in ----------
create or replace function public.staff_sessions()
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); own boolean;
begin
  if not (select private.is_staff()) then raise exception 'not_staff'; end if;
  own := (select private.is_owner());
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'name', coalesce(st.name, split_part(u.email, '@', 1)),
      'you', s.user_id = me,
      'this', s.id::text = coalesce((select auth.jwt()->>'session_id'), ''),
      'started', s.created_at,
      'last', coalesce(s.refreshed_at::timestamptz, s.updated_at, s.created_at),
      'agent', left(coalesce(s.user_agent, ''), 300),
      'two_step', s.aal::text = 'aal2'
    ) order by coalesce(s.refreshed_at::timestamptz, s.updated_at, s.created_at) desc)
    from auth.sessions s
    join public.staff st on st.user_id = s.user_id
    join auth.users u on u.id = s.user_id
    where own or s.user_id = me), '[]'::jsonb);
end $$;
revoke all on function public.staff_sessions() from public, anon;
grant execute on function public.staff_sessions() to authenticated;

-- ---------- 3. the password again before money, staff and delete actions ----------
create table if not exists private.staff_rechecks (
  id bigint generated always as identity primary key,
  user_id uuid not null,
  session_id uuid,
  ok boolean not null,
  at timestamptz not null default now()
);
create index if not exists staff_rechecks_user_at on private.staff_rechecks (user_id, at desc);

create or replace function public.staff_recheck(p_password text)
returns jsonb language plpgsql volatile security definer set search_path to '' as $$
declare me uuid := (select auth.uid()); sid uuid; good boolean;
begin
  if not (select private.is_staff()) then raise exception 'not_staff'; end if;
  if (select count(*) from private.staff_rechecks where user_id = me and not ok and at > now() - interval '15 minutes') >= 5 then
    raise exception 'too_many';
  end if;
  begin sid := nullif((select auth.jwt()->>'session_id'), '')::uuid; exception when others then sid := null; end;
  select u.encrypted_password is not null and u.encrypted_password <> ''
         and u.encrypted_password = extensions.crypt(coalesce(p_password, ''), u.encrypted_password)
    into good from auth.users u where u.id = me;
  good := coalesce(good, false);
  insert into private.staff_rechecks (user_id, session_id, ok) values (me, sid, good);
  delete from private.staff_rechecks where at < now() - interval '30 days';
  return jsonb_build_object('ok', good, 'minutes', 5);
end $$;
revoke all on function public.staff_recheck(text) from public, anon;
grant execute on function public.staff_recheck(text) to authenticated;

-- true when this person checked their password in this same session in the last 5 minutes
create or replace function public.staff_recheck_ok()
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from private.staff_rechecks r
                  where r.user_id = (select auth.uid()) and r.ok and r.at > now() - interval '5 minutes'
                    and r.session_id::text = coalesce((select auth.jwt()->>'session_id'), ''));
$$;
revoke all on function public.staff_recheck_ok() from public, anon;
grant execute on function public.staff_recheck_ok() to authenticated;

-- called at the start of each guarded action; the database's own jobs (no signed-in person) are not affected
create or replace function private.need_recheck()
returns void language plpgsql stable security definer set search_path to '' as $$
begin
  if (select auth.uid()) is not null and not (select public.staff_recheck_ok()) then
    raise exception 'recheck_needed';
  end if;
end $$;
revoke all on function private.need_recheck() from public, anon, authenticated;

-- the existing money, staff and account actions now call it first (one line added at the start of each)
do $$
declare
  r record; def text;
begin
  for r in select * from (values
    ('staff_mark_refunded(uuid)', 'perform private.need_recheck();'),
    ('staff_set_payout(uuid,text,text)', 'perform private.need_recheck();'),
    ('staff_build_payouts(date)', 'perform private.need_recheck();'),
    ('staff_set_auto_payouts(boolean,boolean)', 'perform private.need_recheck();'),
    ('staff_add_reviewer(text,text)', 'perform private.need_recheck();'),
    ('staff_remove(uuid)', 'perform private.need_recheck();'),
    ('staff_biz_credit(uuid,numeric,text)', 'perform private.need_recheck();'),
    ('staff_biz_adjust(uuid,numeric,text)', 'perform private.need_recheck();'),
    ('staff_biz_review(uuid,text,text)', 'if p_action = ''close'' then perform private.need_recheck(); end if;'),
    ('staff_cancel_mot(uuid,text,numeric)', 'if coalesce(p_refund, 0) > 0 then perform private.need_recheck(); end if;'),
    ('staff_cancel_roadside(uuid,text,numeric)', 'if coalesce(p_refund, 0) > 0 then perform private.need_recheck(); end if;'),
    ('staff_wash_resolve(uuid,text)', 'if p_action = ''refund'' then perform private.need_recheck(); end if;')
  ) v(fn, line) loop
    def := pg_get_functiondef(('public.' || r.fn)::regprocedure);
    if position('need_recheck' in def) > 0 then continue; end if;
    def := regexp_replace(def, '\mbegin\M', 'begin' || E'\n  -- the password again (TMC-UPD-20261204-C)\n  ' || r.line, 'i');
    execute def;
  end loop;
end $$;

-- ---------- 4. the record of recent staff sign-ins, with the type of device ----------
-- Supabase no longer keeps its own sign-in log in the database (auth.audit_log_entries is empty), so staff sign-ins
-- are noted here as they happen: when, and the browser's own description of the device. Never the password.
create table if not exists private.staff_signins (
  id bigint generated always as identity primary key,
  user_id uuid not null,
  session_id uuid,
  at timestamptz not null default now(),
  user_agent text,
  two_step boolean not null default false
);
create index if not exists staff_signins_user_at on private.staff_signins (user_id, at desc);

create or replace function private.log_staff_signin()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if exists (select 1 from public.staff s where s.user_id = new.user_id) then
    insert into private.staff_signins (user_id, session_id, at, user_agent, two_step)
    values (new.user_id, new.id, coalesce(new.created_at, now()), left(coalesce(new.user_agent, ''), 300), new.aal::text = 'aal2');
  end if;
  return null;
exception when others then return null;  -- a note that fails must never stop anyone signing in
end $$;
create or replace function private.log_staff_two_step()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if new.aal::text = 'aal2' and old.aal is distinct from new.aal then
    update private.staff_signins set two_step = true where session_id = new.id;
  end if;
  return null;
exception when others then return null;
end $$;
revoke all on function private.log_staff_signin() from public, anon, authenticated;
revoke all on function private.log_staff_two_step() from public, anon, authenticated;
drop trigger if exists staff_signin_log on auth.sessions;
create trigger staff_signin_log after insert on auth.sessions for each row execute function private.log_staff_signin();
drop trigger if exists staff_signin_two_step on auth.sessions;
create trigger staff_signin_two_step after update of aal on auth.sessions for each row execute function private.log_staff_two_step();

create or replace function public.staff_signin_log()
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare own boolean;
begin
  if not (select private.is_staff()) then raise exception 'not_staff'; end if;
  own := (select private.is_owner());
  return coalesce((select jsonb_agg(x order by (x->>'at') desc) from (
    select jsonb_build_object('user_id', g.user_id, 'name', coalesce(st.name, split_part(u.email, '@', 1)), 'at', g.at,
                              'agent', g.user_agent, 'two_step', g.two_step) x
      from private.staff_signins g
      join public.staff st on st.user_id = g.user_id
      join auth.users u on u.id = g.user_id
     where own or g.user_id = (select auth.uid())
     order by g.at desc limit 60) z), '[]'::jsonb);
end $$;
revoke all on function public.staff_signin_log() from public, anon;
grant execute on function public.staff_signin_log() to authenticated;

-- the Staff page's "Recent" list now comes from this record (and still from Supabase's log if it ever has entries)
create or replace function public.staff_team()
 returns table(user_id uuid, name text, email text, level text, added timestamp with time zone, last_sign_in timestamp with time zone, two_step boolean, recent_sign_ins timestamp with time zone[])
 language plpgsql stable security definer set search_path to '' as $$
begin
  if not (select private.is_owner()) then raise exception 'not_owner'; end if;
  return query select s.user_id, s.name, u.email::text, s.level, s.created_at, u.last_sign_in_at,
    exists (select 1 from auth.mfa_factors f where f.user_id = s.user_id and f.status = 'verified'),
    coalesce((select array_agg(x.at order by x.at desc) from (
       select g.at from private.staff_signins g where g.user_id = s.user_id
       union
       select a.created_at from auth.audit_log_entries a
        where a.payload->>'actor_id' = s.user_id::text and a.payload->>'action' in ('login','mfa_challenge_verified')
       order by 1 desc limit 8) x), '{}')
  from public.staff s join auth.users u on u.id = s.user_id order by s.level desc, s.name;
end $$;

-- keep a year of sign-in notes
create or replace function private.tidy_staff_signins()
returns void language sql security definer set search_path to '' as $$
  delete from private.staff_signins where at < now() - interval '365 days';
$$;
revoke all on function private.tidy_staff_signins() from public, anon, authenticated;
select cron.schedule('staff-signins-tidy', '41 3 * * *', $$select private.tidy_staff_signins()$$);
