-- Business accounts: MOT and vehicle tax reminders for the fleet list (1 Dec 2026)
-- The business page now looks each registration up with the DVLA (make, colour, MOT due, tax due) and the DVSA MOT
-- record (model) when a vehicle is added, and reads the dates again once a day while the account is in use.
-- This migration: (1) remembers which reminders have gone out for each vehicle, (2) lets the page save refreshed dates
-- without counting as a change by a person, (3) a switch per account, on by default, (4) the daily reminder email:
-- one email per account to its owners and admins, 4 weeks and 1 week before a vehicle's MOT or vehicle tax is due.

alter table public.business_vehicles add column if not exists mot_sent_30 date;
alter table public.business_vehicles add column if not exists mot_sent_7 date;
alter table public.business_vehicles add column if not exists tax_sent_30 date;
alter table public.business_vehicles add column if not exists tax_sent_7 date;
alter table public.business_accounts add column if not exists fleet_reminders boolean not null default true;

-- a date that changes (MOT passed, tax renewed, or typed by hand) starts its reminders again
create or replace function private.biz_vehicle_dates() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.mot_due is distinct from old.mot_due then new.mot_sent_30 := null; new.mot_sent_7 := null; end if;
  if new.tax_due is distinct from old.tax_due then new.tax_sent_30 := null; new.tax_sent_7 := null; end if;
  return new;
end $$;
revoke all on function private.biz_vehicle_dates() from public, anon, authenticated;
drop trigger if exists business_vehicles_dates on public.business_vehicles;
create trigger business_vehicles_dates before update of mot_due, tax_due on public.business_vehicles
  for each row execute function private.biz_vehicle_dates();

-- the page passing on dates it read from the DVLA. Any member of the account; only the two dates can change.
-- No MOT date from the DVLA keeps the one held. p_tax_clear: the DVLA says SORN or untaxed, so there is no tax date.
create or replace function public.biz_vehicle_facts(p_account uuid, p_vehicle uuid, p_mot_due date default null,
  p_tax_due date default null, p_tax_clear boolean default false) returns void
language plpgsql security definer set search_path = '' as $$
declare d date := (now() at time zone 'Europe/London')::date;
begin
  perform private.biz_need(p_account, 'viewer');
  if p_mot_due is not null and (p_mot_due < d - 400 or p_mot_due > d + 1500) then p_mot_due := null; end if;
  if p_tax_due is not null and (p_tax_due < d - 400 or p_tax_due > d + 800) then p_tax_due := null; end if;
  update public.business_vehicles set
    mot_due = coalesce(p_mot_due, mot_due),
    tax_due = case when p_tax_due is not null then p_tax_due when coalesce(p_tax_clear, false) then null else tax_due end
  where id = p_vehicle and account_id = p_account and active;
end $$;
revoke all on function public.biz_vehicle_facts(uuid, uuid, date, date, boolean) from public, anon;
grant execute on function public.biz_vehicle_facts(uuid, uuid, date, date, boolean) to authenticated;

-- the reminder switch: any member can read it, an owner or admin can change it (p_on)
create or replace function public.biz_reminders(p_account uuid, p_on boolean default null) returns boolean
language plpgsql security definer set search_path = '' as $$
declare v boolean;
begin
  if p_on is null then
    perform private.biz_need(p_account, 'viewer');
  else
    perform private.biz_need(p_account, 'admin');
    update public.business_accounts set fleet_reminders = p_on where id = p_account and fleet_reminders is distinct from p_on;
    if found then perform private.biz_log(p_account, case when p_on then 'reminders_on' else 'reminders_off' end, '{}'::jsonb); end if;
  end if;
  select fleet_reminders into v from public.business_accounts where id = p_account;
  return coalesce(v, true);
end $$;
revoke all on function public.biz_reminders(uuid, boolean) from public, anon;
grant execute on function public.biz_reminders(uuid, boolean) to authenticated;

-- every afternoon, with the customer reminders (cron job 'mot-reminders'): one email per account listing what is due
create or replace function private.queue_biz_due_reminders() returns integer
language plpgsql security definer set search_path = '' as $$
declare a record; v record; n int := 0; d date := (now() at time zone 'Europe/London')::date; lines text; nm text; k int;
begin
  for a in select b.id, b.name from public.business_accounts b where b.fleet_reminders and b.status = 'approved' loop
    lines := '';
    for v in select * from public.business_vehicles x where x.account_id = a.id and x.active
               and ((x.mot_due between d and d + 30) or (x.tax_due between d and d + 30))
             order by least(coalesce(x.mot_due, 'infinity'::date), coalesce(x.tax_due, 'infinity'::date)), x.reg loop
      nm := v.reg || case when v.nickname is not null then ' (' || v.nickname || ')' else '' end;
      if v.mot_due between d and d + 30 and ((v.mot_due - d > 7 and v.mot_sent_30 is null) or (v.mot_due - d <= 7 and v.mot_sent_7 is null)) then
        k := v.mot_due - d;
        lines := lines || nm || ': MOT due ' || to_char(v.mot_due, 'FMDay FMDD FMMonth YYYY') || ' (' ||
          case when k = 0 then 'today' when k = 1 then 'tomorrow' else 'in ' || k || ' days' end || E')\n';
        if k <= 7 then update public.business_vehicles set mot_sent_7 = d, mot_sent_30 = coalesce(mot_sent_30, d) where id = v.id;
        else update public.business_vehicles set mot_sent_30 = d where id = v.id; end if;
      end if;
      if v.tax_due between d and d + 30 and ((v.tax_due - d > 7 and v.tax_sent_30 is null) or (v.tax_due - d <= 7 and v.tax_sent_7 is null)) then
        k := v.tax_due - d;
        lines := lines || nm || ': vehicle tax due ' || to_char(v.tax_due, 'FMDay FMDD FMMonth YYYY') || ' (' ||
          case when k = 0 then 'today' when k = 1 then 'tomorrow' else 'in ' || k || ' days' end || E')\n';
        if k <= 7 then update public.business_vehicles set tax_sent_7 = d, tax_sent_30 = coalesce(tax_sent_30, d) where id = v.id;
        else update public.business_vehicles set tax_sent_30 = d where id = v.id; end if;
      end if;
    end loop;
    if lines <> '' then
      perform private.biz_mail_admins(a.id, 'MOT and vehicle tax reminder: ' || a.name,
        E'These vehicles on your fleet list are due soon:\n\n' || lines ||
        E'\nBook MOTs from your business account at any time of day:\n' || private.site_url() || E'/business.html\n\n' ||
        E'Vehicle tax is paid on GOV.UK, the official site:\nhttps://www.gov.uk/vehicle-tax\n\n' ||
        E'The dates come from the DVLA and are read again each day your account is used, so one that has just been ' ||
        E'done will update the next time someone logs in.\n\n' ||
        E'To stop these emails, an owner or admin can untick "Email reminders" on the Fleet list page.',
        'bizdue:' || a.id || ':' || d);
      n := n + 1;
    end if;
  end loop;
  return n;
end $$;
revoke all on function private.queue_biz_due_reminders() from public, anon, authenticated;

do $$ begin
  perform cron.unschedule('mot-reminders');
exception when others then null; end $$;
select cron.schedule('mot-reminders', '0 17 * * *',
  'select private.queue_mot_reminders(); select private.queue_mot_due_reminders(); select private.queue_tax_due_reminders(); select private.queue_biz_due_reminders(); select private.kick_notify()');
