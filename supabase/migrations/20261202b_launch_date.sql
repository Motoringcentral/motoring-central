-- DEALER FREE TRIAL (owner, 2 Dec 2026): dealers approved before the public launch start their 30-day free trial on the
-- public launch date, not the approval date. The launch date is set by an owner in the admin console
-- (app_settings launch_date). Until it is set, no trial clock runs and no card is charged. The first payment and the
-- 7-day reminder follow from the trial's end, as for every dealer (private.dealer_due_at reads trial_ends).
-- Dealers waiting for the launch carry review.launchTrial = true. On the launch date the daily job private.launch_tick()
-- turns signup_mode off and emails each of them that their free month has started.
insert into public.app_settings (key, value) values ('launch_date', '""'::jsonb) on conflict (key) do nothing;

create or replace function private.launch_at() returns timestamptz
language sql stable security definer set search_path = '' as $$
  select (nullif(s.value #>> '{}', '')::date)::timestamp at time zone 'Europe/London' from public.app_settings s where s.key = 'launch_date' $$;

-- when a waiting dealer's trial ends: the launch date + 30 days (the launch date itself for a dealership that has had a
-- trial before); null while no launch date is set
create or replace function private.dealer_trial_end(p_no_trial boolean) returns timestamptz
language plpgsql stable security definer set search_path = '' as $$
declare l timestamptz := private.launch_at();
begin
  if l is null then return null; end if;
  if l < now() then l := now(); end if;
  return l + case when coalesce(p_no_trial, false) then interval '0 days' else interval '30 days' end;
end $$;

-- approving a dealer in sign-up mode: the trial waits for the launch date
do $$ declare d text := pg_get_functiondef('private.dealer_on_approve()'::regprocedure);
  o1 text := E'  if private.signup_mode() then new.trial_ends := null; end if;';
  n1 text := E'  if private.signup_mode() then\n    new.trial_ends := private.dealer_trial_end(coalesce((new.review->>''noTrial'')::boolean, false));\n    new.review := coalesce(new.review, ''{}''::jsonb) || ''{"launchTrial": true}''::jsonb;\n  end if;';
  o2 text := E'Your 30-day free trial starts the day the site opens to buyers, and we will email you that day.';
  n2 text := E'Your free month starts the day we open to the public, and we will email you that day.';
begin
  if position('dealer_trial_end' in d) > 0 then return; end if;
  if position(o1 in d) = 0 or position(o2 in d) = 0 then raise exception 'dealer_on_approve: anchors not found'; end if;
  execute replace(replace(d, o1, n1), o2, n2);
end $$;

-- no "your trial has started" email at approval in sign-up mode (the launch-day email says it on the day)
do $$ declare d text := pg_get_functiondef('private.dealer_offer_mail()'::regprocedure);
  o text := E'begin\n  if new.role <> ''dealer'' or old.trial_ends is not null';
  n text := E'begin\n  if private.signup_mode() then return new; end if;\n  if new.role <> ''dealer'' or old.trial_ends is not null';
begin
  if position('signup_mode' in d) > 0 then return; end if;
  if position(o in d) = 0 then raise exception 'dealer_offer_mail: anchor not found'; end if;
  execute replace(d, o, n);
end $$;

-- the owner sets (or clears) the public launch date in the admin console
create or replace function public.owner_launch_date_set(p_date date) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare l timestamptz := private.launch_at(); n int;
begin
  if not (select private.is_owner()) then raise exception 'not_owner'; end if;
  if l is not null and l <= now() then raise exception 'already_launched'; end if;
  if p_date is not null and p_date <= (now() at time zone 'Europe/London')::date then raise exception 'date_must_be_future'; end if;
  update public.app_settings set value = to_jsonb(coalesce(p_date::text, '')) where key = 'launch_date';
  update public.partners set trial_ends = private.dealer_trial_end(coalesce((review->>'noTrial')::boolean, false))
    where role = 'dealer' and status = 'approved' and coalesce((review->>'launchTrial')::boolean, false);
  get diagnostics n = row_count;
  return jsonb_build_object('launch_date', p_date, 'dealers', n);
end $$;
revoke all on function public.owner_launch_date_set(date) from public, anon;
grant execute on function public.owner_launch_date_set(date) to authenticated;

-- every night: on the launch date, leave sign-up mode and tell each waiting dealer their free month has started
create or replace function private.launch_tick() returns integer
language plpgsql security definer set search_path = '' as $$
declare l timestamptz := private.launch_at(); r public.partners; n int := 0; txt text;
begin
  if l is null or l > now() or not private.signup_mode() then return 0; end if;
  update public.app_settings set value = 'false'::jsonb where key = 'signup_mode';
  for r in select * from public.partners where role = 'dealer' and status = 'approved' and coalesce((review->>'launchTrial')::boolean, false)
             and not coalesce((review->>'launchMailed')::boolean, false) for update loop
    if r.trial_ends is null then
      update public.partners set trial_ends = private.dealer_trial_end(coalesce((r.review->>'noTrial')::boolean, false)) where id = r.id returning * into r;
    end if;
    txt := case when r.trial_ends > now() + interval '1 day' then
        E'The Motoring Central is now open to the public, and your free month has started today. It ends on ' || to_char(r.trial_ends at time zone 'Europe/London', 'FMDay FMDD FMMonth YYYY') ||
        E'.\nIt includes 3 vehicle history checks. Please add a payment card in your dashboard (Set-up, then Plan and billing) before it ends: your first payment is taken then, and we will email you 7 days before. Cancel any time during your free month and you pay nothing.'
      else E'The Motoring Central is now open to the public. Our records show this dealership has had a free trial before, so your plan starts today. Please add a payment card in your dashboard (Set-up, then Plan and billing).' end ||
      case when r.founding_no is not null then E'\n\nAs founding dealer number ' || r.founding_no || E' of 30, you get 5 free premium ads a month until ' ||
        to_char((r.trial_ends + interval '2 months') at time zone 'Europe/London', 'FMDD FMMonth YYYY') || E', and the yearly price of 8 months for 12.' else '' end;
    begin
      perform private.mail(r.email, 'partner', 'We are open: your free month has started', E'Hello,\n\n' || txt || E'\n\nThe Motoring Central', '/#dashboard', 'dealer_offer', 'dealeroffer:' || r.id);
    exception when others then raise warning 'launch email not queued: %', sqlerrm; end;
    update public.partners set review = coalesce(review, '{}'::jsonb) || '{"launchMailed": true}'::jsonb where id = r.id;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function private.launch_tick() from public, anon, authenticated;

-- the manual way for launch day (if no date was set): today becomes the launch date
create or replace function private.start_trials() returns integer
language plpgsql security definer set search_path = '' as $$
begin
  if private.launch_at() is null then
    update public.app_settings set value = to_jsonb(((now() at time zone 'Europe/London')::date)::text) where key = 'launch_date';
  end if;
  return private.launch_tick();
end $$;

select cron.schedule('launch-day', '5 0 * * *', 'select private.launch_tick(); select private.kick_notify()');
