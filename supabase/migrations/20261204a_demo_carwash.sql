-- Hand car washes get a try-it demo (owner, 4 Dec 2026: "build a demo for the website so they can try"). Demo links can now
-- be for trade 'carwash'. The sample car wash itself is in private.demo_kit (part 'carwash'), which is never in this repository.
alter table public.demo_requests drop constraint if exists demo_requests_trade_check;
alter table public.demo_requests add constraint demo_requests_trade_check
  check (trade in ('mot','valet','instructor','body','autoelec','dealer','recovery','evcharge','tyres','carwash','all'));
create or replace function private.demo_trade(p text) returns table(label text, join_hash text)
language sql immutable set search_path = '' as $$
  select t.label, t.join_hash from (values
    ('mot', 'MOT test stations', 'mot-station'),
    ('valet', 'valeters', 'valets'),
    ('instructor', 'driving instructors', 'instructors'),
    ('body', 'body shops and alloy wheel refurbishers', 'bodyshop'),
    ('autoelec', 'auto electricians and locksmiths', 'auto-electrician'),
    ('dealer', 'car and van dealers', 'dealers'),
    ('recovery', 'recovery companies', 'recovery'),
    ('evcharge', 'mobile EV charging companies', 'evcharging'),
    ('tyres', 'mobile tyre fitters', 'tyres'),
    ('carwash', 'hand car washes', 'car-washes')
  ) as t(k, label, join_hash) where t.k = p
$$;
alter table private.demo_kit drop constraint if exists demo_kit_trade_check;
alter table private.demo_kit add constraint demo_kit_trade_check
  check (trade = any (array['mot','valet','instructor','body','autoelec','dealer','recovery','evcharge','tyres','carwash']));
