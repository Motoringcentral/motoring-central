-- Tyre prices for exact sizes (owner, 1 Dec 2026: "ideally we need to seperate price for each tyre ... built option 1
-- with option for option 2"). Each fitter can price exact sizes (e.g. 205/55 R16) for budget / mid-range / premium,
-- typed in from a ready-made list of common sizes or uploaded as a spreadsheet. A booking uses the exact-size price
-- first and falls back to the fitter's price for that rim size (rates.tp).
create table if not exists public.tyre_size_prices (
  partner_id uuid not null references public.partners(id) on delete cascade,
  size text not null check (size ~ '^[0-9]{3}/[0-9]{2} R(1[4-9]|2[0-4])$'),
  b numeric check (b is null or (b > 0 and b <= 2000)),
  m numeric check (m is null or (m > 0 and m <= 2000)),
  p numeric check (p is null or (p > 0 and p <= 2000)),
  updated_at timestamptz not null default now(),
  primary key (partner_id, size)
);
alter table public.tyre_size_prices enable row level security;
drop policy if exists "tyre size prices: own or staff" on public.tyre_size_prices;
create policy "tyre size prices: own or staff" on public.tyre_size_prices for select
  using (partner_id = (select auth.uid()) or (select private.is_staff()));

-- a fitter replaces their whole exact-size list (up to 2000 sizes)
create or replace function public.save_tyre_sizes(p_rows jsonb) returns int
language plpgsql security definer set search_path = '' as $$
declare uid uuid := (select auth.uid()); n int;
begin
  if uid is null or not exists (select 1 from public.partners where id = uid and role = 'tyres') then raise exception 'not_tyre_fitter'; end if;
  if jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) > 2000 then raise exception 'bad_rows'; end if;
  delete from public.tyre_size_prices where partner_id = uid;
  insert into public.tyre_size_prices (partner_id, size, b, m, p)
  select distinct on (x->>'size') uid, x->>'size',
    case when (x->>'b') ~ '^[0-9]+(\.[0-9]{1,2})?$' and (x->>'b')::numeric between 0.01 and 2000 then (x->>'b')::numeric end,
    case when (x->>'m') ~ '^[0-9]+(\.[0-9]{1,2})?$' and (x->>'m')::numeric between 0.01 and 2000 then (x->>'m')::numeric end,
    case when (x->>'p') ~ '^[0-9]+(\.[0-9]{1,2})?$' and (x->>'p')::numeric between 0.01 and 2000 then (x->>'p')::numeric end
  from jsonb_array_elements(p_rows) x
  where coalesce(x->>'size','') ~ '^[0-9]{3}/[0-9]{2} R(1[4-9]|2[0-4])$'
    and coalesce(x->>'b', x->>'m', x->>'p') is not null;
  delete from public.tyre_size_prices where partner_id = uid and b is null and m is null and p is null;
  select count(*) into n from public.tyre_size_prices where partner_id = uid;
  return n;
end $$;
revoke all on function public.save_tyre_sizes(jsonb) from public, anon;
grant execute on function public.save_tyre_sizes(jsonb) to authenticated;

-- what approved fitters charge for one exact size (for the booking page)
create or replace function public.tyre_size_offers(p_size text) returns table (partner_id uuid, b numeric, m numeric, p numeric)
language sql stable security definer set search_path = '' as $$
  select t.partner_id, t.b, t.m, t.p from public.tyre_size_prices t join public.partners g on g.id = t.partner_id
  where g.status = 'approved' and t.size = p_size and p_size ~ '^[0-9]{3}/[0-9]{2} R(1[4-9]|2[0-4])$'
$$;
revoke all on function public.tyre_size_offers(text) from public;
grant execute on function public.tyre_size_offers(text) to anon, authenticated;

-- the booking: the exact-size price, when the fitter has one, takes the place of the rim-size price
do $$ declare d text := pg_get_functiondef('public.book_priced(text,uuid,jsonb,text,jsonb,date,text)'::regprocedure);
  o1 text := E'    price := private.tyre_price(r, opts, d);\n';
  n1 text := E'    if opts->>''job'' = ''new'' then\n      select to_jsonb(t) into ts from public.tyre_size_prices t where t.partner_id = g.id and t.size = substring(opts->>''size'' from ''^[0-9]{3}/[0-9]{2} R[0-9]{2}'');\n      if ts is not null and coalesce(ts->>(opts->>''tier''), '''') <> '''' then\n        r := r || jsonb_build_object(''tp'', coalesce(r->''tp'', ''{}''::jsonb) || jsonb_build_object(opts->>''tier'', coalesce(r->''tp''->(opts->>''tier''), ''{}''::jsonb) || jsonb_build_object(opts->>''rim'', ts->(opts->>''tier''))));\n      end if;\n    end if;\n    price := private.tyre_price(r, opts, d);\n';
begin
  if position('tyre_size_prices' in d) > 0 then return; end if;
  if (length(d) - length(replace(d, o1, ''))) / length(o1) <> 1 then raise exception 'book_priced: anchor not found once'; end if;
  d := replace(d, o1, n1);
  -- one more variable
  if position(E'svc text; tat text;' in d) = 0 then raise exception 'book_priced: declare not found'; end if;
  d := replace(d, E'svc text; tat text;', E'svc text; tat text; ts jsonb;');
  execute d;
end $$;

-- the fitter's own list, for their dashboard
create or replace function public.my_tyre_sizes() returns table (size text, b numeric, m numeric, p numeric)
language sql stable security definer set search_path = '' as $$
  select t.size, t.b, t.m, t.p from public.tyre_size_prices t where t.partner_id = (select auth.uid()) order by t.size
$$;
revoke all on function public.my_tyre_sizes() from public, anon;
grant execute on function public.my_tyre_sizes() to authenticated;
