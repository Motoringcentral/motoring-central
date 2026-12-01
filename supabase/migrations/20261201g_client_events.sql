-- A small log of things going wrong on visitors' devices that we cannot see from here (owner, 1 Dec 2026: the sign-up
-- video would not play on his iPhone, "make sure everything is working fine"). The page sends what the browser itself
-- reports, for example a video's network and error state. No personal details: the kind, the page, the browser's own
-- description of itself, and the technical detail. Only staff can read it; anyone can add (with limits).
create table if not exists public.client_events (
  id bigserial primary key,
  at timestamptz not null default now(),
  kind text not null check (length(kind) between 2 and 40),
  page text check (page is null or length(page) <= 120),
  ua text check (ua is null or length(ua) <= 300),
  detail jsonb check (detail is null or pg_column_size(detail) <= 4000)
);
alter table public.client_events enable row level security;
drop policy if exists "client events: staff read" on public.client_events;
create policy "client events: staff read" on public.client_events for select using ((select private.is_staff()));

create or replace function public.log_client_event(p_kind text, p_page text, p_ua text, p_detail jsonb) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if p_kind !~ '^[a-z_]{2,40}$' then return; end if;
  if (select count(*) from public.client_events where at > now() - interval '1 minute') > 120 then return; end if;
  insert into public.client_events (kind, page, ua, detail)
  values (p_kind, left(p_page, 120), left(p_ua, 300), case when pg_column_size(p_detail) <= 4000 then p_detail end);
  delete from public.client_events where at < now() - interval '60 days';
end $$;
revoke all on function public.log_client_event(text, text, text, jsonb) from public;
grant execute on function public.log_client_event(text, text, text, jsonb) to anon, authenticated;
