-- Claude-powered features (TMC-UPD-20261204-A, 4 Dec 2026): smart search, advert description writer, insurance
-- document reader. The Claude key lives only in Supabase edge function secrets (ANTHROPIC_API_KEY); the shared helper is
-- supabase/functions/_shared/ai.ts. Every feature has an on/off switch here and falls back to how the site works today.
-- Safety: text typed by customers and text inside documents is information only; the assistant can never change data,
-- prices, bookings or approvals. It only returns a reply that our own code checks.

-- 1. switches, limits and model names (owners change these on the Admin page; everyone can read app_settings)
insert into public.app_settings (key, value) values ('ai', jsonb_build_object(
  'search', false, 'writer', false, 'reader', false,
  'limits', jsonb_build_object('search_anon_day', 5, 'search_user_day', 20, 'search_msgs', 8, 'writer_drafts', 3),
  'models', jsonb_build_object()))
on conflict (key) do nothing;

-- the services the search assistant may send people to. "live": customers can use them; "soon": not open yet.
-- Keep in step with window.MCLAUNCH.LIVE in index.html when a service is switched on.
insert into public.app_settings (key, value) values ('services', jsonb_build_object(
  'live', jsonb_build_array('mot', 'cars', 'vans', 'evcharge', 'recovery', 'valet', 'body', 'autoelec', 'locksmith', 'tyres', 'carwash', 'lessons'),
  'soon', jsonb_build_array('mobile', 'garage')))
on conflict (key) do nothing;

-- 2. usage log: no message content, only counts
create table if not exists public.ai_usage (
  id bigint generated always as identity primary key,
  feature text not null check (feature in ('search', 'writer', 'reader')),
  user_id uuid,
  visitor text,
  model text,
  tokens_in integer not null default 0,
  tokens_out integer not null default 0,
  ok boolean not null default true,
  error text,
  created_at timestamptz not null default now());
create index if not exists ai_usage_created on public.ai_usage (created_at);
alter table public.ai_usage enable row level security;
revoke all on public.ai_usage from anon, authenticated;
grant select on public.ai_usage to authenticated;
drop policy if exists "ai usage: staff read" on public.ai_usage;
create policy "ai usage: staff read" on public.ai_usage for select to authenticated using ((select private.is_staff()));

-- 3. search conversations, only to count them for the daily limits (no content kept)
create table if not exists public.ai_conversations (
  id uuid primary key default gen_random_uuid(),
  user_id uuid,
  visitor text,
  ip_hash text,
  turns integer not null default 0,
  created_at timestamptz not null default now(),
  last_at timestamptz not null default now());
create index if not exists ai_conv_user on public.ai_conversations (user_id, created_at);
create index if not exists ai_conv_visitor on public.ai_conversations (visitor, created_at);
create index if not exists ai_conv_ip on public.ai_conversations (ip_hash, created_at);
alter table public.ai_conversations enable row level security;
revoke all on public.ai_conversations from anon, authenticated;

-- 4. description drafts used, per seller and registration (copied onto the advert as data.aiDrafts when it is saved)
create table if not exists public.ai_drafts (
  user_id uuid not null,
  reg text not null,
  drafts integer not null default 0,
  updated_at timestamptz not null default now(),
  primary key (user_id, reg));
alter table public.ai_drafts enable row level security;
revoke all on public.ai_drafts from anon, authenticated;
grant select on public.ai_drafts to authenticated;
drop policy if exists "ai drafts: own" on public.ai_drafts;
create policy "ai drafts: own" on public.ai_drafts for select to authenticated using (user_id = (select auth.uid()));

-- 5. insurance document checks: admin and staff only; partners never see them
create table if not exists public.document_checks (
  id bigint generated always as identity primary key,
  document_id uuid references public.partner_documents(id) on delete cascade,
  partner_id uuid not null,
  slot smallint not null,
  path text not null,
  verdict text not null check (verdict in ('fine', 'check', 'error')),
  reasons jsonb not null default '[]'::jsonb,
  result jsonb not null default '{}'::jsonb,
  model text,
  by_staff uuid,
  created_at timestamptz not null default now());
