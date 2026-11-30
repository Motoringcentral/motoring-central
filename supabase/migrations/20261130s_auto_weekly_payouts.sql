-- 30 Nov 2026. APPLIED. The weekly payout run can look after itself, behind two switches that are both OFF until an
-- owner turns them on (Admin > Money > Weekly payouts):
--   statements  every Monday morning last week's payouts are built and each partner is emailed their statement;
--   pay         and each partner who is ready (due, set up with Stripe, self-billing agreed) is paid through Stripe.
-- Switch: app_settings "auto_payouts" = {"statements": false, "pay": false}. Morning job: pg_cron "auto-payouts",
-- Mondays 07:30 UTC. Partners who are not ready are left for the owner, exactly as before.
alter table public.payouts add column if not exists statement_sent_at timestamptz;
insert into public.app_settings (key, value) values ('auto_payouts', '{"statements": false, "pay": false}'::jsonb) on conflict (key) do nothing;

create or replace function private.auto_payouts() returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('statements', coalesce((value->>'statements')::boolean, false), 'pay', coalesce((value->>'pay')::boolean, false))
  from (select (select value from public.app_settings where key = 'auto_payouts') as value) s
$$;

-- the building itself, without the owner check, so the Monday job can use it too
do $mig$
declare src text; a text; n int;
begin
  select pg_get_functiondef(p.oid) into src from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname = 'public' and p.proname = 'staff_build_payouts';
  if position('private.build_payouts' in src) > 0 then return; end if;
  a := 'CREATE OR REPLACE FUNCTION public.staff_build_payouts(p_week date)';
  if position(a in src) = 0 then raise exception 'header not found'; end if;
  src := replace(src, a, 'CREATE OR REPLACE FUNCTION private.build_payouts(p_week date)');
  a := E'  if not (select private.is_owner()) then raise exception ''not_owner''; end if;\n';
  n := (length(src) - length(replace(src, a, ''))) / length(a);
  if n <> 1 then raise exception 'owner check found % times', n; end if;
  execute replace(src, a, '');
end $mig$;
revoke all on function private.build_payouts(date) from public, anon, authenticated;

create or replace function public.staff_build_payouts(p_week date) returns integer
language plpgsql security definer set search_path to '' as $$
begin
  if not (select private.is_owner()) then raise exception 'not_owner'; end if;
  return private.build_payouts(p_week);
end $$;

-- each partner's statement for a week, once
create or replace function private.queue_payout_statements(p_week date) returns integer
language plpgsql security definer set search_path to '' as $$
declare r record; n int := 0; ready boolean; nxt text;
begin
  for r in select p.*, g.email, g.name from public.payouts p join public.partners g on g.id = p.partner_id
           where p.week_start = p_week and p.statement_sent_at is null and coalesce(p.jobs, 0) > 0 loop
    ready := private.partner_stripe_ready(r.partner_id);
    nxt := case
      when r.status = 'paid' then 'This has been paid.'
      when not coalesce(r.sb_agreed, false) then 'We cannot pay you yet: please agree to self-billing in your dashboard (Money), then we can pay this.'
      when r.status = 'held' then 'This payout is on hold while we check something. We will be in touch.'
      when ready then 'We pay this through Stripe, into the bank account you set up. You will get another email when it is sent.'
      else 'We will pay this by bank transfer. To be paid faster and automatically, set up payouts in your dashboard (Money, Getting paid).' end;
    perform private.mail(r.email, 'partner', 'Your statement for the week of ' || to_char(r.week_start, 'FMDD Mon YYYY') || ': £' || to_char(r.payout, 'FM999990.00'),
      E'Hello,\n\nHere is your statement for the week starting ' || to_char(r.week_start, 'FMDay FMDD FMMonth YYYY') || E'.\n\n' ||
      'Jobs: ' || r.jobs || E'\nCustomers paid: £' || to_char(r.customer_paid, 'FM999990.00') || E'\nOur fees: £' || to_char(r.our_fees, 'FM999990.00') ||
      E'\nTo pay you: £' || to_char(r.payout, 'FM999990.00') || E'\n\n' || nxt ||
      E'\n\nEach job is listed in your dashboard under Money, where you can print the statement' || case when coalesce(r.sb_agreed, false) then ' and the self-billing invoice ' || coalesce(r.invoice_no, '') else '' end ||
      E'.\n\nThe Motoring Central', '/#dashboard', 'payout_statement', 'stmt:' || r.id);
    update public.payouts set statement_sent_at = now() where id = r.id;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function private.queue_payout_statements(date) from public, anon, authenticated;

