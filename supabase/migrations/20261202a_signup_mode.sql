-- PARTNER SIGN-UP MODE (owner, 2 Dec 2026: REF TMC-UPD-20261202-B). The live site opens for partners and dealers to join
-- and be approved before customers can buy or book. While app_settings signup_mode is true:
--   * an approved dealer gets their founding place but NO trial clock (trial_ends stays empty), so nothing is billed and
--     no date (which would give away the launch date) is in any email or on the dashboard;
--   * they get an email saying the 30-day free trial starts the day the site opens to buyers.
-- LAUNCH DAY: select private.start_trials();  -- turns signup_mode off, starts every waiting trial and emails each dealer.
insert into public.app_settings (key, value) values ('signup_mode', 'true'::jsonb)
  on conflict (key) do update set value = 'true'::jsonb;

create or replace function private.signup_mode() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select (s.value #>> '{}')::boolean from public.app_settings s where s.key = 'signup_mode'), false) $$;

do $$ declare d text := pg_get_functiondef('private.dealer_on_approve()'::regprocedure);
  o1 text := E'  insert into private.trial_keys (key, partner_id)';
  n1 text := E'  if private.signup_mode() then new.trial_ends := null; end if;\n  insert into private.trial_keys (key, partner_id)';
  o2 text := E'  new.founding_no := private.next_founding_no();';
  n2 text := E'  new.founding_no := coalesce(new.founding_no, private.next_founding_no());\n  if private.signup_mode() then\n    begin\n      perform private.mail(new.email, ''partner'', ''Your dealer membership: what happens next'',\n        E''Hello,\\n\\nYou are approved. Welcome to The Motoring Central.\\n\\nYour 30-day free trial starts the day the site opens to buyers, and we will email you that day. Nothing is charged before then, and no card is needed yet. Add your stock in your dashboard now, so it is ready.'' ||\n        case when new.founding_no is not null then E''\\n\\nYou are founding dealer number '' || new.founding_no || E'' of 30. You get 5 free premium ads a month on our front-page banner for your trial plus 2 months, and the yearly price of 8 months for 12 (everyone else pays for 9).'' else '''' end ||\n        E''\\n\\nThe Motoring Central'', ''/#dashboard'', ''dealer_signup'', ''dealersignup:'' || new.id);\n    exception when others then raise warning ''dealer sign-up email not queued: %'', sqlerrm;\n    end;\n  end if;';
begin
  if position('signup_mode' in d) > 0 then return; end if;
  if position(o1 in d) = 0 or position(o2 in d) = 0 then raise exception 'dealer_on_approve: anchors not found'; end if;
  execute replace(replace(d, o1, n1), o2, n2);
end $$;

-- launch day: start every waiting trial, email each dealer, and leave sign-up mode
create or replace function private.start_trials() returns integer
language plpgsql security definer set search_path = '' as $$
declare r public.partners; n int := 0; te timestamptz; txt text;
begin
  update public.app_settings set value = 'false'::jsonb where key = 'signup_mode';
  for r in select * from public.partners where role = 'dealer' and status = 'approved' and trial_ends is null for update loop
    te := case when coalesce((r.review->>'noTrial')::boolean, false) then now() else now() + interval '30 days' end;
    update public.partners set trial_ends = te where id = r.id;
    txt := case when te > now() + interval '1 day' then
        E'The Motoring Central is now open to buyers, and your 30-day free trial has started today. It ends on ' || to_char(te at time zone 'Europe/London', 'FMDay FMDD FMMonth YYYY') ||
        E'.\nIt includes 3 vehicle history checks. Please add a payment card in your dashboard (Set-up, then Plan and billing) before the trial ends. Cancel any time during the trial and you pay nothing. We will email you 7 days before it ends.'
      else E'The Motoring Central is now open to buyers. Our records show this dealership has had a free trial before, so your plan starts today. Please add a payment card in your dashboard (Set-up, then Plan and billing).' end ||
      case when r.founding_no is not null then E'\n\nAs founding dealer number ' || r.founding_no || E' of 30, you get 5 free premium ads a month until ' ||
        to_char((te + interval '2 months') at time zone 'Europe/London', 'FMDD FMMonth YYYY') || E', and the yearly price of 8 months for 12.' else '' end;
    begin
      perform private.mail(r.email, 'partner', 'We are open: your free trial has started', E'Hello,\n\n' || txt || E'\n\nThe Motoring Central', '/#dashboard', 'dealer_offer', 'dealeroffer:' || r.id);
    exception when others then raise warning 'trial email not queued: %', sqlerrm; end;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function private.start_trials() from public, anon, authenticated;

-- partners approved in sign-up mode are told bookings open soon (the approval email otherwise says to expect bookings)
do $$ declare d text := pg_get_functiondef('private.mail_partner()'::regprocedure);
  o text := E'Keep your phone handy: new bookings appear in your dashboard and by email.\\n\\n'' end';
  n text := E'Keep your phone handy: new bookings appear in your dashboard and by email.\\n\\n'' || case when private.signup_mode() then E''We are signing up partners now, so customers cannot book yet. We will email you the day bookings open.\\n\\n'' else '''' end end';
begin
  if position('signup_mode' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'mail_partner: anchor not found once'; end if;
  execute replace(d, o, n);
end $$;