create index if not exists document_checks_path on public.document_checks (path, created_at desc);
create index if not exists document_checks_partner on public.document_checks (partner_id);
alter table public.document_checks enable row level security;
revoke all on public.document_checks from anon, authenticated;
grant select on public.document_checks to authenticated;
drop policy if exists "document checks: staff read" on public.document_checks;
create policy "document checks: staff read" on public.document_checks for select to authenticated using ((select private.is_staff()));

-- expiry dates read from the certificates, kept on the partner record for reminder emails later (only staff and the
-- server can change partners rows)
alter table public.partners add column if not exists ins_trade_expires date;
alter table public.partners add column if not exists ins_pl_expires date;

-- 6. "tell me when mechanics and garages are available"
create table if not exists public.repair_waitlist (
  id bigint generated always as identity primary key,
  user_id uuid,
  name text not null,
  email text not null,
  postcode text not null,
  fault text,
  created_at timestamptz not null default now());
create index if not exists repair_waitlist_email on public.repair_waitlist (lower(email), created_at);
alter table public.repair_waitlist enable row level security;
revoke all on public.repair_waitlist from anon, authenticated;
grant select on public.repair_waitlist to authenticated;
drop policy if exists "repair waitlist: staff read" on public.repair_waitlist;
create policy "repair waitlist: staff read" on public.repair_waitlist for select to authenticated using ((select private.is_staff()));

create or replace function public.join_repair_waitlist(p_name text, p_email text, p_postcode text, p_fault text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare n text := btrim(coalesce(p_name, '')); e text := lower(btrim(coalesce(p_email, '')));
  pc text := upper(regexp_replace(coalesce(p_postcode, ''), '\s+', ' ', 'g')); f text := left(btrim(coalesce(p_fault, '')), 500);
begin
  if length(n) < 1 or length(n) > 80 then raise exception 'bad_name'; end if;
  if e !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(e) > 200 then raise exception 'bad_email'; end if;
  pc := btrim(pc);
  if pc !~ '^[A-Z]{1,2}[0-9][A-Z0-9]?( ?[0-9][A-Z]{2})?$' then raise exception 'bad_postcode'; end if;
  if (select count(*) from public.repair_waitlist w where lower(w.email) = e and w.created_at > now() - interval '1 day') >= 3 then
    raise exception 'too_many'; end if;
  if (select count(*) from public.repair_waitlist w where w.created_at > now() - interval '1 hour') >= 200 then raise exception 'too_many'; end if;
  insert into public.repair_waitlist (user_id, name, email, postcode, fault) values ((select auth.uid()), n, e, pc, nullif(f, ''));
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.join_repair_waitlist(text, text, text, text) from public;
grant execute on function public.join_repair_waitlist(text, text, text, text) to anon, authenticated;

-- 7. usage summary for the Admin page: requests, tokens and failures today and over the last 30 days
create or replace function public.ai_usage_summary() returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when not (select private.is_staff()) then null else coalesce(jsonb_object_agg(f.feature, jsonb_build_object(
    'today', (select jsonb_build_object('n', count(*), 'in', coalesce(sum(u.tokens_in), 0), 'out', coalesce(sum(u.tokens_out), 0), 'fail', count(*) filter (where not u.ok))
              from public.ai_usage u where u.feature = f.feature and u.created_at >= date_trunc('day', now() at time zone 'Europe/London') at time zone 'Europe/London'),
    'month', (select jsonb_build_object('n', count(*), 'in', coalesce(sum(u.tokens_in), 0), 'out', coalesce(sum(u.tokens_out), 0), 'fail', count(*) filter (where not u.ok))
              from public.ai_usage u where u.feature = f.feature and u.created_at > now() - interval '30 days'),
    'models', (select coalesce(jsonb_object_agg(m.model, jsonb_build_object('in', m.i, 'out', m.o)), '{}'::jsonb) from (
              select u.model, sum(u.tokens_in) i, sum(u.tokens_out) o from public.ai_usage u
              where u.feature = f.feature and u.created_at > now() - interval '30 days' and u.model is not null group by u.model) m))), '{}'::jsonb) end
  from (values ('search'), ('writer'), ('reader')) f(feature) $$;
revoke all on function public.ai_usage_summary() from public, anon;
grant execute on function public.ai_usage_summary() to authenticated;
