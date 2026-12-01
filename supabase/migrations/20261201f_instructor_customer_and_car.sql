-- Driving instructors (owner, 1 Dec 2026): "we need to have a VRM look up for instructor, we will collect vehicle
-- details, send MOT reminders also and tax reminder; instructors can be a customer also for our other partners".
-- 1. Every instructor also has a customer profile (same login), so they can book valets, MOTs, repairs and the rest
--    for themselves: the page has a "Book for yourself" switch. Existing instructors get one now.
-- 2. The tuition car is kept on the partner row as details.tcar {reg, make, model, col, fuel, mot, taxDue} (filled
--    from the DVLA on the application, changeable on the dashboard). Whenever it is saved, its MOT and vehicle tax
--    reminder is made or updated for the instructor's email (the same daily reminder emails customers get). A changed
--    registration moves the reminder to the new car. A reminder the instructor stopped from an email stays stopped.

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
declare m jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
begin
  if m->>'kind' = 'partner' and m->>'role' in ('mechanic','recovery','evcharge','body','tyres','valet','dealer','instructor') then
    insert into public.partners (id, email, role, sub, name, phone, town, website, plan, rates, details, status, source)
    values (
      new.id, coalesce(new.email, ''), m->>'role', left(m->>'sub', 40),
      left(coalesce(m->>'name', ''), 160), left(coalesce(m->>'phone', ''), 30), left(coalesce(m->>'town', ''), 80),
      left(m->>'website', 200), left(coalesce(m->>'plan', 'payg'), 30),
      case when jsonb_typeof(m->'rates') = 'object' then m->'rates' else '{}'::jsonb end,
      case when jsonb_typeof(m->'details') = 'object' then m->'details' else '{}'::jsonb end,
      case when m->>'stage' = 'started' then 'started' else 'pending' end,
      nullif(left(regexp_replace(coalesce(m->>'src', ''), '[^A-Za-z0-9 _.:-]', '', 'g'), 60), '')
    );
    -- an instructor is also a customer of the other partners
    if m->>'role' = 'instructor' then
      insert into public.profiles (id, name, phone, postcode, news, terms_at)
      values (new.id, left(coalesce(m->>'name', ''), 120), left(coalesce(m->>'phone', ''), 30), '', false, now())
      on conflict (id) do nothing;
    end if;
  else
    insert into public.profiles (id, name, phone, postcode, news, terms_at)
    values (
      new.id,
      left(coalesce(m->>'name', ''), 120), left(coalesce(m->>'phone', ''), 30), left(coalesce(m->>'postcode', ''), 10),
      coalesce((m->>'news') = 'true', false), now()
    );
  end if;
  return new;
end $$;

insert into public.profiles (id, name, phone, postcode, news, terms_at)
select p.id, left(coalesce(p.name, ''), 120), left(coalesce(p.phone, ''), 30), '', false, now()
from public.partners p where p.role = 'instructor'
on conflict (id) do nothing;

-- the tuition car's MOT and tax reminder
create or replace function private.instructor_car() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v jsonb := new.details->'tcar'; ov jsonb := case when tg_op = 'UPDATE' then old.details->'tcar' end;
  r text := upper(regexp_replace(coalesce(new.details->'tcar'->>'reg', ''), '[^A-Za-z0-9]', '', 'g'));
  orr text := upper(regexp_replace(coalesce(case when tg_op = 'UPDATE' then old.details->'tcar'->>'reg' end, ''), '[^A-Za-z0-9]', '', 'g'));
  e text := lower(btrim(coalesce(new.email, ''))); md date; td date;
begin
  if tg_op = 'UPDATE' and v is not distinct from ov and new.email is not distinct from old.email then return new; end if;
  if orr <> '' and orr is distinct from r then delete from public.mot_reminders where user_id = new.id and reg = orr; end if;
  if r !~ '^[A-Z0-9]{2,8}$' or e !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(e) > 200 then return new; end if;
  md := case when v->>'mot' ~ '^\d{4}-\d{2}-\d{2}' then left(v->>'mot', 10)::date end;
  td := case when v->>'taxDue' ~ '^\d{4}-\d{2}-\d{2}' then left(v->>'taxDue', 10)::date end;
  if md is not null and (md < current_date - 400 or md > current_date + 1500) then md := null; end if;
  if td is not null and (td < current_date - 400 or td > current_date + 800) then td := null; end if;
  insert into public.mot_reminders as m (reg, email, due, tax_due, user_id) values (r, e, md, td, new.id)
  on conflict (reg, email) do update set
    due = coalesce(excluded.due, m.due),
    sent_30 = case when excluded.due is not null and excluded.due is distinct from m.due then null else m.sent_30 end,
    sent_7 = case when excluded.due is not null and excluded.due is distinct from m.due then null else m.sent_7 end,
    tax_due = coalesce(excluded.tax_due, m.tax_due),
    tax_sent_30 = case when excluded.tax_due is not null and excluded.tax_due is distinct from m.tax_due then null else m.tax_sent_30 end,
    tax_sent_7 = case when excluded.tax_due is not null and excluded.tax_due is distinct from m.tax_due then null else m.tax_sent_7 end,
    user_id = coalesce(m.user_id, excluded.user_id);
  return new;
exception when others then
  raise warning 'instructor car reminder not saved: %', sqlerrm;
  return new;
end $$;
revoke all on function private.instructor_car() from public, anon, authenticated;
drop trigger if exists partners_instructor_car on public.partners;
create trigger partners_instructor_car after insert or update of details, email on public.partners
  for each row when (new.role = 'instructor') execute function private.instructor_car();