-- the Monday job
create or replace function private.auto_payouts_run() returns jsonb
language plpgsql security definer set search_path to '' as $$
declare s jsonb := private.auto_payouts(); today date := (now() at time zone 'Europe/London')::date;
  wk date := today - ((extract(isodow from today)::int) - 1) - 7; built int := 0; sent int := 0; k text;
begin
  if not (s->>'statements')::boolean and not (s->>'pay')::boolean then return jsonb_build_object('off', true); end if;
  built := private.build_payouts(wk);
  if (s->>'statements')::boolean or (s->>'pay')::boolean then sent := private.queue_payout_statements(wk); end if;
  if (s->>'pay')::boolean and exists (select 1 from public.payouts p where p.week_start = wk and p.status = 'due' and p.stripe_transfer is null
       and coalesce(p.sb_agreed, false) and coalesce(p.payout, 0) > 0 and private.partner_stripe_ready(p.partner_id)) then
    select decrypted_secret into k from vault.decrypted_secrets where name = 'notify_cron_secret';
    perform net.http_post(url := 'https://hctboldpuyztugpwexdy.supabase.co/functions/v1/partner-payouts',
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-cron-key', k),
      body := jsonb_build_object('action', 'run', 'week', wk), timeout_milliseconds := 120000);
  end if;
  return jsonb_build_object('week', wk, 'built', built, 'statements', sent);
end $$;
revoke all on function private.auto_payouts_run() from public, anon, authenticated;

-- which payouts the automatic run may pay (server only)
create or replace function public.payout_srv_auto_due(p_week date) returns jsonb
language sql stable security definer set search_path to '' as $$
  select case when (private.auto_payouts()->>'pay')::boolean then
    coalesce((select jsonb_agg(p.id order by p.created_at) from public.payouts p where p.week_start = p_week and p.status = 'due' and p.stripe_transfer is null
      and coalesce(p.sb_agreed, false) and coalesce(p.payout, 0) > 0 and private.partner_stripe_ready(p.partner_id)), '[]'::jsonb)
    else '[]'::jsonb end
$$;
revoke all on function public.payout_srv_auto_due(date) from public, anon, authenticated;
grant execute on function public.payout_srv_auto_due(date) to service_role;

-- payout_srv_hold: no member of staff (the automatic run) is allowed only while the "pay" switch is on
do $mig$
declare src text; a text; n int;
begin
  select pg_get_functiondef(p.oid) into src from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace where ns.nspname = 'public' and p.proname = 'payout_srv_hold';
  if position('auto_off' in src) > 0 then return; end if;
  a := E'if not exists (select 1 from public.staff x where x.user_id = p_staff and x.level = ''owner'') then raise exception ''not_owner''; end if;';
  n := (length(src) - length(replace(src, a, ''))) / length(a);
  if n <> 1 then raise exception 'hold anchor found % times', n; end if;
  execute replace(src, a, E'if p_staff is null then\n    if not (private.auto_payouts()->>''pay'')::boolean then raise exception ''auto_off''; end if;\n  elsif not exists (select 1 from public.staff x where x.user_id = p_staff and x.level = ''owner'') then raise exception ''not_owner''; end if;');
end $mig$;

-- the switches, for the Admin page
create or replace function public.staff_auto_payouts() returns jsonb
language plpgsql stable security definer set search_path to '' as $$
begin
  if not (select private.is_staff()) then raise exception 'not_staff'; end if;
  return private.auto_payouts();
end $$;
create or replace function public.staff_set_auto_payouts(p_statements boolean, p_pay boolean) returns jsonb
language plpgsql security definer set search_path to '' as $$
begin
  if not (select private.is_owner()) then raise exception 'not_owner'; end if;
  insert into public.app_settings (key, value) values ('auto_payouts', jsonb_build_object('statements', coalesce(p_statements, false) or coalesce(p_pay, false), 'pay', coalesce(p_pay, false)))
  on conflict (key) do update set value = excluded.value, updated_at = now();
  return private.auto_payouts();
end $$;
revoke all on function public.staff_auto_payouts(), public.staff_set_auto_payouts(boolean, boolean) from public, anon;
grant execute on function public.staff_auto_payouts(), public.staff_set_auto_payouts(boolean, boolean) to authenticated;

select cron.unschedule('auto-payouts') where exists (select 1 from cron.job where jobname = 'auto-payouts');
select cron.schedule('auto-payouts', '30 7 * * 1', $$select private.auto_payouts_run(); select private.kick_notify()$$);
